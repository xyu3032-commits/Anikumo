import 'dart:math' as math;

import 'package:anikumo/services/plugin/source_speed_history.dart';
import 'package:anikumo/services/plugin/source_speed_rank.dart';

/// B394 (#31): source availability score ranking over
/// the speed-test history archive. Score 0..100 blends
/// recency-weighted success rate (70%) with latency
/// (30%, log-scaled so 200ms vs 400ms matters less
/// than 2s vs 4s). Sources with fewer than
/// [kAvailabilityMinSamples] records are labelled
/// sample-poor and ranked after scored ones — a single
/// lucky probe must not top the table. Display only:
/// nothing here disables or deletes a source.
const int kAvailabilityMinSamples = 3;

class SourceAvailability {
  const SourceAvailability({
    required this.kind,
    required this.id,
    required this.name,
    required this.samples,
    required this.successRate,
    required this.weightedSuccessRate,
    this.averageMs,
    this.latestOk = false,
    this.lastAtMs = 0,
    this.score,
  });

  final SourceSpeedKind kind;
  final String id;
  final String name;
  final int samples;

  /// Plain success share 0..1.
  final double successRate;

  /// Success share with newer records weighted more
  /// (half-life ~7 days relative to the newest record).
  final double weightedSuccessRate;
  final int? averageMs;
  final bool latestOk;
  final int lastAtMs;

  /// 0..100, null when sample-poor.
  final double? score;

  bool get samplePoor => score == null;

  /// Chinese grade label key for S.t. Pure.
  String get gradeLabelKey {
    final s = score;
    if (s == null) return '样本不足';
    if (s >= 85) return '很可靠';
    if (s >= 65) return '较可靠';
    if (s >= 40) return '不稳定';
    return '经常失效';
  }
}

/// Latency component 0..1: 100ms → ~1, 1s → ~0.5,
/// 10s → ~0. Pure.
double availabilityLatencyScore(int averageMs) {
  if (averageMs <= 0) return 0;
  final score = 1 - (math.log(averageMs / 100) / math.log(100));
  return score.clamp(0.0, 1.0);
}

/// Ranks every source in [records], best score first,
/// sample-poor sources last (newest first among them).
/// Pure; input not mutated.
List<SourceAvailability> rankSourceAvailability(
  List<SourceSpeedRecord> records,
) {
  if (records.isEmpty) return const [];
  final newest = records.fold<int>(0, (m, r) => math.max(m, r.atMs));
  const halfLifeMs = 7 * 24 * 60 * 60 * 1000;
  final groups = groupSourceSpeedHistory(records);
  final result = <SourceAvailability>[];
  for (final group in groups.values) {
    var weightSum = 0.0;
    var okWeight = 0.0;
    var okCount = 0;
    var msSum = 0;
    var msCount = 0;
    for (final r in group) {
      final age = math.max(0, newest - r.atMs);
      final weight = math.pow(0.5, age / halfLifeMs).toDouble();
      weightSum += weight;
      if (r.ok) {
        okWeight += weight;
        okCount++;
        if (r.ms != null) {
          msSum += r.ms!;
          msCount++;
        }
      }
    }
    final weighted = weightSum == 0 ? 0.0 : okWeight / weightSum;
    final averageMs = msCount == 0 ? null : (msSum / msCount).round();
    final score = group.length < kAvailabilityMinSamples
        ? null
        : 100 *
              (0.7 * weighted +
                  0.3 *
                      (averageMs == null
                          ? 0
                          : availabilityLatencyScore(averageMs)));
    result.add(
      SourceAvailability(
        kind: group.last.kind,
        id: group.last.id,
        name: group.last.name,
        samples: group.length,
        successRate: okCount / group.length,
        weightedSuccessRate: weighted,
        averageMs: averageMs,
        latestOk: group.last.ok,
        lastAtMs: group.last.atMs,
        score: score,
      ),
    );
  }
  result.sort((a, b) {
    final sa = a.score, sb = b.score;
    if (sa != null && sb != null) {
      final byScore = sb.compareTo(sa);
      if (byScore != 0) return byScore;
    } else if (sa != null) {
      return -1;
    } else if (sb != null) {
      return 1;
    }
    return b.lastAtMs.compareTo(a.lastAtMs);
  });
  return result;
}
