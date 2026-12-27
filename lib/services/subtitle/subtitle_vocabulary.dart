import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/novel/novel_vocabulary.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B360 (#45): tap-a-word on the current subtitle lines —
/// tokenize, pronounce (TTS in the sheet), look up a meaning
/// (local cache first, then the AI channel), and save into
/// the same vocabulary book the novel reader uses. No AI
/// configured / lookup failed is reported honestly; nothing
/// is invented locally.

enum SubtitleWordScript { latin, kana, kanji, hangul, other }

class SubtitleWord {
  const SubtitleWord(this.text, this.script);
  final String text;
  final SubtitleWordScript script;
}

bool _isLatin(int r) =>
    (r >= 0x41 && r <= 0x5a) ||
    (r >= 0x61 && r <= 0x7a) ||
    (r >= 0xc0 && r <= 0x24f);
bool _isKana(int r) =>
    (r >= 0x3040 && r <= 0x30ff) || (r >= 0x31f0 && r <= 0x31ff);
bool _isKanji(int r) => r >= 0x4e00 && r <= 0x9fff;
bool _isHangul(int r) => r >= 0xac00 && r <= 0xd7a3;

SubtitleWordScript scriptOfWord(String word) {
  for (final r in word.runes) {
    if (_isKana(r)) return SubtitleWordScript.kana;
    if (_isHangul(r)) return SubtitleWordScript.hangul;
    if (_isKanji(r)) return SubtitleWordScript.kanji;
    if (_isLatin(r)) return SubtitleWordScript.latin;
  }
  return SubtitleWordScript.other;
}

/// Splits one subtitle line into tappable words. Latin text
/// splits on spaces/punctuation (apostrophes inside a word
/// stay); kana/kanji/hangul runs stay whole (no segmenter
/// ships with the app, so a run is the honest unit).
/// Markup tags and speaker labels are dropped. Pure.
List<SubtitleWord> tokenizeSubtitleLine(String line) {
  final cleaned = line
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll(RegExp(r'\{[^}]*\}'), ' ');
  final words = <SubtitleWord>[];
  final buffer = StringBuffer();
  SubtitleWordScript? bufferScript;

  void flush() {
    final text = buffer.toString().trim();
    buffer.clear();
    final script = bufferScript;
    bufferScript = null;
    if (text.isEmpty || script == null) return;
    if (script == SubtitleWordScript.latin && text.length < 2) return;
    words.add(SubtitleWord(text, script));
  }

  for (final r in cleaned.runes) {
    final ch = String.fromCharCode(r);
    final script = _isLatin(r) || (ch == "'" && buffer.isNotEmpty)
        ? SubtitleWordScript.latin
        : _isKana(r)
        ? SubtitleWordScript.kana
        : _isKanji(r)
        ? SubtitleWordScript.kanji
        : _isHangul(r)
        ? SubtitleWordScript.hangul
        : null;
    if (script == null) {
      flush();
      continue;
    }
    // Kanji+kana mix into one Japanese word; other script
    // changes start a new token.
    final merges =
        bufferScript == script ||
        (bufferScript == SubtitleWordScript.kanji &&
            script == SubtitleWordScript.kana) ||
        (bufferScript == SubtitleWordScript.kana &&
            script == SubtitleWordScript.kanji);
    if (buffer.isNotEmpty && !merges) flush();
    bufferScript ??= script;
    if (script == SubtitleWordScript.kana &&
        bufferScript == SubtitleWordScript.kanji) {
      bufferScript = SubtitleWordScript.kana;
    }
    buffer.write(ch);
  }
  flush();
  return words;
}

/// Language label for the lookup prompt, by script. Pure.
String subtitleWordLanguageKey(SubtitleWordScript script) => switch (script) {
  SubtitleWordScript.latin => '外语（多为英语）',
  SubtitleWordScript.kana => '日语',
  SubtitleWordScript.kanji => '中文或日语汉字词',
  SubtitleWordScript.hangul => '韩语',
  SubtitleWordScript.other => '外语',
};

const String kSubtitleWordInstructions =
    '你是 Anikumo 的字幕生词助手。用户点选了字幕里的一个词，'
    '请给出读音（假名/音标，拿不准就省略）和简明中文释义，'
    '结合给出的字幕原句说明它在这里的意思。100 字以内，纯文本，'
    '不要标题，不要 Markdown。不确定的词直说不确定，不要编造。';

/// Lookup prompt; '' for an empty word. Pure.
String buildSubtitleWordPrompt(String word, String contextLine) {
  final w = word.trim();
  if (w.isEmpty) return '';
  final lines = <String>[
    '请解释${subtitleWordLanguageKey(scriptOfWord(w))}词「$w」。',
    if (contextLine.trim().isNotEmpty) '它出现的字幕原句：${contextLine.trim()}',
    '给出读音和简明中文释义，结合原句说明这里的意思。',
  ];
  return lines.join('\n');
}

/// Definition cache codec (word -> definition). Pure.
Map<String, String> decodeWordDefs(String raw) {
  try {
    final data = jsonDecode(raw);
    if (data is Map) {
      return {
        for (final e in data.entries)
          if (e.key is String &&
              e.value is String &&
              (e.value as String).isNotEmpty)
            (e.key as String).trim().toLowerCase(): e.value as String,
      };
    }
  } catch (_) {}
  return {};
}

String encodeWordDefs(Map<String, String> defs) => jsonEncode(defs);

class SubtitleWordResult {
  const SubtitleWordResult({
    required this.text,
    required this.fromCache,
    required this.failed,
  });
  final String text;
  final bool fromCache;

  /// True when no definition could be obtained (no AI
  /// channel or the lookup failed) — UI says so plainly.
  final bool failed;
}

abstract final class SubtitleVocabularyService {
  static Map<String, String> _cache() =>
      decodeWordDefs(readSettingOrDefault(SettingsKeys.subtitleWordDefsJson));

  static String? cachedDefinition(String word) =>
      _cache()[word.trim().toLowerCase()];

  static Future<SubtitleWordResult> define(
    String word,
    String contextLine, {
    CancelToken? cancelToken,
  }) async {
    final cached = cachedDefinition(word);
    if (cached != null && cached.isNotEmpty) {
      return SubtitleWordResult(text: cached, fromCache: true, failed: false);
    }
    if (!AiAssistantService.configured) {
      return const SubtitleWordResult(text: '', fromCache: false, failed: true);
    }
    try {
      final text = await AiAssistantService.generateText(
        buildSubtitleWordPrompt(word, contextLine),
        instructions: kSubtitleWordInstructions,
        cancelToken: cancelToken,
      );
      final trimmed = text.trim();
      if (trimmed.isEmpty) {
        return const SubtitleWordResult(
          text: '',
          fromCache: false,
          failed: true,
        );
      }
      final defs = _cache();
      defs[word.trim().toLowerCase()] = trimmed;
      // Keep the cache bounded; oldest insertion drops first.
      while (defs.length > 500) {
        defs.remove(defs.keys.first);
      }
      await GStorage.putSetting(
        SettingsKeys.subtitleWordDefsJson,
        encodeWordDefs(defs),
      );
      return SubtitleWordResult(text: trimmed, fromCache: false, failed: false);
    } on AiAssistantException catch (e) {
      if (e.kind == AiAssistantErrorKind.cancelled) rethrow;
      return const SubtitleWordResult(text: '', fromCache: false, failed: true);
    } catch (_) {
      return const SubtitleWordResult(text: '', fromCache: false, failed: true);
    }
  }

  /// Saves into the shared vocabulary book (same store as
  /// the novel reader). Returns false when already saved.
  static Future<bool> saveToVocabulary({
    required String word,
    required String contextLine,
    required String workTitle,
    required String episodeLabel,
    int? nowMs,
  }) {
    return NovelVocabulary.add(
      NovelVocabularyEntry(
        word: word.trim(),
        context: contextLine.trim(),
        bookTitle: workTitle.trim(),
        chapterTitle: episodeLabel.trim(),
        addedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}
