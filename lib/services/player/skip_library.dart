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
        ((value as num?)?.toInt() ?? 0).clamp(0, SkipSettings.maxSeconds);
    return SkipLibraryEntry(
      bangumiId: id,
      title: json['title']?.toString() ?? '',
      opSeconds: clampSeconds(json['op']),
      edSeconds: clampSeconds(json['ed']),
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class SkipLibrary {
  SkipLibrary._();

  static const int exportVersion = 1;

  // ---- pure codecs (unit-tested) ----

  /// Title sidecar: bangumiId -> {title, updatedAt}.
  static Map<int, ({String title, int updatedAtMs})> decodeTitles(String raw) {
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <int, ({String title, int updatedAtMs})>{};
      for (final entry in decoded.entries) {
        final id = int.tryParse(entry.key.toString());
        final value = entry.value;
        if (id == null || value is! Map) continue;
        result[id] = (
          title: value['title']?.toString() ?? '',
          updatedAtMs: (value['updatedAt'] as num?)?.toInt() ?? 0,
        );
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  static String encodeTitles(
    Map<int, ({String title, int updatedAtMs})> titles,
  ) {
    return jsonEncode(
      titles.map(
        (id, meta) => MapEntry(id.toString(), {
          'title': meta.title,
          'updatedAt': meta.updatedAtMs,
        }),
      ),
    );
  }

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

  static Future<void> _persist(List<SkipLibraryEntry> entries) async {
    await GStorage.putSetting(
      SettingsKeys.skipMemoryJson,
      SkipSettings.encodeOverrides({
        for (final e in entries)
          e.bangumiId: (opSeconds: e.opSeconds, edSeconds: e.edSeconds),
      }),
    );
    await GStorage.putSetting(
      SettingsKeys.skipLibraryTitlesJson,
      encodeTitles({
        for (final e in entries)
          e.bangumiId: (title: e.title, updatedAtMs: e.updatedAtMs),
      }),
    );
  }

  /// Records (or updates) the mark for one work. Called from the
  /// player sheet and the library editor; playback of the same
  /// work then applies it automatically via [SkipSettings].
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

  static Future<void> remove(int bangumiId) async {
    await _persist(entries()..removeWhere((e) => e.bangumiId == bangumiId));
  }

  static String exportJson() => encodeExport(entries());

  /// Imports an export document, merging by newest mark.
  /// Returns how many entries the document carried (0 = invalid).
  static Future<int> importJson(String raw) async {
    final incoming = decodeExport(raw);
    if (incoming.isEmpty) return 0;
    await _persist(mergeEntries(entries(), incoming));
    return incoming.length;
  }
}
