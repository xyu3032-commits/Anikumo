import 'dart:convert';

import 'package:anikumo/services/player/skip_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// One user-marked OP/ED skip point set for one work (B330 #23).
///
/// The lengths themselves live in the existing per-bangumi override
/// store ([SettingsKeys.skipMemoryJson], applied automatically by
/// the player); this library only adds the work title + timestamp
/// sidecar so the marks can be browsed, edited, deleted and
/// exported/imported as JSON. No built-in data, no marketplace —
/// only marks the user made themselves.
class SkipLibraryEntry {
  const SkipLibraryEntry({
    required this.bangumiId,
    required this.title,
    required this.opSeconds,
    required this.edSeconds,
    required this.updatedAtMs,
  });

  final int bangumiId;
  final String title;
  final int opSeconds;
  final int edSeconds;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => {
    'id': bangumiId,
    'title': title,
    'op': opSeconds,
    'ed': edSeconds,
    'updatedAt': updatedAtMs,
  };

  static SkipLibraryEntry? fromJson(Map<dynamic, dynamic> json) {
    final id =
        (json['id'] as num?)?.toInt() ??
        int.tryParse(json['id']?.toString() ?? '');
    if (id == null || id <= 0) return null;
    int clampSeconds(Object? value) =>
        ((value is num ? value.toInt() : 0)).clamp(0, SkipSettings.maxSeconds);
    return SkipLibraryEntry(
      bangumiId: id,
      title: json['title']?.toString() ?? '',
      opSeconds: clampSeconds(json['op']),
      edSeconds: clampSeconds(json['ed']),
      updatedAtMs: json['updatedAt'] is num
          ? (json['updatedAt'] as num).toInt()
          : 0,
    );
  }
}

class SkipLibrary {
  SkipLibrary._();

  static const int exportVersion = 1;

  // ---- pure codecs (unit-tested) ----

  /// Title sidecar: bangumiId -> {title, updatedAt}.
  /// B375: bad rows are isolated into the rich result's
  /// badRows and preserved verbatim on rewrite; a wholly
  /// unreadable document is flagged corrupt.
  static ({
    Map<int, ({String title, int updatedAtMs})> titles,
    Map<String, dynamic> badRows,
    bool corrupt,
  })
  decodeTitlesRich(String raw) {
    final titles = <int, ({String title, int updatedAtMs})>{};
    final badRows = <String, dynamic>{};
    if (raw.trim().isEmpty) {
      return (titles: titles, badRows: badRows, corrupt: false);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return (titles: titles, badRows: badRows, corrupt: true);
    }
    if (decoded is! Map) {
      return (titles: titles, badRows: badRows, corrupt: true);
    }
    for (final entry in decoded.entries) {
      final key = entry.key.toString();
      final id = int.tryParse(key);
      final value = entry.value;
      if (id == null || value is! Map) {
        badRows[key] = value;
        continue;
      }
      final updatedAt = value['updatedAt'];
      if (updatedAt != null && updatedAt is! num) {
        badRows[key] = value;
        continue;
      }
      titles[id] = (
        title: value['title']?.toString() ?? '',
        updatedAtMs: (updatedAt as num?)?.toInt() ?? 0,
      );
    }
    return (titles: titles, badRows: badRows, corrupt: false);
  }

  static Map<int, ({String title, int updatedAtMs})> decodeTitles(String raw) =>
      decodeTitlesRich(raw).titles;

  static String encodeTitlesRich(
    Map<int, ({String title, int updatedAtMs})> titles,
    Map<String, dynamic> badRows,
  ) {
    return jsonEncode({
      for (final e in badRows.entries) e.key: e.value,
      for (final e in titles.entries)
        e.key.toString(): {
          'title': e.value.title,
          'updatedAt': e.value.updatedAtMs,
        },
    });
  }

  static String encodeTitles(
    Map<int, ({String title, int updatedAtMs})> titles,
  ) => encodeTitlesRich(titles, const {});

  /// Joins overrides with the title sidecar, newest first. Works
  /// marked before titles existed show an empty title.
  static List<SkipLibraryEntry> joinEntries(
    Map<int, SkipLengths> overrides,
    Map<int, ({String title, int updatedAtMs})> titles,
  ) {
    final entries = [
      for (final e in overrides.entries)
        SkipLibraryEntry(
          bangumiId: e.key,
          title: titles[e.key]?.title ?? '',
          opSeconds: e.value.opSeconds,
          edSeconds: e.value.edSeconds,
          updatedAtMs: titles[e.key]?.updatedAtMs ?? 0,
        ),
    ];
    entries.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return entries;
  }

  static String encodeExport(List<SkipLibraryEntry> entries) {
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'anikumo',
      'kind': 'skip-library',
      'version': exportVersion,
      'entries': [for (final e in entries) e.toJson()],
    });
  }

  /// Parses an export document; also accepts a bare entry list.
  /// Invalid rows are dropped, never throws.
  static List<SkipLibraryEntry> decodeExport(String raw) {
    try {
      final decoded = jsonDecode(raw);
      final list = decoded is Map ? decoded['entries'] : decoded;
      if (list is! List) return const [];
      final byId = <int, SkipLibraryEntry>{};
      for (final row in list) {
        if (row is! Map) continue;
        final entry = SkipLibraryEntry.fromJson(row);
        if (entry != null) byId[entry.bangumiId] = entry;
      }
      return byId.values.toList();
    } catch (_) {
      return const [];
    }
  }

  /// Merge rule for import: the newer mark wins per work; ties
  /// keep the existing one.
  static List<SkipLibraryEntry> mergeEntries(
    List<SkipLibraryEntry> existing,
    List<SkipLibraryEntry> incoming,
  ) {
    final byId = {for (final e in existing) e.bangumiId: e};
    for (final entry in incoming) {
      final current = byId[entry.bangumiId];
      if (current == null || entry.updatedAtMs > current.updatedAtMs) {
        byId[entry.bangumiId] = entry;
      }
    }
    final merged = byId.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return merged;
  }

  // ---- store ----

  static List<SkipLibraryEntry> entries() {
    return joinEntries(
      SkipSettings.decodeOverrides(
        GStorage.getSetting(SettingsKeys.skipMemoryJson),
      ),
      decodeTitles(GStorage.getSetting(SettingsKeys.skipLibraryTitlesJson)),
    );
  }

  /// Rewrites both stores from [entries]. B375: rows
  /// whose lengths did not change keep their provenance
  /// (a learned/unset end must not silently become a
  /// manual mark just because another work was edited),
  /// bad rows survive verbatim, and a corrupt store is
  /// never clobbered. Returns false when nothing was
  /// written because a store was unreadable.
  static Future<bool> _persist(List<SkipLibraryEntry> entries) async {
    final overrides = SkipSettings.decodeOverridesRich(
      GStorage.getSetting(SettingsKeys.skipMemoryJson),
    );
    final titles = decodeTitlesRich(
      GStorage.getSetting(SettingsKeys.skipLibraryTitlesJson),
    );
    if (overrides.corrupt || titles.corrupt) return false;
    final nextOverrides = <int, SkipOverride>{};
    final nextTitles = <int, ({String title, int updatedAtMs})>{};
    for (final e in entries) {
      final existing = overrides.entries[e.bangumiId];
      final unchanged =
          existing != null &&
          existing.opSeconds == e.opSeconds &&
          existing.edSeconds == e.edSeconds;
      nextOverrides[e.bangumiId] = SkipOverride(
        opSeconds: e.opSeconds,
        edSeconds: e.edSeconds,
        opSource: unchanged ? existing.opSource : SkipMarkSource.manual,
        edSource: unchanged ? existing.edSource : SkipMarkSource.manual,
      );
      nextTitles[e.bangumiId] = (title: e.title, updatedAtMs: e.updatedAtMs);
    }
    await GStorage.putSetting(
      SettingsKeys.skipMemoryJson,
      SkipSettings.encodeOverridesRich(nextOverrides, overrides.badRows),
    );
    await GStorage.putSetting(
      SettingsKeys.skipLibraryTitlesJson,
      encodeTitlesRich(nextTitles, titles.badRows),
    );
    return true;
  }

  /// Records (or updates) the manual mark for one work.
  /// Called from the player sheet and the library editor;
  /// playback of the same work then applies it
  /// automatically via [SkipSettings].
  static Future<void> upsert({
    required int bangumiId,
    required String title,
    required int opSeconds,
    required int edSeconds,
    int? nowMs,
  }) async {
    final list = entries()
      ..removeWhere((e) => e.bangumiId == bangumiId)
      ..add(
        SkipLibraryEntry(
          bangumiId: bangumiId,
          title: title,
          opSeconds: opSeconds.clamp(0, SkipSettings.maxSeconds),
          edSeconds: edSeconds.clamp(0, SkipSettings.maxSeconds),
          updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
        ),
      );
    await _persist(list);
  }

  /// B375: records one learned end (B368) without
  /// touching the other end or the global default.
  /// Returns false — and writes nothing — when that end
  /// already carries a manual mark (learning never
  /// overwrites the user), when the learned value is
  /// effectively the one already stored (the auto-skip
  /// seek itself must not re-teach every episode), or
  /// when a store is corrupt.
  static Future<bool> upsertLearned({
    required int bangumiId,
    required String title,
    int? opSeconds,
    int? edSeconds,
    int? nowMs,
  }) async {
    if (opSeconds == null && edSeconds == null) return false;
    final overrides = SkipSettings.decodeOverridesRich(
      GStorage.getSetting(SettingsKeys.skipMemoryJson),
    );
    final titles = decodeTitlesRich(
      GStorage.getSetting(SettingsKeys.skipLibraryTitlesJson),
    );
    if (overrides.corrupt || titles.corrupt) return false;
    final existing = overrides.entries[bangumiId];
    bool blocked(int? learned, int? stored, SkipMarkSource? source) {
      if (learned == null) return false;
      if (source == SkipMarkSource.manual) return true;
      if (source == SkipMarkSource.learned &&
          stored != null &&
          (learned - stored).abs() <= 2) {
        return true;
      }
      return false;
    }

    if (blocked(opSeconds, existing?.opSeconds, existing?.opSource) ||
        blocked(edSeconds, existing?.edSeconds, existing?.edSource)) {
      return false;
    }
    final nextOverrides = {...overrides.entries};
    nextOverrides[bangumiId] = SkipOverride(
      opSeconds: (opSeconds ?? existing?.opSeconds ?? 0).clamp(
        0,
        SkipSettings.maxSeconds,
      ),
      edSeconds: (edSeconds ?? existing?.edSeconds ?? 0).clamp(
        0,
        SkipSettings.maxSeconds,
      ),
      opSource: opSeconds != null
          ? SkipMarkSource.learned
          : existing?.opSource ?? SkipMarkSource.unset,
      edSource: edSeconds != null
          ? SkipMarkSource.learned
          : existing?.edSource ?? SkipMarkSource.unset,
    );
    final nextTitles = {...titles.titles};
    nextTitles[bangumiId] = (
      title: title,
      updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    await GStorage.putSetting(
      SettingsKeys.skipMemoryJson,
      SkipSettings.encodeOverridesRich(nextOverrides, overrides.badRows),
    );
    await GStorage.putSetting(
      SettingsKeys.skipLibraryTitlesJson,
      encodeTitlesRich(nextTitles, titles.badRows),
    );
    return true;
  }

  /// B376 (M4): records only the ends the user actually
  /// changed in the player skip sheet (null = untouched).
  /// The untouched end keeps its stored value/source —
  /// or stays [SkipMarkSource.unset] so it keeps
  /// following the global default instead of freezing
  /// today's default into a manual mark. Returns false
  /// when nothing was written (no changed end, or a
  /// corrupt store).
  static Future<bool> upsertManualEnds({
    required int bangumiId,
    required String title,
    int? opSeconds,
    int? edSeconds,
    int? nowMs,
  }) async {
    if (opSeconds == null && edSeconds == null) return false;
    final overrides = SkipSettings.decodeOverridesRich(
      GStorage.getSetting(SettingsKeys.skipMemoryJson),
    );
    final titles = decodeTitlesRich(
      GStorage.getSetting(SettingsKeys.skipLibraryTitlesJson),
    );
    if (overrides.corrupt || titles.corrupt) return false;
    final existing = overrides.entries[bangumiId];
    final nextOverrides = {...overrides.entries};
    nextOverrides[bangumiId] = SkipOverride(
      opSeconds: (opSeconds ?? existing?.opSeconds ?? 0).clamp(
        0,
        SkipSettings.maxSeconds,
      ),
      edSeconds: (edSeconds ?? existing?.edSeconds ?? 0).clamp(
        0,
        SkipSettings.maxSeconds,
      ),
      opSource: opSeconds != null
          ? SkipMarkSource.manual
          : existing?.opSource ?? SkipMarkSource.unset,
      edSource: edSeconds != null
          ? SkipMarkSource.manual
          : existing?.edSource ?? SkipMarkSource.unset,
    );
    final nextTitles = {...titles.titles};
    nextTitles[bangumiId] = (
      title: title,
      updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    await GStorage.putSetting(
      SettingsKeys.skipMemoryJson,
      SkipSettings.encodeOverridesRich(nextOverrides, overrides.badRows),
    );
    await GStorage.putSetting(
      SettingsKeys.skipLibraryTitlesJson,
      encodeTitlesRich(nextTitles, titles.badRows),
    );
    return true;
  }

  static Future<void> remove(int bangumiId) async {
    await _persist(entries()..removeWhere((e) => e.bangumiId == bangumiId));
  }

  static String exportJson() => encodeExport(entries());

  /// Imports an export document, merging by newest mark.
  /// Returns how many entries the document carried (0 = invalid).
  static Future<int> importJson(String raw) async {
    final incoming = decodeExport(raw);
    if (incoming.isEmpty) return 0;
    final saved = await _persist(mergeEntries(entries(), incoming));
    return saved ? incoming.length : 0;
  }
}
