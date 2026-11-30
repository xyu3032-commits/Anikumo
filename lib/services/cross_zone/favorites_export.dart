import 'dart:convert';

/// Batch 286 (#16): cross-zone favorites export. One
/// flat row per favorite, assembled by the cross-zone
/// favorites page from each zone's own store; the
/// serializers here are pure so the file formats are
/// unit-testable. Fields a zone does not have locally
/// stay empty — nothing is invented.
class FavoriteExportRow {
  const FavoriteExportRow({
    required this.zone,
    required this.title,
    this.status = '',
    this.tags = const [],
    this.rating = '',
    this.progress = '',
    this.addedAt = '',
  });

  /// 'anime' | 'manga' | 'novel' | 'film' — the same
  /// zone keys the rest of the cross-zone code uses.
  final String zone;
  final String title;

  /// Local status where the zone has one (anime collect
  /// type label, film series status…), else ''.
  final String status;

  /// Batch 283 user tags for this favorite.
  final List<String> tags;

  /// Local rating text (e.g. '8.5'), else ''.
  final String rating;

  /// Local progress text (e.g. '第 12 集'), else ''.
  final String progress;

  /// ISO-8601 time the favorite was added, when the
  /// zone records it, else ''.
  final String addedAt;

  Map<String, dynamic> toJson() => {
        'zone': zone,
        'title': title,
        'status': status,
        'tags': tags,
        'rating': rating,
        'progress': progress,
        'addedAt': addedAt,
      };
}

/// The whole library as one pretty-printed JSON
/// document. [exportedAt] is injected for testability.
String buildFavoritesJson(
  List<FavoriteExportRow> rows, {
  required DateTime exportedAt,
}) {
  final document = {
    'app': 'Anikumo',
    'kind': 'favorites-export',
    'exportedAt': exportedAt.toIso8601String(),
    'count': rows.length,
    'items': [for (final row in rows) row.toJson()],
  };
  return const JsonEncoder.withIndent('  ').convert(document);
}

String _csvCell(String value) {
  if (value.contains(',') ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r')) {
    return '"${value.replaceAll('"', '""')}"';
  }
  return value;
}

/// The whole library as CSV: one row per favorite,
/// tags joined with ';'. Escaping follows RFC 4180
/// (quote when the cell holds a comma, quote or
/// newline; double embedded quotes).
String buildFavoritesCsv(List<FavoriteExportRow> rows) {
  final buffer = StringBuffer('zone,title,status,tags,rating,progress,added_at\n');
  for (final row in rows) {
    buffer.writeln([
      _csvCell(row.zone),
      _csvCell(row.title),
      _csvCell(row.status),
      _csvCell(row.tags.join(';')),
      _csvCell(row.rating),
      _csvCell(row.progress),
      _csvCell(row.addedAt),
    ].join(','));
  }
  return buffer.toString();
}
