import 'dart:convert';

import 'package:anikumo/services/plugin/source_speed_rank.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B385 (#33): source speed-test history archive.
///
/// Every completed run on the speed page appends one
/// record per probed source (time / source / latency /
/// success) so the trend chart can show how a source
/// behaves over time, not just its latest rank. Caps
/// keep the JSON small: at most [kSpeedHistoryPerSource]
/// records per source and [kSpeedHistoryTotal] overall,
/// oldest dropped first. Cancelled runs record nothing
/// (the page only calls [SourceSpeedHistoryStore.append]
/// on the same success path that saves the rank cache).
///
/// The key is declared locally (literal name) until the
/// parent registers it in SettingsKeys; the stored name
/// is the contract and must not change.
const sourceSpeedHistoryKey = SettingKey<String>(
  'sourceSpeedHistoryJson',
  '',
  group: SettingGroup.misc,
);

const int kSpeedHistoryPerSource = 30;
const int kSpeedHistoryTotal = 600;

class SourceSpeedRecord {
  const SourceSpeedRecord({
    required this.atMs,
    required this.kind,
    required this.id,
    required this.name,
    required this.ok,
    this.ms,
  });

  /// When the run finished (epoch ms).
  final int atMs;
  final SourceSpeedKind kind;

  /// Rule name for rule sources, entry id for film sources.
  final String id;
  final String name;
  final bool ok;

  /// Latency when [ok]; null on failure.
  final int? ms;

  String get sourceKey => '${kind.name}:$id';

  Map<String, Object?> toJson() => {
    'at': atMs,
    'kind': kind.name,
    'id': id,
    'name': name,
    'ok': ok,
    'ms': ms,
  };

  /// Tolerant decode: malformed rows return null.
  static SourceSpeedRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = switch (raw['kind']) {
      'rule' => SourceSpeedKind.rule,
      'film' => SourceSpeedKind.film,
      _ => null,
    };
    final id = raw['id'];
    final at = raw['at'];
    if (kind == null || id is! String || id.isEmpty || at is! num) {
      return null;
    }
    final ok = raw['ok'] == true;
    final rawMs = raw['ms'];
    return SourceSpeedRecord(
      atMs: at.toInt(),
      kind: kind,
      id: id,
      name: raw['name'] is String && (raw['name'] as String).isNotEmpty
          ? raw['name'] as String
          : id,
      ok: ok,
      ms: ok && rawMs is num && rawMs >= 0 ? rawMs.toInt() : null,
    );
  }
}

String encodeSourceSpeedHistory(List<SourceSpeedRecord> records) =>
    jsonEncode([for (final r in records) r.toJson()]);

/// Bad rows are dropped; result is oldest-first. Pure.
List<SourceSpeedRecord> decodeSourceSpeedHistory(String raw) {
  if (raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final records = <SourceSpeedRecord>[
      for (final row in decoded) ?SourceSpeedRecord.fromJson(row),
    ];
    records.sort((a, b) => a.atMs.compareTo(b.atMs));
    return records;
  } catch (_) {
    return const [];
  }
}

/// Applies the retention caps: per source first (keep
/// the newest [perSource]), then overall (keep the
/// newest [total]). Input order is preserved for the
/// survivors; input is not mutated. Pure.
List<SourceSpeedRecord> trimSourceSpeedHistory(
  List<SourceSpeedRecord> records, {
  int perSource = kSpeedHistoryPerSource,
  int total = kSpeedHistoryTotal,
}) {
  final counts = <String, int>{};
  final keptReversed = <SourceSpeedRecord>[];
  for (final record in records.reversed) {
    final count = counts[record.sourceKey] ?? 0;
    if (count >= perSource) continue;
    counts[record.sourceKey] = count + 1;
    keptReversed.add(record);
    if (keptReversed.length >= total) break;
  }
  return keptReversed.reversed.toList(growable: false);
}

/// Records grouped by source, each oldest-first; group
/// order follows each source's latest record, newest
/// first (so the picker leads with recently tested
/// sources). Pure.
Map<String, List<SourceSpeedRecord>> groupSourceSpeedHistory(
  List<SourceSpeedRecord> records,
) {
  final groups = <String, List<SourceSpeedRecord>>{};
  for (final record in records) {
    groups.putIfAbsent(record.sourceKey, () => []).add(record);
  }
  final entries = groups.entries.toList()
    ..sort((a, b) => b.value.last.atMs.compareTo(a.value.last.atMs));
  return Map.fromEntries(entries);
}

/// Summary numbers for one source's trend. Pure.
class SourceSpeedTrendStats {
  const SourceSpeedTrendStats({
    required this.count,
    required this.successRate,
    this.latestMs,
    this.averageMs,
    this.bestMs,
  });

  final int count;

  /// 0..1 over [count] records.
  final double successRate;
  final int? latestMs;
  final int? averageMs;
  final int? bestMs;
}

SourceSpeedTrendStats summarizeSourceSpeedTrend(
  List<SourceSpeedRecord> records,
) {
  if (records.isEmpty) {
    return const SourceSpeedTrendStats(count: 0, successRate: 0);
  }
  final okMs = [
    for (final r in records)
      if (r.ok && r.ms != null) r.ms!,
  ];
  return SourceSpeedTrendStats(
    count: records.length,
    successRate: records.where((r) => r.ok).length / records.length,
    latestMs: records.last.ok ? records.last.ms : null,
    averageMs: okMs.isEmpty
        ? null
        : (okMs.reduce((a, b) => a + b) / okMs.length).round(),
    bestMs: okMs.isEmpty ? null : okMs.reduce((a, b) => a < b ? a : b),
  );
}

abstract final class SourceSpeedHistoryStore {
  static List<SourceSpeedRecord> load() =>
      decodeSourceSpeedHistory(readSettingOrDefault(sourceSpeedHistoryKey));

  /// Appends one run's records, trims to the caps and
  /// persists; returns the stored history.
  static Future<List<SourceSpeedRecord>> append(
    List<SourceSpeedRecord> runRecords,
  ) async {
    if (runRecords.isEmpty) return load();
    final merged = trimSourceSpeedHistory([...load(), ...runRecords]);
    await GStorage.putSetting(
      sourceSpeedHistoryKey,
      encodeSourceSpeedHistory(merged),
    );
    return merged;
  }

  static Future<void> clear() => GStorage.putSetting(sourceSpeedHistoryKey, '');
}
