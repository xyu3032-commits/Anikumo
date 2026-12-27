import 'package:anikumo/services/stats/mood_log.dart';

/// B372 (#25): mood diary monthly aggregation over the
/// existing MoodLog entries (recorded after finishing an
/// episode/film, or added manually on the diary page).
class MoodMonthStats {
  const MoodMonthStats({
    required this.entries,
    required this.dailyAverage,
    required this.average,
    required this.dominantMoodId,
    required this.countByMood,
  });

  /// Entries in the month, newest first.
  final List<MoodEntry> entries;

  /// Day-of-month (1..31) -> mean valence that day;
  /// days without entries are absent (curve breaks,
  /// never interpolated through invented points).
  final Map<int, double> dailyAverage;
  final double? average;
  final String? dominantMoodId;
  final Map<String, int> countByMood;
}

MoodMonthStats moodMonthStats(
  List<MoodEntry> all, {
  required int year,
  required int month,
}) {
  final entries = [
    for (final e in all)
      if (e.createdMs > 0 &&
          DateTime.fromMillisecondsSinceEpoch(e.createdMs).year == year &&
          DateTime.fromMillisecondsSinceEpoch(e.createdMs).month == month)
        e,
  ]..sort((a, b) => b.createdMs.compareTo(a.createdMs));
  final sums = <int, int>{};
  final counts = <int, int>{};
  final byMood = <String, int>{};
  for (final e in entries) {
    final day = DateTime.fromMillisecondsSinceEpoch(e.createdMs).day;
    sums[day] = (sums[day] ?? 0) + e.score;
    counts[day] = (counts[day] ?? 0) + 1;
    byMood[e.moodId] = (byMood[e.moodId] ?? 0) + 1;
  }
  return MoodMonthStats(
    entries: entries,
    dailyAverage: {
      for (final day in sums.keys) day: sums[day]! / counts[day]!,
    },
    average: MoodLog.averageScore(entries),
    dominantMoodId: MoodLog.dominantMood(entries),
    countByMood: byMood,
  );
}

/// Consecutive-day streak ending today (or yesterday,
/// so an unrecorded today does not break it yet).
int moodDiaryStreak(List<MoodEntry> all, {DateTime? now}) {
  final days = <DateTime>{
    for (final e in all)
      if (e.createdMs > 0)
        () {
          final at = DateTime.fromMillisecondsSinceEpoch(e.createdMs);
          return DateTime(at.year, at.month, at.day);
        }(),
  };
  final ref = now ?? DateTime.now();
  var cursor = DateTime(ref.year, ref.month, ref.day);
  if (!days.contains(cursor)) {
    cursor = cursor.subtract(const Duration(days: 1));
    if (!days.contains(cursor)) return 0;
  }
  var streak = 0;
  while (days.contains(cursor)) {
    streak++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return streak;
}
