import 'dart:convert';

import 'package:anikumo/services/liuguang/film_favorites_io.dart';

/// Batch 354 (#23): compare + merge for parked
/// WebDAV zone-sync conflicts. Before this batch the
/// conflicts page only offered "take remote" or
/// "keep local" with no counts and no merge; a user
/// who favorited different works on two devices had
/// to lose one side.
///
/// Merge rules (lossless union):
/// - favorites lists: union, de-duplicated by the
///   entry's identity (source+id / source+bookUrl /
///   title fallback); local order first.
/// - progress maps: union by key; on a shared key the
///   entry with the newer timestamp wins (updatedAtMs /
///   updatedAt), ties keep local.
/// - bookmark maps (book -> list, B367 #3): union per
///   book and per bookmark — the list value itself has no
///   timestamp, so key-level comparison used to drop the
///   whole remote list on a tie. Same-chapter conflicts
///   take the newer `at`; with no usable timestamp both
///   sides are kept rather than losing one.
/// - film favorites: union of snapshots by media id.
///
/// Nothing here writes storage — the page applies
/// the merged payload through ZoneSyncService and
/// re-bases the sync ledger so the next sync
/// uploads the merged result instead of
/// re-conflicting.

/// Entry counts per payload field, for the compare
/// view. Keys are the payload field names.
Map<String, int> zonePayloadCounts(String zone, Map<String, String> payload) {
  final counts = <String, int>{};
  for (final entry in payload.entries) {
    counts[entry.key] = _countValue(zone, entry.key, entry.value);
  }
  return counts;
}

int zonePayloadTotalCount(String zone, Map<String, String> payload) =>
    zonePayloadCounts(zone, payload).values.fold(0, (a, b) => a + b);

int _countValue(String zone, String field, String raw) {
  if (zone == 'film' && field == 'favoritesExport') {
    final parsed = parseFilmFavoritesImport(raw);
    return parsed is FilmFavoritesSnapshots ? parsed.snapshots.length : 0;
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) return decoded.length;
    if (decoded is Map) return decoded.length;
  } catch (_) {}
  return 0;
}

/// Merged payload for [zone]; unknown zones fall
/// back to the local payload unchanged.
Map<String, String> mergeZonePayloads(
  String zone,
  Map<String, String> local,
  Map<String, String> remote,
) {
  if (zone == 'film') {
    return {
      'favoritesExport': _mergeFilmFavorites(
        local['favoritesExport'] ?? '',
        remote['favoritesExport'] ?? '',
      ),
    };
  }
  if (zone != 'manga' && zone != 'novel') return Map.of(local);
  final fields = {...local.keys, ...remote.keys};
  return {
    for (final field in fields)
      field: field.toLowerCase().contains('favorites')
          ? _mergeList(local[field] ?? '', remote[field] ?? '')
          : field.toLowerCase().contains('bookmark')
          ? mergeBookmarkMaps(local[field] ?? '', remote[field] ?? '')
          : _mergeMap(local[field] ?? '', remote[field] ?? ''),
  };
}

String _identityOf(Map<dynamic, dynamic> entry) {
  final source = entry['source']?.toString() ?? '';
  final id = entry['id']?.toString() ?? '';
  if (id.isNotEmpty) return '$source:$id';
  final bookUrl = entry['bookUrl']?.toString() ?? '';
  if (bookUrl.isNotEmpty) return '$source::$bookUrl';
  final title = entry['title']?.toString() ?? '';
  return 'title:$title';
}

List<dynamic> _decodeList(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) return decoded;
  } catch (_) {}
  return const [];
}

Map<String, dynamic> _decodeMap(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) return decoded.cast<String, dynamic>();
  } catch (_) {}
  return {};
}

String _mergeList(String localRaw, String remoteRaw) {
  final seen = <String>{};
  final merged = <dynamic>[];
  for (final entry in [..._decodeList(localRaw), ..._decodeList(remoteRaw)]) {
    if (entry is Map) {
      if (!seen.add(_identityOf(entry))) continue;
    }
    merged.add(entry);
  }
  return jsonEncode(merged);
}

int _stampOf(dynamic entry) {
  if (entry is! Map) return 0;
  final ms = entry['updatedAtMs'];
  if (ms is num) return ms.toInt();
  final at = entry['updatedAt'];
  if (at is num) return at.toInt();
  if (at is String) {
    return DateTime.tryParse(at)?.millisecondsSinceEpoch ?? 0;
  }
  // Novel bookmarks stamp creation as `at` (createdAtMs).
  final created = entry['at'] ?? entry['createdAtMs'];
  if (created is num) return created.toInt();
  return 0;
}

String _mergeMap(String localRaw, String remoteRaw) {
  final merged = _decodeMap(localRaw);
  for (final entry in _decodeMap(remoteRaw).entries) {
    final existing = merged[entry.key];
    if (existing is List && entry.value is List) {
      // Map-of-lists values carry no key-level timestamp;
      // union the lists instead of dropping one side.
      merged[entry.key] = mergeBookmarkLists(
        existing,
        entry.value as List,
      );
    } else if (existing == null ||
        _stampOf(entry.value) > _stampOf(existing)) {
      merged[entry.key] = entry.value;
    }
  }
  return jsonEncode(merged);
}

/// B367 (#3): identity of one bookmark inside a book's list.
/// Novel bookmarks are keyed by chapter index `c` (the store
/// replaces same-chapter entries); generic entries fall back
/// to id, then to their full content.
String bookmarkIdentityOf(dynamic entry) {
  if (entry is Map) {
    final chapter = entry['c'] ?? entry['chapterIndex'];
    if (chapter is num) return 'c:${chapter.toInt()}';
    final id = entry['id']?.toString() ?? '';
    if (id.isNotEmpty) return 'id:$id';
  }
  return 'raw:${jsonEncode(entry)}';
}

/// B367 (#3): lossless union of two bookmark lists for one
/// book. Exact duplicates collapse; a same-identity conflict
/// keeps the newer-stamped entry, and when neither side has
/// a usable (or a strictly newer) timestamp BOTH entries are
/// kept — losing a bookmark is worse than listing a chapter
/// twice. Local order first, remote-only entries appended.
List<dynamic> mergeBookmarkLists(
  List<dynamic> local,
  List<dynamic> remote,
) {
  final merged = <dynamic>[];
  final indexByIdentity = <String, int>{};
  void add(dynamic entry, {required bool isRemote}) {
    final identity = bookmarkIdentityOf(entry);
    final at = indexByIdentity[identity];
    if (at == null) {
      indexByIdentity[identity] = merged.length;
      merged.add(entry);
      return;
    }
    final existing = merged[at];
    if (jsonEncode(existing) == jsonEncode(entry)) return;
    final existingStamp = _stampOf(existing);
    final entryStamp = _stampOf(entry);
    if (entryStamp > existingStamp) {
      merged[at] = entry;
    } else if (isRemote && entryStamp == existingStamp) {
      // No winner can be proven; keep both sides.
      merged.add(entry);
    }
    // Older remote entry loses to the local one.
  }

  for (final entry in local) {
    add(entry, isRemote: false);
  }
  for (final entry in remote) {
    add(entry, isRemote: true);
  }
  return merged;
}

/// B367 (#3): union of two bookmark payloads
/// (book key -> bookmark list), per book.
String mergeBookmarkMaps(String localRaw, String remoteRaw) {
  final merged = _decodeMap(localRaw);
  for (final entry in _decodeMap(remoteRaw).entries) {
    final existing = merged[entry.key];
    if (existing is List && entry.value is List) {
      merged[entry.key] = mergeBookmarkLists(existing, entry.value as List);
    } else if (existing == null) {
      merged[entry.key] = entry.value;
    } else if (_stampOf(entry.value) > _stampOf(existing)) {
      merged[entry.key] = entry.value;
    }
  }
  return jsonEncode(merged);
}

String _mergeFilmFavorites(String localRaw, String remoteRaw) {
  final seen = <String>{};
  final snapshots = <Map<String, dynamic>>[];
  for (final raw in [localRaw, remoteRaw]) {
    final parsed = parseFilmFavoritesImport(raw);
    if (parsed is! FilmFavoritesSnapshots) continue;
    for (final snapshot in parsed.snapshots) {
      final id = snapshot['id']?.toString() ?? '';
      final key = id.isNotEmpty ? id : jsonEncode(snapshot);
      if (seen.add(key)) snapshots.add(snapshot);
    }
  }
  return buildFilmFavoritesExport(snapshots);
}
