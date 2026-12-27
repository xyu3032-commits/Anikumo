import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// Effective intro/outro skip lengths for one bangumi, in seconds.
typedef SkipLengths = ({int opSeconds, int edSeconds});

/// Where one end of a per-work skip mark came from (B375).
///
/// - [manual]: the user set it explicitly (player sheet /
///   library editor / import). Learning must never
///   overwrite it.
/// - [learned]: inferred from a manual seek (B368).
///   Learning may refine it.
/// - [unset]: this end was never marked for the work, so
///   the global default still applies. Storing the
///   current default here instead would freeze it —
///   later default changes would stop applying to the
///   work (the pre-B375 learning bug).
enum SkipMarkSource { manual, learned, unset }

SkipMarkSource _sourceFromName(Object? raw) => switch (raw) {
  'learned' => SkipMarkSource.learned,
  'unset' => SkipMarkSource.unset,
  _ => SkipMarkSource.manual,
};

/// One work's stored override with per-end provenance.
class SkipOverride {
  const SkipOverride({
    required this.opSeconds,
    required this.edSeconds,
    this.opSource = SkipMarkSource.manual,
    this.edSource = SkipMarkSource.manual,
  });

  final int opSeconds;
  final int edSeconds;
  final SkipMarkSource opSource;
  final SkipMarkSource edSource;

  SkipLengths get lengths => (opSeconds: opSeconds, edSeconds: edSeconds);

  Map<String, dynamic> toJson() => {
    'op': opSeconds,
    'ed': edSeconds,
    // Legacy rows carry no source and read back as manual;
    // only non-manual ends need the extra fields.
    if (opSource != SkipMarkSource.manual) 'opSrc': opSource.name,
    if (edSource != SkipMarkSource.manual) 'edSrc': edSource.name,
  };
}

/// Result of decoding the override store: the usable rows,
/// the raw rows that could not be understood (kept
/// verbatim so a rewrite never silently deletes them),
/// and whether the whole document was unreadable (in
/// which case callers must not overwrite it at all).
typedef SkipOverridesDecode = ({
  Map<int, SkipOverride> entries,
  Map<String, dynamic> badRows,
  bool corrupt,
});

/// OP/ED skip memory: a global default plus per-bangumi overrides.
///
/// The player applies the OP length by seeking once when an episode
/// starts, and the ED length by seeking to the end early (which lets
/// the existing auto-play-next machinery take over). Overrides are
/// stored as one JSON string in the settings box, no codegen needed.
class SkipSettings {
  SkipSettings._();

  static const int maxSeconds = 600;

  /// Pure resolution: a per-bangumi override wins over the global
  /// default, field by field; everything is clamped to a sane range.
  static SkipLengths resolve({
    required SkipLengths? override,
    required int defaultOp,
    required int defaultEd,
  }) {
    return (
      opSeconds: (override?.opSeconds ?? defaultOp)
          .clamp(0, maxSeconds)
          .toInt(),
      edSeconds: (override?.edSeconds ?? defaultEd)
          .clamp(0, maxSeconds)
          .toInt(),
    );
  }

  /// B375: per-row isolation. One malformed row (string
  /// seconds, non-map value, unparseable id) lands in
  /// [SkipOverridesDecode.badRows] instead of throwing
  /// the whole store away; a wholly unreadable document
  /// is flagged corrupt so writers refuse to clobber it.
  static SkipOverridesDecode decodeOverridesRich(String raw) {
    final entries = <int, SkipOverride>{};
    final badRows = <String, dynamic>{};
    if (raw.trim().isEmpty) {
      return (entries: entries, badRows: badRows, corrupt: false);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return (entries: entries, badRows: badRows, corrupt: true);
    }
    if (decoded is! Map) {
      return (entries: entries, badRows: badRows, corrupt: true);
    }
    for (final entry in decoded.entries) {
      final key = entry.key.toString();
      final id = int.tryParse(key);
      final value = entry.value;
      if (id == null || value is! Map) {
        badRows[key] = value;
        continue;
      }
      final op = value['op'];
      final ed = value['ed'];
      if ((op != null && op is! num) || (ed != null && ed is! num)) {
        badRows[key] = value;
        continue;
      }
      entries[id] = SkipOverride(
        opSeconds: ((op as num?)?.toInt() ?? 0).clamp(0, maxSeconds),
        edSeconds: ((ed as num?)?.toInt() ?? 0).clamp(0, maxSeconds),
        opSource: _sourceFromName(value['opSrc']),
        edSource: _sourceFromName(value['edSrc']),
      );
    }
    return (entries: entries, badRows: badRows, corrupt: false);
  }

  static String encodeOverridesRich(
    Map<int, SkipOverride> entries,
    Map<String, dynamic> badRows,
  ) {
    return jsonEncode({
      for (final e in badRows.entries) e.key: e.value,
      for (final e in entries.entries) e.key.toString(): e.value.toJson(),
    });
  }

  static Map<int, SkipLengths> decodeOverrides(String raw) {
    final decoded = decodeOverridesRich(raw);
    return {for (final e in decoded.entries.entries) e.key: e.value.lengths};
  }

  static String encodeOverrides(Map<int, SkipLengths> overrides) {
    return jsonEncode(
      overrides.map(
        (id, lengths) => MapEntry(id.toString(), {
          'op': lengths.opSeconds,
          'ed': lengths.edSeconds,
        }),
      ),
    );
  }

  /// The skip lengths that apply to [bangumiId] right now.
  /// An end stored as [SkipMarkSource.unset] falls back
  /// to the global default instead of shadowing it.
  static SkipLengths effectiveFor(int bangumiId) {
    final decoded = decodeOverridesRich(
      GStorage.getSetting(SettingsKeys.skipMemoryJson),
    );
    final override = decoded.entries[bangumiId];
    final defaultOp = GStorage.getSetting(SettingsKeys.defaultOpSkipSeconds);
    final defaultEd = GStorage.getSetting(SettingsKeys.defaultEdSkipSeconds);
    if (override == null) {
      return resolve(
        override: null,
        defaultOp: defaultOp,
        defaultEd: defaultEd,
      );
    }
    return resolve(
      override: (
        opSeconds: override.opSource == SkipMarkSource.unset
            ? defaultOp
            : override.opSeconds,
        edSeconds: override.edSource == SkipMarkSource.unset
            ? defaultEd
            : override.edSeconds,
      ),
      defaultOp: defaultOp,
      defaultEd: defaultEd,
    );
  }

  /// Persists [lengths] as the manual override for
  /// [bangumiId]. An override equal to the current global
  /// defaults is dropped instead — it would only shadow
  /// future default changes. A corrupt store is left
  /// untouched rather than overwritten with one row.
  static Future<void> saveOverride(int bangumiId, SkipLengths lengths) async {
    final decoded = decodeOverridesRich(
      GStorage.getSetting(SettingsKeys.skipMemoryJson),
    );
    if (decoded.corrupt) return;
    final entries = {...decoded.entries};
    final defaults = resolve(
      override: null,
      defaultOp: GStorage.getSetting(SettingsKeys.defaultOpSkipSeconds),
      defaultEd: GStorage.getSetting(SettingsKeys.defaultEdSkipSeconds),
    );
    if (lengths == defaults) {
      entries.remove(bangumiId);
    } else {
      entries[bangumiId] = SkipOverride(
        opSeconds: lengths.opSeconds.clamp(0, maxSeconds),
        edSeconds: lengths.edSeconds.clamp(0, maxSeconds),
      );
    }
    await GStorage.putSetting(
      SettingsKeys.skipMemoryJson,
      encodeOverridesRich(entries, decoded.badRows),
    );
  }
}
