import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/stats/report_stats.dart';

/// B337 (#38): cross-zone annual report — anime viewing
/// (YearlyReport) plus manga/novel reading time for the same
/// calendar year, assembled for the 数据年报 page and its
/// share card.
///
/// Honesty rules: manga chapters/pages are lifetime counters
/// (the store keeps no per-year split), so they are labelled
/// cumulative in the UI; novel has no chapter counter at all,
/// so only its reading time and active days are reported —
/// nothing is estimated or invented.
class AnnualReport {
  const AnnualReport({
    required this.year,
    required this.anime,
    required this.mangaMinutes,
    required this.novelMinutes,
    required this.readingActiveDays,
    required this.activeDays,
    required this.monthlyTotalMinutes,
    required this.busiestMonth,
    required this.mangaChaptersFinished,
    required this.mangaPagesRead,
  });

  final int year;
  final YearlyReport anime;
  final int mangaMinutes;
  final int novelMinutes;

  /// Distinct days with manga or novel reading that year.
  final int readingActiveDays;

  /// Distinct days with any activity (watching or reading).
  final int activeDays;

  /// Watching + reading minutes per month, index 0 = January.
  final List<int> monthlyTotalMinutes;

  /// Month (1–12) with the most total minutes, or 0.
  final int busiestMonth;

  /// Lifetime counters, not year-scoped (see class doc).
  final int mangaChaptersFinished;
  final int mangaPagesRead;

  int get readingMinutes => mangaMinutes + novelMinutes;
  int get totalMinutes => anime.minutes + readingMinutes;
  bool get isEmpty => totalMinutes == 0 && anime.episodes == 0;

  /// Share of each top tag among the top tags, 0–1, same order
  /// as [YearlyReport.topTags]; empty when there are no tags.
  List<double> get topTagShares {
    final total = anime.topTags.fold<int>(0, (sum, tag) => sum + tag.count);
    if (total == 0) return const [];
    return [for (final tag in anime.topTags) tag.count / total];
  }
}

/// Minutes in [secondsByDay] ('yyyy-MM-dd' → seconds) for one
/// month of [year]; malformed keys are ignored.
int _monthMinutes(Map<String, int> secondsByDay, int year, int month) {
  final prefix =
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-';
  var seconds = 0;
  for (final entry in secondsByDay.entries) {
    if (entry.key.startsWith(prefix) && entry.value > 0) {
      seconds += entry.value;
    }
  }
  return seconds ~/ 60;
}

/// Distinct 'yyyy-MM-dd' day keys in [year] with positive
/// seconds, across both reading maps.
Set<String> _readingDays(
  int year,
  Map<String, int> mangaSecondsByDay,
  Map<String, int> novelSecondsByDay,
) {
  final prefix = '${year.toString().padLeft(4, '0')}-';
  final days = <String>{};
  for (final map in [mangaSecondsByDay, novelSecondsByDay]) {
    for (final entry in map.entries) {
      if (entry.key.startsWith(prefix) &&
          entry.key.length == 10 &&
          entry.value > 0) {
        days.add(entry.key);
      }
    }
  }
  return days;
}

/// Pure assembly over the same inputs the report/stats pages
/// already load. Unit-tested in batch337.
AnnualReport computeAnnualReport(
  List<History> histories, {
  required int year,
  Map<String, int> mangaSecondsByDay = const {},
  Map<String, int> novelSecondsByDay = const {},
  int mangaChaptersFinished = 0,
  int mangaPagesRead = 0,
}) {
  final anime = computeYearlyReport(histories, year: year);

  var mangaMinutes = 0;
  var novelMinutes = 0;
  final monthlyTotal = List<int>.of(anime.monthlyMinutes);
  for (var month = 1; month <= 12; month++) {
    final manga = _monthMinutes(mangaSecondsByDay, year, month);
    final novel = _monthMinutes(novelSecondsByDay, year, month);
    mangaMinutes += manga;
    novelMinutes += novel;
    monthlyTotal[month - 1] += manga + novel;
  }

  // Union of active days: reading day keys plus anime days
  // re-derived in the same 'yyyy-MM-dd' shape.
  final readingDays = _readingDays(year, mangaSecondsByDay, novelSecondsByDay);
  final allDays = {...readingDays};
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updated = DateTime.fromMillisecondsSinceEpoch(
        progress.effectiveUpdatedAtMs(history.lastWatchTime),
      );
      if (updated.year != year) continue;
      String two(int v) => v.toString().padLeft(2, '0');
      allDays.add('$year-${two(updated.month)}-${two(updated.day)}');
    }
  }

  var busiestMonth = 0;
  var best = 0;
  for (var month = 1; month <= 12; month++) {
    if (monthlyTotal[month - 1] > best) {
      best = monthlyTotal[month - 1];
      busiestMonth = month;
    }
  }

  return AnnualReport(
    year: year,
    anime: anime,
    mangaMinutes: mangaMinutes,
    novelMinutes: novelMinutes,
    readingActiveDays: readingDays.length,
    activeDays: allDays.length,
    monthlyTotalMinutes: monthlyTotal,
    busiestMonth: busiestMonth,
    mangaChaptersFinished: mangaChaptersFinished,
    mangaPagesRead: mangaPagesRead,
  );
}

/// Years offered by the annual report: any year with watching
/// or reading data, ascending; falls back to the current year
/// so the page always has something to show.
List<int> annualReportYears(
  List<History> histories, {
  Map<String, int> mangaSecondsByDay = const {},
  Map<String, int> novelSecondsByDay = const {},
  DateTime? now,
}) {
  final years = {...reportYearsWithData(histories)};
  for (final map in [mangaSecondsByDay, novelSecondsByDay]) {
    for (final entry in map.entries) {
      if (entry.value <= 0 || entry.key.length < 4) continue;
      final year = int.tryParse(entry.key.substring(0, 4));
      if (year != null && year > 1970) years.add(year);
    }
  }
  if (years.isEmpty) years.add((now ?? DateTime.now()).year);
  return years.toList()..sort();
}
