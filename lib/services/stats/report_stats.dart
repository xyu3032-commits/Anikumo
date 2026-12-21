import 'package:anikumo/modules/history/history_module.dart';

/// Clamps a report month to the current calendar month. Reports may look
/// backwards through history, but a future month has no valid report yet.
({int year, int month}) clampReportMonth(int year, int month, {DateTime? now}) {
  final current = now ?? DateTime.now();
  if (year > current.year || (year == current.year && month > current.month)) {
    return (year: current.year, month: current.month);
  }
  return (year: year, month: month);
}

/// Whether the month is already the latest month a report can show.
bool isCurrentReportMonth(int year, int month, {DateTime? now}) {
  final current = now ?? DateTime.now();
  return year == current.year && month == current.month;
}

/// One month of viewing, aggregated for the 观看报告 page.
class MonthlyReport {
  const MonthlyReport({
    required this.episodes,
    required this.minutes,
    required this.activeDays,
    required this.topTags,
    required this.busiestWeekday,
  });

  /// Episode-progress entries touched during the month.
  final int episodes;

  /// Sum of recorded progress for those entries, in minutes (same
  /// approximation the watch-stats page uses for total watch time).
  final int minutes;

  /// Distinct calendar days with any viewing activity.
  final int activeDays;

  /// Most frequent bangumi tags that month, most frequent first.
  final List<({String name, int count})> topTags;

  /// Weekday (1 = Monday … 7 = Sunday) with the most activity, or 0.
  final int busiestWeekday;

  static const MonthlyReport empty = MonthlyReport(
    episodes: 0,
    minutes: 0,
    activeDays: 0,
    topTags: [],
    busiestWeekday: 0,
  );
}

/// Pure aggregation over [histories] for one calendar month.
MonthlyReport computeMonthlyReport(
  List<History> histories, {
  required int year,
  required int month,
}) {
  var episodes = 0;
  var minutes = 0;
  final days = <int>{};
  final tagCounts = <String, int>{};
  final weekdayCounts = List<int>.filled(8, 0);
  for (final history in histories) {
    var touchedThisMonth = false;
    for (final progress in history.progresses.values) {
      final updatedMs = progress.effectiveUpdatedAtMs(history.lastWatchTime);
      final updated = DateTime.fromMillisecondsSinceEpoch(updatedMs);
      if (updated.year != year || updated.month != month) continue;
      touchedThisMonth = true;
      episodes += 1;
      minutes += progress.progress.inMinutes;
      days.add(updated.day);
      weekdayCounts[updated.weekday] += 1;
    }
    if (touchedThisMonth) {
      for (final tag in history.bangumiItem.tags) {
        if (tag.name.isEmpty) continue;
        tagCounts[tag.name] = (tagCounts[tag.name] ?? 0) + 1;
      }
    }
  }
  if (episodes == 0) return MonthlyReport.empty;
  final topTags =
      tagCounts.entries
          .map((entry) => (name: entry.key, count: entry.value))
          .toList()
        ..sort((a, b) => b.count.compareTo(a.count));
  var busiestWeekday = 0;
  var best = 0;
  for (var weekday = 1; weekday <= 7; weekday++) {
    if (weekdayCounts[weekday] > best) {
      best = weekdayCounts[weekday];
      busiestWeekday = weekday;
    }
  }
  return MonthlyReport(
    episodes: episodes,
    minutes: minutes,
    activeDays: days.length,
    topTags: topTags.take(3).toList(),
    busiestWeekday: busiestWeekday,
  );
}

/// One year of viewing, aggregated for the 观看年报
/// (Batch 273, #9) — the yearly counterpart of
/// [MonthlyReport], plus the distinct-title count and
/// the busiest month that only make sense at year
/// scale.
class YearlyReport {
  const YearlyReport({
    required this.episodes,
    required this.minutes,
    required this.activeDays,
    required this.titles,
    required this.topTags,
    required this.busiestMonth,
    required this.topTitleName,
    required this.topTitleEpisodes,
    required this.monthlyMinutes,
    required this.monthlyEpisodes,
  });

  final int episodes;
  final int minutes;
  final int activeDays;

  /// Distinct series with any activity that year.
  final int titles;
  final List<({String name, int count})> topTags;

  /// Month (1–12) with the most activity, or 0.
  final int busiestMonth;

  /// Batch 286 (#2): the most-watched title that year
  /// (display name, '' when there is no data) and how many
  /// of its episodes were touched.
  final String topTitleName;
  final int topTitleEpisodes;

  /// Batch 286 (#2): per-month curve data, index 0 =
  /// January … 11 = December, zero-filled.
  final List<int> monthlyMinutes;
  final List<int> monthlyEpisodes;

  static const YearlyReport empty = YearlyReport(
    episodes: 0,
    minutes: 0,
    activeDays: 0,
    titles: 0,
    topTags: [],
    busiestMonth: 0,
    topTitleName: '',
    topTitleEpisodes: 0,
    monthlyMinutes: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    monthlyEpisodes: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  );
}

/// Pure aggregation over [histories] for one calendar
/// year, mirroring [computeMonthlyReport]'s rules.
YearlyReport computeYearlyReport(List<History> histories, {required int year}) {
  var episodes = 0;
  var minutes = 0;
  final days = <int>{};
  final tagCounts = <String, int>{};
  final monthCounts = List<int>.filled(13, 0);
  final monthlyMinutes = List<int>.filled(12, 0);
  final monthlyEpisodes = List<int>.filled(12, 0);
  final titleIds = <int>{};
  // Batch 286 (#2): per-title activity for the top title.
  final titleEpisodes = <int, int>{};
  final titleMinutes = <int, int>{};
  final titleNames = <int, String>{};
  for (final history in histories) {
    var touchedThisYear = false;
    var episodesThisYear = 0;
    var minutesThisYear = 0;
    for (final progress in history.progresses.values) {
      final updatedMs = progress.effectiveUpdatedAtMs(history.lastWatchTime);
      final updated = DateTime.fromMillisecondsSinceEpoch(updatedMs);
      if (updated.year != year) continue;
      touchedThisYear = true;
      episodes += 1;
      episodesThisYear += 1;
      minutes += progress.progress.inMinutes;
      minutesThisYear += progress.progress.inMinutes;
      days.add(updated.month * 100 + updated.day);
      monthCounts[updated.month] += 1;
      monthlyEpisodes[updated.month - 1] += 1;
      monthlyMinutes[updated.month - 1] += progress.progress.inMinutes;
    }
    if (touchedThisYear) {
      final item = history.bangumiItem;
      titleIds.add(item.id);
      // One title can have several history rows (one per
      // source); its yearly activity is the sum.
      titleEpisodes[item.id] = (titleEpisodes[item.id] ?? 0) + episodesThisYear;
      titleMinutes[item.id] = (titleMinutes[item.id] ?? 0) + minutesThisYear;
      titleNames[item.id] = item.nameCn.isNotEmpty ? item.nameCn : item.name;
      for (final tag in history.bangumiItem.tags) {
        if (tag.name.isEmpty) continue;
        tagCounts[tag.name] = (tagCounts[tag.name] ?? 0) + 1;
      }
    }
  }
  if (episodes == 0) return YearlyReport.empty;
  final topTags =
      tagCounts.entries
          .map((entry) => (name: entry.key, count: entry.value))
          .toList()
        ..sort((a, b) => b.count.compareTo(a.count));
  var busiestMonth = 0;
  var best = 0;
  for (var month = 1; month <= 12; month++) {
    if (monthCounts[month] > best) {
      best = monthCounts[month];
      busiestMonth = month;
    }
  }
  // Most episodes wins; minutes break ties so a long
  // movie does not beat a series on a single entry.
  var topTitleName = '';
  var topTitleEpisodes = 0;
  var topTitleMinutes = -1;
  for (final id in titleEpisodes.keys) {
    final eps = titleEpisodes[id]!;
    final mins = titleMinutes[id] ?? 0;
    if (eps > topTitleEpisodes ||
        (eps == topTitleEpisodes && mins > topTitleMinutes)) {
      topTitleEpisodes = eps;
      topTitleMinutes = mins;
      topTitleName = titleNames[id] ?? '';
    }
  }
  return YearlyReport(
    episodes: episodes,
    minutes: minutes,
    activeDays: days.length,
    titles: titleIds.length,
    topTags: topTags.take(3).toList(),
    busiestMonth: busiestMonth,
    topTitleName: topTitleName,
    topTitleEpisodes: topTitleEpisodes,
    monthlyMinutes: monthlyMinutes,
    monthlyEpisodes: monthlyEpisodes,
  );
}

/// Batch 286 (#2): the years that actually have viewing
/// activity, ascending — the year report only offers
/// these years.
List<int> reportYearsWithData(List<History> histories) {
  final years = <int>{};
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updatedMs = progress.effectiveUpdatedAtMs(history.lastWatchTime);
      years.add(DateTime.fromMillisecondsSinceEpoch(updatedMs).year);
    }
  }
  return years.toList()..sort();
}

/// Episodes touched per calendar day for the last [days] days,
/// keyed by date-only [DateTime], for the heatmap on the report page.
/// Days without activity are present with a 0 count.
Map<DateTime, int> dailyEpisodeCounts(
  List<History> histories, {
  required DateTime today,
  int days = 84,
}) {
  final start = DateTime(
    today.year,
    today.month,
    today.day,
  ).subtract(Duration(days: days - 1));
  final result = <DateTime, int>{
    for (var i = 0; i < days; i++) start.add(Duration(days: i)): 0,
  };
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updatedMs = progress.effectiveUpdatedAtMs(history.lastWatchTime);
      final updated = DateTime.fromMillisecondsSinceEpoch(updatedMs);
      final day = DateTime(updated.year, updated.month, updated.day);
      if (result.containsKey(day)) {
        result[day] = result[day]! + 1;
      }
    }
  }
  return result;
}
