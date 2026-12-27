import 'dart:convert';

import 'novel_purification.dart';
import '../storage/safe_settings.dart';
import '../storage/storage.dart';

class NovelHighlight {
  const NovelHighlight({
    required this.id,
    required this.chapterUrl,
    required this.chapterTitle,
    required this.blockIndex,
    required this.start,
    required this.end,
    required this.quote,
    this.bookTitle = '',
    this.selectedText,
    this.note = '',
  });
  final String id;
  final String chapterUrl;
  final String chapterTitle;
  final int blockIndex;
  final int start;
  final int end;
  final String quote;
  final String bookTitle;
  final String? selectedText;

  /// B353 (#19): the reader's own note on this excerpt.
  final String note;
  String get excerpt => selectedText ?? quote;

  NovelHighlight copyWith({String? note}) => NovelHighlight(
    id: id,
    chapterUrl: chapterUrl,
    chapterTitle: chapterTitle,
    blockIndex: blockIndex,
    start: start,
    end: end,
    quote: quote,
    bookTitle: bookTitle,
    selectedText: selectedText,
    note: note ?? this.note,
  );

  /// Exact anchor + quote check: never mark a different occurrence if a
  /// source edits the paragraph. Chapter URL survives TOC index changes.
  bool matches(String chapter, int block, String source) =>
      chapterUrl == chapter &&
      blockIndex == block &&
      start >= 0 &&
      end > start &&
      end <= source.length &&
      source.substring(start, end) == quote;

  Map<String, Object> toJson() => {
    'id': id,
    'chapter': chapterUrl,
    'title': chapterTitle,
    'block': blockIndex,
    'start': start,
    'end': end,
    'quote': quote,
    'bookTitle': bookTitle,
    'selectedText': ?selectedText,
    if (note.isNotEmpty) 'note': note,
  };

  static NovelHighlight? fromJson(dynamic value) {
    if (value is! Map ||
        value['id'] is! String ||
        value['chapter'] is! String ||
        value['title'] is! String ||
        value['block'] is! int ||
        value['start'] is! int ||
        value['end'] is! int ||
        value['quote'] is! String) {
      return null;
    }
    final h = NovelHighlight(
      id: value['id'],
      chapterUrl: value['chapter'],
      chapterTitle: value['title'],
      blockIndex: value['block'],
      start: value['start'],
      end: value['end'],
      quote: value['quote'],
      bookTitle: value['bookTitle'] is String ? value['bookTitle'] : '',
      selectedText: value['selectedText'] is String
          ? value['selectedText']
          : null,
      note: value['note'] is String ? value['note'] : '',
    );
    return h.start < 0 ||
            h.end <= h.start ||
            h.blockIndex < 0 ||
            h.quote.length != h.end - h.start
        ? null
        : h;
  }
}

abstract final class NovelHighlights {
  static Map<String, List<NovelHighlight>> decode(String raw) {
    final result = <String, List<NovelHighlight>>{};
    try {
      final data = jsonDecode(raw);
      if (data is Map) {
        for (final entry in data.entries) {
          if (entry.key is! String || entry.value is! List) continue;
          result[entry.key] = [
            for (final value in entry.value) ?NovelHighlight.fromJson(value),
          ];
        }
      }
    } catch (_) {
      /* Do not let damaged local data break reading. */
    }
    return result;
  }

  static String encode(Map<String, List<NovelHighlight>> all) => jsonEncode(
    all.map((k, v) => MapEntry(k, [for (final h in v) h.toJson()])),
  );

  static Map<String, List<NovelHighlight>> all() =>
      decode(readSettingOrDefault(SettingsKeys.novelHighlightsJson));

  static List<NovelHighlight> forBook(String storageKey) =>
      all()[storageKey] ?? const [];

  /// Restore visible ranges by original UTF-16 offsets, not by searching for
  /// the quote (which could highlight the wrong repeated occurrence).
  static List<({int start, int end})> restoredRanges({
    required List<NovelHighlight> highlights,
    required String chapterUrl,
    required int blockIndex,
    required String source,
    required NovelPurifiedText display,
  }) {
    final valid = highlights
        .where((h) => h.matches(chapterUrl, blockIndex, source))
        .toList();
    final ranges = <({int start, int end})>[];
    int? start;
    for (var i = 0; i <= display.sourceOffsets.length; i++) {
      final marked =
          i < display.sourceOffsets.length &&
          valid.any(
            (h) =>
                display.sourceOffsets[i] >= h.start &&
                display.sourceOffsets[i] < h.end,
          );
      if (marked) {
        start ??= i;
      } else if (start != null) {
        ranges.add((start: start, end: i));
        start = null;
      }
    }
    return ranges;
  }

  // Serialize read-modify-write so two quick selections cannot lose data.
  static Future<void> _writes = Future<void>.value();
  static Future<void> _change(
    String key,
    void Function(List<NovelHighlight>) change,
  ) {
    final write = _writes.then((_) async {
      final map = all();
      final entries = [...?map[key]];
      change(entries);
      if (entries.isEmpty) {
        map.remove(key);
      } else {
        map[key] = entries;
      }
      await GStorage.putSetting(SettingsKeys.novelHighlightsJson, encode(map));
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  static Future<void> add(String key, NovelHighlight highlight) =>
      _change(key, (entries) {
        entries.removeWhere(
          (h) =>
              h.id == highlight.id ||
              (h.chapterUrl == highlight.chapterUrl &&
                  h.blockIndex == highlight.blockIndex &&
                  h.start == highlight.start &&
                  h.end == highlight.end),
        );
        entries.add(highlight);
      });

  static Future<void> remove(String key, String id) =>
      _change(key, (entries) => entries.removeWhere((h) => h.id == id));

  /// B353 (#19): set/clear the note on one excerpt.
  static Future<void> setNote(String key, String id, String note) =>
      _change(key, (entries) {
        for (var i = 0; i < entries.length; i++) {
          if (entries[i].id == id) {
            entries[i] = entries[i].copyWith(note: note.trim());
          }
        }
      });

  static String exportText(String title, List<NovelHighlight> entries) =>
      exportBookText(title, entries);

  /// B353 (#19): notes compiled into a booklet — grouped
  /// by chapter in reading order, excerpt then the
  /// reader's note. Pure.
  static String exportBookText(String title, List<NovelHighlight> entries) {
    final byChapter = <String, List<NovelHighlight>>{};
    for (final h in entries) {
      byChapter.putIfAbsent(h.chapterTitle, () => []).add(h);
    }
    final lines = <String>[title, ''];
    for (final chapter in byChapter.entries) {
      lines.add('## ${chapter.key}');
      lines.add('');
      for (final h in chapter.value) {
        lines.add('> ${h.excerpt}');
        if (h.note.isNotEmpty) lines.add('笔记：${h.note}');
        lines.add('');
      }
    }
    return lines.join('\n').trimRight();
  }
}
