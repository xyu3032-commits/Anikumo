import 'dart:convert';

/// B373 (#33): migration assistant parsing.
///
/// Accepts the shapes other trackers export: a JSON
/// array/object, CSV with a header row, or a plain
/// one-title-per-line TXT list. Parsing never guesses:
/// rows without a title are dropped and counted, and
/// status words map only through the explicit table
/// below (unknown status defaults to 想看 and is
/// flagged so the preview can say so).
class MigrationEntry {
  const MigrationEntry({
    required this.title,
    required this.localType,
    this.statusAssumed = false,
  });

  final String title;

  /// Collectible type: 1 在看 2 想看 3 搁置 4 看过 5 抛弃.
  final int localType;
  final bool statusAssumed;
}

class MigrationParseResult {
  const MigrationParseResult({
    required this.entries,
    required this.droppedRows,
    required this.format,
    this.truncatedRows = 0,
    this.duplicateRows = 0,
  });

  final List<MigrationEntry> entries;
  final int droppedRows;

  /// B375 (#10): rows beyond [migrationEntryCap] that
  /// were cut, and duplicate-title rows removed — the
  /// preview discloses both instead of silently
  /// importing fewer than the file contained.
  final int truncatedRows;
  final int duplicateRows;

  /// 'json' / 'csv' / 'txt' / 'empty'
  final String format;
}

const int migrationEntryCap = 500;

int? migrationStatusToLocalType(String raw) {
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return null;
  const table = <String, int>{
    '在看': 1,
    'watching': 1,
    'current': 1,
    'doing': 1,
    '想看': 2,
    'plan': 2,
    'planned': 2,
    'plan_to_watch': 2,
    'plantowatch': 2,
    'wish': 2,
    'collect': 2,
    '搁置': 3,
    'on_hold': 3,
    'onhold': 3,
    'paused': 3,
    'hold': 3,
    '看过': 4,
    'completed': 4,
    'complete': 4,
    'watched': 4,
    'done': 4,
    '抛弃': 5,
    'dropped': 5,
    'drop': 5,
    'abandoned': 5,
  };
  if (table.containsKey(s)) return table[s];
  final numeric = int.tryParse(s);
  if (numeric != null && numeric >= 1 && numeric <= 5) return numeric;
  return null;
}

MigrationEntry? _entry(String title, Object? status) {
  final clean = title.trim();
  if (clean.isEmpty) return null;
  final type = status == null
      ? null
      : migrationStatusToLocalType(status.toString());
  return MigrationEntry(
    title: clean,
    localType: type ?? 2,
    statusAssumed: type == null,
  );
}

({List<MigrationEntry> entries, int truncated, int duplicates}) _dedupe(
  List<MigrationEntry> entries,
) {
  final seen = <String>{};
  final unique = [
    for (final e in entries)
      if (seen.add(e.title.toLowerCase())) e,
  ];
  return (
    entries: unique.take(migrationEntryCap).toList(),
    truncated: unique.length > migrationEntryCap
        ? unique.length - migrationEntryCap
        : 0,
    duplicates: entries.length - unique.length,
  );
}

MigrationParseResult parseMigrationText(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    return const MigrationParseResult(
      entries: [],
      droppedRows: 0,
      format: 'empty',
    );
  }
  if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
    final parsed = _parseJson(trimmed);
    if (parsed != null) return parsed;
  }
  final lines = trimmed
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isNotEmpty && lines.first.contains(',')) {
    final parsed = _parseCsv(lines);
    if (parsed != null) return parsed;
  }
  var dropped = 0;
  final entries = <MigrationEntry>[];
  for (final line in lines) {
    // TXT rows may carry a trailing status after a tab
    // or a Chinese/ASCII colon suffix like 标题：看过.
    final tab = line.split('\t');
    // B388: guest temp favorites export (B387) writes
    // `title<TAB>zone<TAB>type`. Without this branch the
    // zone landed in the status slot and every type fell
    // back to 想看. This assistant imports into the anime
    // collectibles only, so non-anime rows are counted as
    // dropped instead of being matched against Bangumi.
    if (tab.length >= 3 &&
        const {
          'anime',
          'manga',
          'novel',
          'film',
        }.contains(tab[1].trim().toLowerCase())) {
      if (tab[1].trim().toLowerCase() != 'anime') {
        dropped++;
        continue;
      }
      final entry = _entry(tab.first, tab[2]);
      if (entry == null) {
        dropped++;
      } else {
        entries.add(entry);
      }
      continue;
    }
    final entry = tab.length > 1
        ? _entry(tab.first, tab[1])
        : _entry(line.replaceFirst(RegExp(r'^[-*\d.、\s]+'), ''), null);
    if (entry == null) {
      dropped++;
    } else {
      entries.add(entry);
    }
  }
  final deduped = _dedupe(entries);
  return MigrationParseResult(
    entries: deduped.entries,
    droppedRows: dropped,
    format: 'txt',
    truncatedRows: deduped.truncated,
    duplicateRows: deduped.duplicates,
  );
}

MigrationParseResult? _parseJson(String text) {
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return null;
  }
  final rows = <Object?>[];
  if (decoded is List) {
    rows.addAll(decoded);
  } else if (decoded is Map) {
    for (final key in ['items', 'list', 'data', 'anime', 'entries']) {
      final value = decoded[key];
      if (value is List) {
        rows.addAll(value);
        break;
      }
    }
    if (rows.isEmpty) rows.add(decoded);
  }
  var dropped = 0;
  final entries = <MigrationEntry>[];
  for (final row in rows) {
    MigrationEntry? entry;
    if (row is String) {
      entry = _entry(row, null);
    } else if (row is Map) {
      final title =
          row['title'] ?? row['name'] ?? row['nameCn'] ?? row['name_cn'];
      final status = row['status'] ?? row['type'] ?? row['state'];
      if (title != null) entry = _entry(title.toString(), status);
    }
    if (entry == null) {
      dropped++;
    } else {
      entries.add(entry);
    }
  }
  final deduped = _dedupe(entries);
  return MigrationParseResult(
    entries: deduped.entries,
    droppedRows: dropped,
    format: 'json',
    truncatedRows: deduped.truncated,
    duplicateRows: deduped.duplicates,
  );
}

List<String> _csvRow(String line) {
  final cells = <String>[];
  final buffer = StringBuffer();
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          buffer.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        buffer.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == ',') {
      cells.add(buffer.toString().trim());
      buffer.clear();
    } else {
      buffer.write(ch);
    }
  }
  cells.add(buffer.toString().trim());
  return cells;
}

MigrationParseResult? _parseCsv(List<String> lines) {
  final header = _csvRow(lines.first).map((c) => c.toLowerCase()).toList();
  final titleIndex = header.indexWhere(
    (c) => ['title', 'name', '标题', '名称', '番名'].contains(c),
  );
  if (titleIndex < 0) return null;
  final statusIndex = header.indexWhere(
    (c) => ['status', 'state', 'type', '状态', '分类'].contains(c),
  );
  var dropped = 0;
  final entries = <MigrationEntry>[];
  for (final line in lines.skip(1)) {
    final cells = _csvRow(line);
    final entry = titleIndex < cells.length
        ? _entry(
            cells[titleIndex],
            statusIndex >= 0 && statusIndex < cells.length
                ? cells[statusIndex]
                : null,
          )
        : null;
    if (entry == null) {
      dropped++;
    } else {
      entries.add(entry);
    }
  }
  final deduped = _dedupe(entries);
  return MigrationParseResult(
    entries: deduped.entries,
    droppedRows: dropped,
    format: 'csv',
    truncatedRows: deduped.truncated,
    duplicateRows: deduped.duplicates,
  );
}
