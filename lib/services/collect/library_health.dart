import 'dart:convert';

import 'package:anikumo/services/i18n/app_strings.dart';

/// Batch 335 (#33): 收藏健康度 — a local audit of the
/// collection shelf: dead sources, missing covers,
/// duplicate entries, long-unwatched entries and
/// progress anomalies, plus cleanup suggestions.
/// Nothing is ever deleted here; the page asks the
/// user to confirm every single removal.

enum HealthIssueKind { deadSource, noCover, duplicate, stale, progressAnomaly }

/// One collected work flattened for the audit, so the
/// rules stay pure and testable without Hive boxes.
class HealthEntry {
  const HealthEntry({
    required this.id,
    required this.title,
    required this.coverUrl,
    required this.collectType,
    required this.collectedAt,
    this.totalEpisodes = 0,
    this.watchedEpisodes = 0,
    this.lastWatchAt,
    this.sourceNames = const [],
  });

  final int id;
  final String title;
  final String coverUrl;

  /// 1 在看 / 2 想看 / 3 搁置 / 4 看过 / 5 抛弃.
  final int collectType;
  final DateTime collectedAt;
  final int totalEpisodes;
  final int watchedEpisodes;
  final DateTime? lastWatchAt;

  /// Playback sources seen in history for this work.
  final List<String> sourceNames;

  DateTime get lastActivity {
    final watched = lastWatchAt;
    if (watched != null && watched.isAfter(collectedAt)) return watched;
    return collectedAt;
  }
}

class HealthIssue {
  const HealthIssue({
    required this.entryId,
    required this.title,
    required this.kind,
    required this.detail,
  });

  final int entryId;
  final String title;
  final HealthIssueKind kind;

  /// Machine-readable detail (source names, day count,
  /// watched/total) the page renders localized.
  final String detail;

  Map<String, Object?> toJson() => {
    'id': entryId,
    'title': title,
    'kind': kind.name,
    'detail': detail,
  };
}

class HealthReport {
  const HealthReport({
    required this.total,
    required this.issues,
    required this.score,
    required this.suggestedRemovalIds,
  });

  final int total;
  final List<HealthIssue> issues;

  /// 0–100; 100 when the shelf is empty or clean.
  final int score;

  /// Duplicate extras and dead-source entries the user
  /// may want to remove — suggestions only.
  final List<int> suggestedRemovalIds;

  int countOf(HealthIssueKind kind) =>
      issues.where((issue) => issue.kind == kind).length;

  List<HealthIssue> issuesOf(HealthIssueKind kind) =>
      issues.where((issue) => issue.kind == kind).toList();
}

/// Title key for duplicate detection: case/space/
/// punctuation-insensitive so the same work collected
/// under slightly different titles still collides.
String normalizeHealthTitle(String title) {
  return title
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\-_·・:：!！?？~～「」『』\[\]()（）]'), '')
      .trim();
}

/// Runs the audit. [installedSources] is the set of
/// currently installed rule/source names; an entry is
/// dead-source only when history proves it was played
/// from sources that are all gone now.
HealthReport analyzeLibraryHealth({
  required List<HealthEntry> entries,
  required Set<String> installedSources,
  required DateTime now,
  int staleDays = 180,
}) {
  final issues = <HealthIssue>[];
  final suggested = <int>{};

  // Duplicates: same id twice, or same normalized title
  // under different ids. The earliest-collected copy is
  // kept; later extras are flagged (and suggested).
  final byId = <int, List<HealthEntry>>{};
  final byTitle = <String, List<HealthEntry>>{};
  for (final entry in entries) {
    byId.putIfAbsent(entry.id, () => []).add(entry);
    final key = normalizeHealthTitle(entry.title);
    if (key.isNotEmpty) byTitle.putIfAbsent(key, () => []).add(entry);
  }
  final duplicateExtras = <HealthEntry>{};
  void flagExtras(List<HealthEntry> group) {
    if (group.length < 2) return;
    final sorted = [...group]
      ..sort((a, b) => a.collectedAt.compareTo(b.collectedAt));
    duplicateExtras.addAll(sorted.skip(1));
  }

  byId.values.forEach(flagExtras);
  byTitle.values.forEach(flagExtras);

  for (final entry in entries) {
    if (duplicateExtras.contains(entry)) {
      issues.add(
        HealthIssue(
          entryId: entry.id,
          title: entry.title,
          kind: HealthIssueKind.duplicate,
          detail: entry.title,
        ),
      );
      suggested.add(entry.id);
    }
    if (entry.coverUrl.trim().isEmpty) {
      issues.add(
        HealthIssue(
          entryId: entry.id,
          title: entry.title,
          kind: HealthIssueKind.noCover,
          detail: '',
        ),
      );
    }
    if (entry.sourceNames.isNotEmpty &&
        entry.sourceNames.every((name) => !installedSources.contains(name))) {
      issues.add(
        HealthIssue(
          entryId: entry.id,
          title: entry.title,
          kind: HealthIssueKind.deadSource,
          detail: entry.sourceNames.join(', '),
        ),
      );
      suggested.add(entry.id);
    }
    final idleDays = now.difference(entry.lastActivity).inDays;
    if ((entry.collectType == 1 || entry.collectType == 2) &&
        idleDays >= staleDays) {
      issues.add(
        HealthIssue(
          entryId: entry.id,
          title: entry.title,
          kind: HealthIssueKind.stale,
          detail: '$idleDays',
        ),
      );
    }
    final anomaly = _progressAnomaly(entry);
    if (anomaly != null) {
      issues.add(
        HealthIssue(
          entryId: entry.id,
          title: entry.title,
          kind: HealthIssueKind.progressAnomaly,
          detail: anomaly,
        ),
      );
    }
  }

  return HealthReport(
    total: entries.length,
    issues: issues,
    score: _score(entries.length, issues),
    suggestedRemovalIds: suggested.toList()..sort(),
  );
}

String? _progressAnomaly(HealthEntry entry) {
  if (entry.watchedEpisodes < 0 || entry.totalEpisodes < 0) {
    return 'negative';
  }
  if (entry.totalEpisodes > 0 && entry.watchedEpisodes > entry.totalEpisodes) {
    return '${entry.watchedEpisodes}/${entry.totalEpisodes}';
  }
  // Still marked 在看 although every episode is watched.
  if (entry.collectType == 1 &&
      entry.totalEpisodes > 0 &&
      entry.watchedEpisodes >= entry.totalEpisodes) {
    return 'finished-but-watching';
  }
  return null;
}

int _score(int total, List<HealthIssue> issues) {
  if (total <= 0 || issues.isEmpty) return 100;
  const weights = {
    HealthIssueKind.deadSource: 4,
    HealthIssueKind.duplicate: 4,
    HealthIssueKind.progressAnomaly: 3,
    HealthIssueKind.noCover: 2,
    HealthIssueKind.stale: 1,
  };
  var penalty = 0;
  for (final issue in issues) {
    penalty += weights[issue.kind] ?? 1;
  }
  // Scale by shelf size so a big clean-ish shelf is not
  // punished like a tiny broken one; cap the deduction.
  final scaled = (penalty * 10 / total).ceil().clamp(0, 90);
  return 100 - scaled;
}

/// Exportable JSON report (copied/shared by the page).
String encodeHealthReportJson(HealthReport report, DateTime now) {
  return const JsonEncoder.withIndent(' ').convert({
    'app': 'Anikumo',
    'kind': 'library-health',
    'version': 1,
    'generatedAt': now.toIso8601String(),
    'total': report.total,
    'score': report.score,
    'counts': {
      for (final kind in HealthIssueKind.values)
        kind.name: report.countOf(kind),
    },
    'suggestedRemovalIds': report.suggestedRemovalIds,
    'issues': [for (final issue in report.issues) issue.toJson()],
  });
}

/// Localized labels for the report page.
String healthKindLabel(HealthIssueKind kind) => switch (kind) {
  HealthIssueKind.deadSource => S.t('失效源'),
  HealthIssueKind.noCover => S.t('无封面'),
  HealthIssueKind.duplicate => S.t('重复条目'),
  HealthIssueKind.stale => S.t('长期未看'),
  HealthIssueKind.progressAnomaly => S.t('进度异常'),
};

String healthDetailLabel(HealthIssue issue) => switch (issue.kind) {
  HealthIssueKind.deadSource => S.f('原播放源已不在：{}', [issue.detail]),
  HealthIssueKind.noCover => S.t('没有封面图'),
  HealthIssueKind.duplicate => S.t('与另一条收藏同名，建议保留较早一条'),
  HealthIssueKind.stale => S.f('已 {} 天没有观看动态', [issue.detail]),
  HealthIssueKind.progressAnomaly => switch (issue.detail) {
    'finished-but-watching' => S.t('已看完全部集数，仍标记为在看'),
    'negative' => S.t('进度数据为负数'),
    _ => S.f('已看集数超过总集数（{}）', [issue.detail]),
  },
};
