import 'subtitle_document.dart';

/// B368 (#2): subtitle dictation scoring. Pure: the sheet
/// plays one cue, pauses, the user types what they heard,
/// and this grades it against the cue text.

/// Normalizes text for comparison: lowercase, strip markup
/// and punctuation, collapse whitespace. CJK characters are
/// kept as-is (each counts as a token below).
String normalizeDictationText(String raw) {
  final stripped = stripSubtitleMarkup(raw).toLowerCase();
  final buffer = StringBuffer();
  for (final rune in stripped.runes) {
    final ch = String.fromCharCode(rune);
    if (RegExp(r'[\s，。！？、；：,.!?;:"'
            "'"
            r'「」『』（）()\[\]{}<>《》\-—…·]')
        .hasMatch(ch)) {
      buffer.write(' ');
    } else {
      buffer.write(ch);
    }
  }
  return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Tokens for scoring: whitespace-separated words, with
/// each CJK character split out as its own token so a
/// missing character costs one token, not the whole line.
List<String> dictationTokens(String raw) {
  final normalized = normalizeDictationText(raw);
  if (normalized.isEmpty) return const [];
  final tokens = <String>[];
  for (final word in normalized.split(' ')) {
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isNotEmpty) {
        tokens.add(buffer.toString());
        buffer.clear();
      }
    }

    for (final rune in word.runes) {
      final isCjk =
          (rune >= 0x4E00 && rune <= 0x9FFF) ||
          (rune >= 0x3040 && rune <= 0x30FF) ||
          (rune >= 0xAC00 && rune <= 0xD7AF);
      if (isCjk) {
        flush();
        tokens.add(String.fromCharCode(rune));
      } else {
        buffer.writeCharCode(rune);
      }
    }
    flush();
  }
  return tokens;
}

class DictationScore {
  const DictationScore({
    required this.percent,
    required this.matched,
    required this.total,
    required this.missedTokens,
  });

  /// 0..100, share of answer tokens the user reproduced
  /// (in-order subsequence match, so extra words do not
  /// inflate the score and order matters).
  final int percent;
  final int matched;
  final int total;

  /// Answer tokens not matched, in answer order.
  final List<String> missedTokens;
}

/// Grades [input] against [answer]. Empty answer scores
/// 100 with total 0 (nothing to dictate); empty input
/// scores 0. Pure.
DictationScore scoreDictation(String answer, String input) {
  final answerTokens = dictationTokens(answer);
  if (answerTokens.isEmpty) {
    return const DictationScore(
      percent: 100,
      matched: 0,
      total: 0,
      missedTokens: [],
    );
  }
  final inputTokens = dictationTokens(input);
  var cursor = 0;
  var matched = 0;
  final missed = <String>[];
  for (final token in answerTokens) {
    var found = -1;
    for (var i = cursor; i < inputTokens.length; i++) {
      if (inputTokens[i] == token) {
        found = i;
        break;
      }
    }
    if (found >= 0) {
      matched++;
      cursor = found + 1;
    } else {
      missed.add(token);
    }
  }
  return DictationScore(
    percent: (matched * 100 / answerTokens.length).round(),
    matched: matched,
    total: answerTokens.length,
    missedTokens: missed,
  );
}
