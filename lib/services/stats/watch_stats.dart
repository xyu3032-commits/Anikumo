import 'package:anikumo/modules/history/history_module.dart';

/// Aggregated viewing statistics derived from local playback history.
class WatchStats {
  const WatchStats({
    required this.totalEpisodes,
    required this.totalMinutes,
    required this.distinctAnime,
    required this.last7DaysEpisodes,
    required this.mostWatchedWeekday,
  });

  /// Distinct episodes with any recorded progress, across all anime.
  final int totalEpisodes;

  /// Sum of recorded per-episode progress, in whole minutes. This is
  /// time actually spent in the player, not episode runtime.
  final int totalMinutes;

  /// How many different anime appear in history.
  final int distinctAnime;

  /// Episodes touched per day for the last 7 days, oldest first;
  /// always exactly 7 entries.
  final List<int> last7DaysEpisodes;

  /// Weekday (1 = Monday … 7 = Sunday) with the most episode activity,
  /// or 0 when there is no data.
  final int mostWatchedWeekday;

  static const WatchStats empty = WatchStats(
    totalEpisodes: 0,
    totalMinutes: 0,
    distinctAnime: 0,
    last7DaysEpisodes: <int>[0, 0, 0, 0, 0, 0, 0],
    mostWatchedWeekday: 0,
  );
}

/// Pure aggregation over [histories]; [now] is injectable for tests.
WatchStats computeWatchStats(List<History> histories, {DateTime? now}) {
  if (histories.isEmpty) return WatchStats.empty;
  final reference = now ?? DateTime.now();
  final today = DateTime(reference.year, reference.month, reference.day);
  var totalEpisodes = 0;
  var totalMinutes = 0;
  final perDay = List<int>.filled(7, 0);
  final perWeekday = List<int>.filled(8, 0);
  for (final history in histories) {
    totalEpisodes += history.progresses.length;
    for (final progress in history.progresses.values) {
      totalMinutes += progress.progress.inMinutes;
      final updatedMs = progress.effectiveUpdatedAtMs(history.lastWatchTime);
      final updated = DateTime.fromMillisecondsSinceEpoch(updatedMs);
      final day = DateTime(updated.year, updated.month, updated.day);
      final daysAgo = today.difference(day).inDays;
      if (daysAgo >= 0 && daysAgo < 7) {
        perDay[6 - daysAgo] += 1;
      }
      perWeekday[updated.weekday] += 1;
    }
  }
  var bestWeekday = 0;
  var bestCount = 0;
  for (var weekday = 1; weekday <= 7; weekday++) {
    if (perWeekday[weekday] > bestCount) {
      bestCount = perWeekday[weekday];
      bestWeekday = weekday;
    }
  }
  return WatchStats(
    totalEpisodes: totalEpisodes,
    totalMinutes: totalMinutes,
    distinctAnime: histories.length,
    last7DaysEpisodes: perDay,
    mostWatchedWeekday: bestWeekday,
  );
}

/// One calendar month of anime viewing (Batch 286, #1).
class MonthlyWatchStat {
  const MonthlyWatchStat({
    required this.year,
    required this.month,
    required this.episodes,
    required this.minutes,
  });

  final int year;
  final int month;

  /// Episode-progress entries touched during the month.
  final int episodes;

  /// Sum of recorded progress for those entries, in minutes
  /// (same approximation as [WatchStats.totalMinutes]).
  final int minutes;
}

/// Pure monthly aggregation over [histories] for the last
/// [months] calendar months ending at [now]'s month, oldest
/// first; always exactly [months] entries, zero-filled.
List<MonthlyWatchStat> computeMonthlyWatchStats(
  List<History> histories, {
  DateTime? now,
  int months = 12,
}) {
  final reference = now ?? DateTime.now();
  // Month buckets keyed by year * 12 + (month - 1).
  final buckets = <int, ({int episodes, int minutes})>{};
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updatedMs = progress.effectiveUpdatedAtMs(history.lastWatchTime);
      final updated = DateTime.fromMillisecondsSinceEpoch(updatedMs);
      final key = updated.year * 12 + (updated.month - 1);
      final current = buckets[key] ?? (episodes: 0, minutes: 0);
      buckets[key] = (
        episodes: current.episodes + 1,
        minutes: current.minutes + progress.progress.inMinutes,
      );
    }
  }
  final endKey = reference.year * 12 + (reference.month - 1);
  return [
    for (var i = months - 1; i >= 0; i--)
      () {
        final key = endKey - i;
        final bucket = buckets[key] ?? (episodes: 0, minutes: 0);
        return MonthlyWatchStat(
          year: key ~/ 12,
          month: key % 12 + 1,
          episodes: bucket.episodes,
          minutes: bucket.minutes,
        );
      }(),
  ];
}
