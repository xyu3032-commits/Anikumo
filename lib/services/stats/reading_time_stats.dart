/// Batch 286 (#1): pure monthly aggregation over the
/// per-day reading-second buckets the manga/novel stats
/// stores keep ('yyyy-MM-dd' → seconds, the
/// MangaReadingStats.dayKey format). Shared by both
/// reading zones so the stats page renders them the
/// same way it renders anime months.
library;

/// Seconds read in one calendar month.
int monthReadingSeconds(Map<String, int> secondsByDay, int year, int month) {
  final prefix =
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-';
  var total = 0;
  for (final entry in secondsByDay.entries) {
    if (entry.key.startsWith(prefix)) total += entry.value;
  }
  return total;
}

/// One calendar month of reading time.
class MonthlyReadingStat {
  const MonthlyReadingStat({
    required this.year,
    required this.month,
    required this.seconds,
  });

  final int year;
  final int month;
  final int seconds;
}

/// The last [months] calendar months ending at [now]'s
/// month, oldest first; always exactly [months] entries,
/// zero-filled.
List<MonthlyReadingStat> monthlyReadingSeconds(
  Map<String, int> secondsByDay, {
  required DateTime now,
  int months = 12,
}) {
  final endKey = now.year * 12 + (now.month - 1);
  return [
    for (var i = months - 1; i >= 0; i--)
      () {
        final key = endKey - i;
        final year = key ~/ 12;
        final month = key % 12 + 1;
        return MonthlyReadingStat(
          year: year,
          month: month,
          seconds: monthReadingSeconds(secondsByDay, year, month),
        );
      }(),
  ];
}

/// Total seconds across every recorded day.
int totalReadingSeconds(Map<String, int> secondsByDay) =>
    secondsByDay.values.fold(0, (sum, seconds) => sum + seconds);
