import 'novel_highlights.dart';
import 'novel_vocabulary.dart';

/// B393 (#24): highlights + vocabulary as one
/// Markdown notebook — front matter, a table of
/// contents, one section per book grouped by chapter,
/// excerpts as blockquotes with the reader's note
/// under each, vocabulary as a table at the end.
/// Drops into any Markdown notes app as-is. Pure;
/// the page only saves the string to a .md file.
abstract final class NovelMarkdownNotebook {
  static String _inline(String value) =>
      value.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();

  static String _cell(String value) =>
      _inline(value).replaceAll('|', r'\|');

  static String build({
    required Map<String, List<NovelHighlight>> highlightsByBook,
    required Map<String, String> bookTitles,
    required List<NovelVocabularyEntry> vocabulary,
    required DateTime exportedAt,
  }) {
    final books = <String, List<NovelHighlight>>{
      for (final e in highlightsByBook.entries)
        if (e.value.any((h) => h.excerpt.trim().isNotEmpty)) e.key: e.value,
    };
    final words = [
      for (final v in vocabulary)
        if (v.word.trim().isNotEmpty) v,
    ];
    final highlightCount = books.values.fold<int>(
      0,
      (sum, list) =>
          sum + list.where((h) => h.excerpt.trim().isNotEmpty).length,
    );
    final date =
        '${exportedAt.year}-${exportedAt.month.toString().padLeft(2, '0')}'
        '-${exportedAt.day.toString().padLeft(2, '0')}';
    final lines = <String>[
      '---',
      'title: Anikumo 划线笔记本',
      'exported: $date',
      'highlights: $highlightCount',
      'vocabulary: ${words.length}',
      '---',
      '',
      '# Anikumo 划线笔记本',
      '',
      '导出于 $date · 划线 $highlightCount 条 · 生词 ${words.length} 个',
      '',
    ];
    if (books.isNotEmpty || words.isNotEmpty) {
      lines.add('## 目录');
      lines.add('');
      for (final key in books.keys) {
        lines.add('- ${_inline(_title(key, books[key]!, bookTitles))}');
      }
      if (words.isNotEmpty) lines.add('- 生词本');
      lines.add('');
    }
    for (final entry in books.entries) {
      lines.add('## ${_inline(_title(entry.key, entry.value, bookTitles))}');
      lines.add('');
      final byChapter = <String, List<NovelHighlight>>{};
      for (final h in entry.value) {
        if (h.excerpt.trim().isEmpty) continue;
        byChapter.putIfAbsent(h.chapterTitle, () => []).add(h);
      }
      for (final chapter in byChapter.entries) {
        if (chapter.key.trim().isNotEmpty) {
          lines.add('### ${_inline(chapter.key)}');
          lines.add('');
        }
        for (final h in chapter.value) {
          for (final line in h.excerpt.trim().split('\n')) {
            lines.add('> ${line.trim()}');
          }
          lines.add('');
          if (h.note.trim().isNotEmpty) {
            lines.add('**笔记：** ${_inline(h.note)}');
            lines.add('');
          }
        }
      }
    }
    if (words.isNotEmpty) {
      lines.add('## 生词本');
      lines.add('');
      lines.add('| 生词 | 语境 | 出处 |');
      lines.add('| --- | --- | --- |');
      for (final v in words) {
        final source = [
          v.bookTitle,
          v.chapterTitle,
        ].where((s) => s.trim().isNotEmpty).join(' ');
        lines.add(
          '| ${_cell(v.word)} | ${_cell(v.context)} | ${_cell(source)} |',
        );
      }
      lines.add('');
    }
    return lines.join('\n');
  }

  static String _title(
    String key,
    List<NovelHighlight> entries,
    Map<String, String> bookTitles,
  ) {
    final given = bookTitles[key]?.trim() ?? '';
    if (given.isNotEmpty) return given;
    for (final h in entries) {
      if (h.bookTitle.trim().isNotEmpty) return h.bookTitle;
    }
    return key;
  }

  static bool isEmpty(String markdown) =>
      markdown.contains('highlights: 0') &&
      markdown.contains('vocabulary: 0');
}
