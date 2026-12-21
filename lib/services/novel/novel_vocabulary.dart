import 'dart:convert';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B323 (#9): one saved vocabulary word from novel reading.
class NovelVocabularyEntry {
  const NovelVocabularyEntry({
    required this.word,
    required this.context,
    required this.bookTitle,
    required this.chapterTitle,
    required this.addedAtMs,
  });

  final String word;
  final String context;
  final String bookTitle;
  final String chapterTitle;
  final int addedAtMs;

  /// Dedupe identity: the same word saved twice (any book) is one
  /// entry; case and surrounding whitespace do not fork it.
  String get dedupeKey => word.trim().toLowerCase();

  Map<String, Object> toJson() => {
    'word': word,
    'context': context,
    'book': bookTitle,
    'chapter': chapterTitle,
    'at': addedAtMs,
  };

  static NovelVocabularyEntry? fromJson(dynamic value) {
    if (value is! Map ||
        value['word'] is! String ||
        (value['word'] as String).trim().isEmpty) {
      return null;
    }
    return NovelVocabularyEntry(
      word: value['word'],
      context: value['context'] is String ? value['context'] : '',
      bookTitle: value['book'] is String ? value['book'] : '',
      chapterTitle: value['chapter'] is String ? value['chapter'] : '',
      addedAtMs: value['at'] is int ? value['at'] : 0,
    );
  }
}

/// B323 (#9): local vocabulary book. Pure encode/decode/dedupe/
/// search/export helpers stay unit-testable; persistence mirrors
/// NovelHighlights (one JSON setting, serialized read-modify-write).
abstract final class NovelVocabulary {
  static List<NovelVocabularyEntry> decode(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is List) {
        return [for (final v in data) ?NovelVocabularyEntry.fromJson(v)];
      }
    } catch (_) {
      /* Damaged local data must not break reading. */
    }
    return const [];
  }

  static String encode(List<NovelVocabularyEntry> entries) =>
      jsonEncode([for (final e in entries) e.toJson()]);

  /// Returns the merged list plus whether [entry] was new. An
  /// existing word keeps its first context/source/time.
  static (List<NovelVocabularyEntry>, bool) merge(
    List<NovelVocabularyEntry> entries,
    NovelVocabularyEntry entry,
  ) {
    if (entry.dedupeKey.isEmpty) return (entries, false);
    if (entries.any((e) => e.dedupeKey == entry.dedupeKey)) {
      return (entries, false);
    }
    return ([...entries, entry], true);
  }

  static List<NovelVocabularyEntry> search(
    List<NovelVocabularyEntry> entries,
    String query,
  ) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return entries;
    return entries
        .where(
          (e) =>
              e.word.toLowerCase().contains(q) ||
              e.context.toLowerCase().contains(q) ||
              e.bookTitle.toLowerCase().contains(q),
        )
        .toList();
  }

  static String exportText(List<NovelVocabularyEntry> entries) => [
    for (final e in entries)
      [
        e.word,
        if (e.context.isNotEmpty) e.context,
        if (e.bookTitle.isNotEmpty || e.chapterTitle.isNotEmpty)
          '— ${e.bookTitle} ${e.chapterTitle}'.trim(),
      ].join('\n'),
  ].join('\n\n');

  /// Sentence-ish context around [start]..[end] in [paragraph],
  /// capped so one saved word never stores a whole chapter.
  static String contextAround(String paragraph, int start, int end) {
    const cap = 120;
    var from = start;
    while (from > 0 && !'。！？.!?\n'.contains(paragraph[from - 1])) {
      from--;
    }
    var to = end;
    while (to < paragraph.length && !'。！？.!?\n'.contains(paragraph[to])) {
      to++;
    }
    if (to < paragraph.length) to++;
    var text = paragraph.substring(from, to).trim();
    if (text.length > cap) {
      final mid = (start + end) ~/ 2 - from;
      final lo = (mid - cap ~/ 2).clamp(0, text.length - cap);
      text = text.substring(lo, lo + cap);
    }
    return text;
  }

  static List<NovelVocabularyEntry> all() =>
      decode(readSettingOrDefault(SettingsKeys.novelVocabularyJson));

  static Future<void> _writes = Future<void>.value();

  static Future<bool> add(NovelVocabularyEntry entry) {
    var added = false;
    final write = _writes.then((_) async {
      final (merged, isNew) = merge(all(), entry);
      added = isNew;
      if (isNew) {
        await GStorage.putSetting(
          SettingsKeys.novelVocabularyJson,
          encode(merged),
        );
      }
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write.then((_) => added);
  }

  static Future<void> remove(String word) {
    final key = word.trim().toLowerCase();
    final write = _writes.then((_) async {
      final kept = all().where((e) => e.dedupeKey != key).toList();
      await GStorage.putSetting(SettingsKeys.novelVocabularyJson, encode(kept));
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }
}
