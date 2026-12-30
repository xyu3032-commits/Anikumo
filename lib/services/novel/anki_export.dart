import 'novel_highlights.dart';
import 'novel_vocabulary.dart';

/// B384 (#25): Anki TSV export for novel highlights and
/// vocabulary. One card per line, tab-separated
/// front/back/tags, with Anki's import directives in
/// the header comments so a plain "Import File" in
/// Anki maps the columns without manual setup.
/// Tabs/newlines inside fields are flattened — a raw
/// tab would silently split one card into two.
abstract final class NovelAnkiExport {
  static String _field(String value) =>
      value.replaceAll(RegExp(r'[\t\r\n]+'), ' ').trim();

  static String _tag(String value) =>
      _field(value).replaceAll(RegExp(r'\s+'), '_');

  static String build({
    required Map<String, List<NovelHighlight>> highlightsByBook,
    required List<NovelVocabularyEntry> vocabulary,
  }) {
    final lines = <String>[
      '#separator:tab',
      '#html:false',
      '#columns:Front\tBack\tTags',
    ];
    for (final entry in highlightsByBook.entries) {
      for (final h in entry.value) {
        final front = _field(h.excerpt);
        if (front.isEmpty) continue;
        final back = [
          if (h.note.trim().isNotEmpty) _field(h.note),
          _field('${h.bookTitle} ${h.chapterTitle}'),
        ].where((s) => s.isNotEmpty).join(' · ');
        lines.add('$front\t$back\tanikumo ${_tag(entry.key)}');
      }
    }
    for (final v in vocabulary) {
      final front = _field(v.word);
      if (front.isEmpty) continue;
      final back = [
        if (v.context.trim().isNotEmpty) _field(v.context),
        _field('${v.bookTitle} ${v.chapterTitle}'),
      ].where((s) => s.isNotEmpty).join(' · ');
      lines.add('$front\t$back\tanikumo 生词');
    }
    return lines.join('\n');
  }

  static int cardCount(String tsv) =>
      tsv.split('\n').where((l) => l.isNotEmpty && !l.startsWith('#')).length;
}
