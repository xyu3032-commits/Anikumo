import 'dart:convert';

import 'package:anikumo/services/liuguang/film_favorites_io.dart';
import 'package:anikumo/services/sync/conflict_merge.dart';

/// B391 (#14): per-item view of a parked sync conflict.
/// Whole-zone merge/keep/take already existed; this
/// lists every entry that actually differs between the
/// two sides so the user can pick local or remote per
/// item. Unpicked items keep the lossless merge result.
class ConflictItem {
  const ConflictItem({
    required this.field,
    required this.identity,
    required this.title,
    required this.inLocal,
    required this.inRemote,
  });

  final String field;
  final String identity;
  final String title;
  final bool inLocal;
  final bool inRemote;

  String get key => '$field|$identity';
  bool get bothSides => inLocal && inRemote;
}

String _titleOf(dynamic entry, String fallback) {
  if (entry is Map) {
    for (final k in ['title', 'name', 'mangaTitle', 'bookTitle']) {
      final v = '${entry[k] ?? ''}'.trim();
      if (v.isNotEmpty) return v;
    }
  }
  return fallback;
}

String _identityOf(dynamic entry) {
  if (entry is Map) {
    final source = '${entry['source'] ?? ''}';
    final id = '${entry['id'] ?? ''}';
    if (id.isNotEmpty) return '$source:$id';
    final bookUrl = '${entry['bookUrl'] ?? ''}';
    if (bookUrl.isNotEmpty) return '$source::$bookUrl';
    final title = '${entry['title'] ?? ''}';
    if (title.isNotEmpty) return 'title:$title';
  }
  return 'raw:${jsonEncode(entry)}';
}

List<dynamic> _list(String raw) {
  try {
    final d = jsonDecode(raw);
    if (d is List) return d;
  } catch (_) {}
  return const [];
}

Map<String, dynamic> _map(String raw) {
  try {
    final d = jsonDecode(raw);
    if (d is Map) return d.cast<String, dynamic>();
  } catch (_) {}
  return {};
}

bool _isListField(String field) =>
    field.toLowerCase().contains('favorites');

/// Differing items only; identical entries are not
/// listed. Film zone compares favorite snapshots.
List<ConflictItem> diffConflictItems(
  String zone,
  Map<String, String> local,
  Map<String, String> remote,
) {
  final items = <ConflictItem>[];
  if (zone == 'film') {
    Map<String, Map<String, dynamic>> byId(String raw) {
      final parsed = parseFilmFavoritesImport(raw);
      if (parsed is! FilmFavoritesSnapshots) return {};
      return {
        for (final s in parsed.snapshots)
          ('${s['id'] ?? ''}'.isNotEmpty
                  ? '${s['id']}'
                  : jsonEncode(s)):
              s,
      };
    }

    final l = byId(local['favoritesExport'] ?? '');
    final r = byId(remote['favoritesExport'] ?? '');
    for (final id in {...l.keys, ...r.keys}) {
      if (jsonEncode(l[id]) == jsonEncode(r[id])) continue;
      items.add(
        ConflictItem(
          field: 'favoritesExport',
          identity: id,
          title: _titleOf(l[id] ?? r[id], id),
          inLocal: l.containsKey(id),
          inRemote: r.containsKey(id),
        ),
      );
    }
    return items;
  }
  for (final field in {...local.keys, ...remote.keys}) {
    if (_isListField(field)) {
      final l = {for (final e in _list(local[field] ?? '')) _identityOf(e): e};
      final r = {
        for (final e in _list(remote[field] ?? '')) _identityOf(e): e,
      };
      for (final id in {...l.keys, ...r.keys}) {
        if (jsonEncode(l[id]) == jsonEncode(r[id])) continue;
        items.add(
          ConflictItem(
            field: field,
            identity: id,
            title: _titleOf(l[id] ?? r[id], id),
            inLocal: l.containsKey(id),
            inRemote: r.containsKey(id),
          ),
        );
      }
    } else {
      final l = _map(local[field] ?? '');
      final r = _map(remote[field] ?? '');
      for (final id in {...l.keys, ...r.keys}) {
        if (jsonEncode(l[id]) == jsonEncode(r[id])) continue;
        items.add(
          ConflictItem(
            field: field,
            identity: id,
            title: _titleOf(l[id] ?? r[id], id),
            inLocal: l.containsKey(id),
            inRemote: r.containsKey(id),
          ),
        );
      }
    }
  }
  return items;
}

/// Builds the payload honoring per-item [choices]
/// (ConflictItem.key -> 'local' | 'remote'); unchosen
/// items follow the lossless merge. Choosing a side
/// where the item does not exist drops it.
Map<String, String> applyConflictChoices(
  String zone,
  Map<String, String> local,
  Map<String, String> remote,
  Map<String, String> choices,
) {
  if (choices.isEmpty) return mergeZonePayloads(zone, local, remote);
  if (zone == 'film') {
    final merged = mergeZonePayloads(zone, local, remote);
    final parsed = parseFilmFavoritesImport(
      merged['favoritesExport'] ?? '',
    );
    if (parsed is! FilmFavoritesSnapshots) return merged;
    Map<String, Map<String, dynamic>> byId(String raw) {
      final p = parseFilmFavoritesImport(raw);
      if (p is! FilmFavoritesSnapshots) return {};
      return {
        for (final s in p.snapshots)
          ('${s['id'] ?? ''}'.isNotEmpty ? '${s['id']}' : jsonEncode(s)): s,
      };
    }

    final l = byId(local['favoritesExport'] ?? '');
    final r = byId(remote['favoritesExport'] ?? '');
    final out = <Map<String, dynamic>>[];
    for (final s in parsed.snapshots) {
      final id = '${s['id'] ?? ''}'.isNotEmpty
          ? '${s['id']}'
          : jsonEncode(s);
      final choice = choices['favoritesExport|$id'];
      if (choice == 'local') {
        if (l[id] != null) out.add(l[id]!);
      } else if (choice == 'remote') {
        if (r[id] != null) out.add(r[id]!);
      } else {
        out.add(s);
      }
    }
    return {'favoritesExport': buildFilmFavoritesExport(out)};
  }
  final merged = mergeZonePayloads(zone, local, remote);
  final result = Map<String, String>.of(merged);
  for (final field in {...local.keys, ...remote.keys}) {
    final fieldChoices = {
      for (final e in choices.entries)
        if (e.key.startsWith('$field|'))
          e.key.substring(field.length + 1): e.value,
    };
    if (fieldChoices.isEmpty) continue;
    if (_isListField(field)) {
      final l = {for (final e in _list(local[field] ?? '')) _identityOf(e): e};
      final r = {
        for (final e in _list(remote[field] ?? '')) _identityOf(e): e,
      };
      final out = <dynamic>[];
      final seen = <String>{};
      for (final e in _list(merged[field] ?? '')) {
        final id = _identityOf(e);
        seen.add(id);
        final choice = fieldChoices[id];
        if (choice == 'local') {
          if (l[id] != null) out.add(l[id]);
        } else if (choice == 'remote') {
          if (r[id] != null) out.add(r[id]);
        } else {
          out.add(e);
        }
      }
      // Items the merge dropped cannot exist (union), but
      // a chosen side entry missing above is appended.
      for (final e in fieldChoices.entries) {
        if (seen.contains(e.key)) continue;
        final picked = e.value == 'local' ? l[e.key] : r[e.key];
        if (picked != null) out.add(picked);
      }
      result[field] = jsonEncode(out);
    } else {
      final l = _map(local[field] ?? '');
      final r = _map(remote[field] ?? '');
      final out = _map(merged[field] ?? '');
      for (final e in fieldChoices.entries) {
        final picked = e.value == 'local' ? l[e.key] : r[e.key];
        if (picked == null) {
          out.remove(e.key);
        } else {
          out[e.key] = picked;
        }
      }
      result[field] = jsonEncode(out);
    }
  }
  return result;
}
