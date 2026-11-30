import 'package:anikumo/modules/history/history_module.dart';

/// Batch 286 (#22): watch progress for one collected
/// anime — how far the user got, and the percent when
/// (and only when) a trustworthy total is known.
///
/// BangumiItem carries no total-episode count locally
/// (the total only exists behind the episodes API), so
/// in the collect box [totalEpisodes] is null today and
/// the UI falls back to a plain "watched N episodes"
/// line; the percent path lights up wherever a total
/// becomes available.
class WatchProgress {
  const WatchProgress({
    required this.watchedEpisodes,
    required this.totalEpisodes,
    required this.percent,
  });

  /// Furthest episode reached (0 = never watched).
  final int watchedEpisodes;

  /// Total episodes when known, otherwise null.
  final int? totalEpisodes;

  /// 0–100, or null when the total is unknown/invalid
  /// or nothing has been watched yet.
  final int? percent;
}

/// Pure percent rule: unknown or non-positive totals
/// give null; reaching (or passing) the total is 100.
int? watchProgressPercent({
  required int watchedEpisodes,
  required int? totalEpisodes,
}) {
  if (totalEpisodes == null || totalEpisodes <= 0) return null;
  if (watchedEpisodes <= 0) return null;
  if (watchedEpisodes >= totalEpisodes) return 100;
  final percent = (watchedEpisodes * 100 / totalEpisodes).round();
  return percent.clamp(0, 100);
}

WatchProgress watchProgressFor({
  required int watchedEpisodes,
  int? totalEpisodes,
}) {
  return WatchProgress(
    watchedEpisodes: watchedEpisodes,
    totalEpisodes: totalEpisodes,
    percent: watchProgressPercent(
      watchedEpisodes: watchedEpisodes,
      totalEpisodes: totalEpisodes,
    ),
  );
}

/// Furthest episode reached per bangumi id, across all
/// history rows for that title (one row per source) —
/// the same "watched" definition the auto-archiver
/// (Batch 283) uses.
Map<int, int> watchedEpisodesById(List<History> histories) {
  final result = <int, int>{};
  for (final history in histories) {
    final id = history.bangumiItem.id;
    final watched = history.lastWatchEpisode;
    if (watched > (result[id] ?? 0)) result[id] = watched;
  }
  return result;
}
