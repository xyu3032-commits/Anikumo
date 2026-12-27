import 'dart:convert';

import 'package:anikumo/services/plugin/source_speed_rank.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B360 (#47): one-page source health report — every rule
/// and film source gets a 0-100 health score from the
/// existing probe history (B321 health + B338 speed
/// ranking), and bad sources can be disabled in one tap.
/// Disabling never deletes: rule sources go on a disabled
/// list the multi-source search skips, film sources flip
/// their existing enabled flag; both can be re-enabled.

/// Health score for one source; null when never measured
/// (unknown is not zero). Success rate dominates, latency
/// breaks the rest. Pure.
int? sourceHealthScore(SourceSpeedEntry entry) {
  if (!entry.measured) return null;
  if (entry.failed) return 0;
  final rate = entry.successRate ?? 0;
  final ms = entry.ms ?? kSourceSlowThresholdMs;
  // 0ms -> full latency points, slow threshold -> none.
  final latencyRatio = (1 - ms / kSourceSlowThresholdMs).clamp(0.0, 1.0);
  return (rate * 70 + latencyRatio * 30).round().clamp(0, 100);
}

enum SourceHealthGrade { good, fair, poor, failed, unmeasured }

SourceHealthGrade sourceHealthGrade(SourceSpeedEntry entry) {
  final score = sourceHealthScore(entry);
  if (score == null) return SourceHealthGrade.unmeasured;
  if (entry.failed || score == 0) return SourceHealthGrade.failed;
  if (score >= 75) return SourceHealthGrade.good;
  if (score >= 45) return SourceHealthGrade.fair;
  return SourceHealthGrade.poor;
}

/// Chinese grade label key for S.t. Pure.
String sourceHealthGradeLabelKey(SourceHealthGrade grade) => switch (grade) {
  SourceHealthGrade.good => '健康',
  SourceHealthGrade.fair => '一般',
  SourceHealthGrade.poor => '较差',
  SourceHealthGrade.failed => '失效',
  SourceHealthGrade.unmeasured => '未检测',
};

class SourceHealthSummary {
  const SourceHealthSummary({
    required this.total,
    required this.good,
    required this.fair,
    required this.poor,
    required this.failed,
    required this.unmeasured,
    required this.averageScore,
  });
  final int total;
  final int good;
  final int fair;
  final int poor;
  final int failed;
  final int unmeasured;

  /// Mean over measured sources; null when none measured.
  final int? averageScore;
}

SourceHealthSummary summarizeSourceHealth(List<SourceSpeedEntry> entries) {
  var good = 0, fair = 0, poor = 0, failed = 0, unmeasured = 0;
  var scoreSum = 0, scored = 0;
  for (final e in entries) {
    switch (sourceHealthGrade(e)) {
      case SourceHealthGrade.good:
        good++;
      case SourceHealthGrade.fair:
        fair++;
      case SourceHealthGrade.poor:
        poor++;
      case SourceHealthGrade.failed:
        failed++;
      case SourceHealthGrade.unmeasured:
        unmeasured++;
    }
    final score = sourceHealthScore(e);
    if (score != null) {
      scoreSum += score;
      scored++;
    }
  }
  return SourceHealthSummary(
    total: entries.length,
    good: good,
    fair: fair,
    poor: poor,
    failed: failed,
    unmeasured: unmeasured,
    averageScore: scored == 0 ? null : (scoreSum / scored).round(),
  );
}

/// Worst first (failed, then lowest score), unmeasured
/// last — the report reads top-down by urgency. Pure.
List<SourceSpeedEntry> sortByHealthWorstFirst(List<SourceSpeedEntry> entries) {
  final sorted = [...entries];
  sorted.sort((a, b) {
    final sa = sourceHealthScore(a);
    final sb = sourceHealthScore(b);
    if (sa == null && sb == null) return a.name.compareTo(b.name);
    if (sa == null) return 1;
    if (sb == null) return -1;
    final byScore = sa.compareTo(sb);
    return byScore != 0 ? byScore : a.name.compareTo(b.name);
  });
  return sorted;
}

/// Sources the one-tap action disables: measured and
/// failed. Poor-but-alive sources stay enabled. Pure.
List<SourceSpeedEntry> disableCandidates(List<SourceSpeedEntry> entries) => [
  for (final e in entries)
    if (e.failed) e,
];

/// Disabled rule-source names codec. Pure.
Set<String> decodeDisabledRuleSources(String raw) {
  try {
    final data = jsonDecode(raw);
    if (data is List) {
      return {
        for (final v in data)
          if (v is String && v.trim().isNotEmpty) v.trim(),
      };
    }
  } catch (_) {}
  return {};
}

String encodeDisabledRuleSources(Set<String> names) =>
    jsonEncode(names.toList()..sort());

abstract final class DisabledRuleSources {
  static Set<String> load() => decodeDisabledRuleSources(
    readSettingOrDefault(SettingsKeys.disabledRuleSourcesJson),
  );

  static bool isDisabled(String pluginName) => load().contains(pluginName);

  static Future<void> setDisabled(String pluginName, bool disabled) async {
    final names = load();
    if (disabled) {
      names.add(pluginName);
    } else {
      names.remove(pluginName);
    }
    await GStorage.putSetting(
      SettingsKeys.disabledRuleSourcesJson,
      encodeDisabledRuleSources(names),
    );
  }

  static Future<void> disableAll(Iterable<String> pluginNames) async {
    final names = load()..addAll(pluginNames);
    await GStorage.putSetting(
      SettingsKeys.disabledRuleSourcesJson,
      encodeDisabledRuleSources(names),
    );
  }
}
