import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/stats/annual_report.dart';
import 'package:anikumo/services/stats/report_stats.dart';

/// B394 (#28): quarterly / monthly editions of the
/// data report. Same aggregation rules and honesty
/// labels as the annual report, scoped to a month
/// range of one year; manga chapters/pages stay
/// lifetime counters (no per-period split exists).
enum ReportPeriodKind { year, quarter, month }

/// Inclusive month range for a period selection.
/// [index] is quarter 1..4 or month 1..12 (ignored for
/// year). Pure.
({int startMonth, int endMonth}) periodMonthRange(
  ReportPeriodKind kind,
  int index,
) => switch (kind) {
  ReportPeriodKind.year => (startMonth: 1, endMonth: 12),
  ReportPeriodKind.quarter => (
    startMonth: (index.clamp(1, 4) - 1) * 3 + 1,
    endMonth: index.clamp(1, 4) * 3,
  ),
  ReportPeriodKind.month => (
    startMonth: index.clamp(1, 12),
    endMonth: index.clamp(1, 12),
  ),
};

/// Steps a (year, index) selection by [delta] periods,
/// rolling the year over. Pure.
({int year, int index}) stepReportPeriod(
  ReportPeriodKind kind,
  int year,
  int index,
  int delta,
) {
  final span = switch (kind) {
    ReportPeriodKind.year => 1,
    ReportPeriodKind.quarter => 4,
    ReportPeriodKind.month => 12,
  };
  if (kind == ReportPeriodKind.year) {
    return (year: year + delta, index: index);
  }
  var total = year * span + (index.clamp(1, span) - 1) + delta;
  final newYear = total ~/ span;
  return (year: newYear, index: total - newYear * span + 1);
}

/// Whether the selection is in the future relative to
/// [now] (no report exists yet). Pure.
bool reportPeriodIsFuture(
  ReportPeriodKind kind,
  int year,
  int index, {
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final range = periodMonthRange(kind, index);
  if (year != current.year) return year > current.year;
  return range.startMonth > current.month;
}

/// Anime aggregation scoped to months [startMonth]..
/// [endMonth] of [year], mirroring computeYearlyReport.
YearlyReport computeRangeReport(
  List<History> histories, {
  required int year,
  required int startMonth,
  required int endMonth,
}) {
  var episodes = 0;
  var minutes = 0;
  final days = <int>{};
  final tagCounts = <String, int>{};
  final monthCounts = List<int>.filled(13, 0);
  final monthlyMinutes = List<int>.filled(12, 0);
  final monthlyEpisodes = List<int>.filled(12, 0);
  final titleIds = <int>{};
  final titleEpisodes = <int, int>{};
  final titleMinutes = <int, int>{};
  final titleNames = <int, String>{};
  for (final history in histories) {
    var touched = false;
    var epsHere = 0;
    var minsHere = 0;
    for (final progress in history.progresses.values) {
      final updated = DateTime.fromMillisecondsSinceEpoch(
        progress.effectiveUpdatedAtMs(history.lastWatchTime),
      );
      if (updated.year != year ||
          updated.month < startMonth ||
          updated.month > endMonth) {
        continue;
      }
      touched = true;
      episodes += 1;
      epsHere += 1;
      minutes += progress.progress.inMinutes;
      minsHere += progress.progress.inMinutes;
      days.add(updated.month * 100 + updated.day);
      monthCounts[updated.month] += 1;
      monthlyEpisodes[updated.month - 1] += 1;
      monthlyMinutes[updated.month - 1] += progress.progress.inMinutes;
    }
    if (touched) {
      final item = history.bangumiItem;
      titleIds.add(item.id);
      titleEpisodes[item.id] = (titleEpisodes[item.id] ?? 0) + epsHere;
      titleMinutes[item.id] = (titleMinutes[item.id] ?? 0) + minsHere;
      titleNames[item.id] = item.nameCn.isNotEmpty ? item.nameCn : item.name;
      for (final tag in item.tags) {
        if (tag.name.isEmpty) continue;
        tagCounts[tag.name] = (tagCounts[tag.name] ?? 0) + 1;
      }
    }
  }
  if (episodes == 0) return YearlyReport.empty;
  final topTags =
      tagCounts.entries.map((e) => (name: e.key, count: e.value)).toList()
        ..sort((a, b) => b.count.compareTo(a.count));
  var busiestMonth = 0;
  var best = 0;
  for (var month = startMonth; month <= endMonth; month++) {
    if (monthCounts[month] > best) {
      best = monthCounts[month];
      busiestMonth = month;
    }
  }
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

int _rangeMinutes(
  Map<String, int> secondsByDay,
  int year,
  int startMonth,
  int endMonth,
) {
  var seconds = 0;
  for (final entry in secondsByDay.entries) {
    if (entry.value <= 0 || entry.key.length != 10) continue;
    final y = int.tryParse(entry.key.substring(0, 4));
    final m = int.tryParse(entry.key.substring(5, 7));
    if (y == year && m != null && m >= startMonth && m <= endMonth) {
      seconds += entry.value;
    }
  }
  return seconds ~/ 60;
}

/// Full cross-zone report for one period selection,
/// returned in the AnnualReport shape so the page,
/// share card and export consume it unchanged.
AnnualReport computePeriodReport(
  List<History> histories, {
  required ReportPeriodKind kind,
  required int year,
  required int index,
  Map<String, int> mangaSecondsByDay = const {},
  Map<String, int> novelSecondsByDay = const {},
  int mangaChaptersFinished = 0,
  int mangaPagesRead = 0,
}) {
  if (kind == ReportPeriodKind.year) {
    return computeAnnualReport(
      histories,
      year: year,
      mangaSecondsByDay: mangaSecondsByDay,
      novelSecondsByDay: novelSecondsByDay,
      mangaChaptersFinished: mangaChaptersFinished,
      mangaPagesRead: mangaPagesRead,
    );
  }
  final range = periodMonthRange(kind, index);
  final anime = computeRangeReport(
    histories,
    year: year,
    startMonth: range.startMonth,
    endMonth: range.endMonth,
  );
  final mangaMinutes = _rangeMinutes(
    mangaSecondsByDay,
    year,
    range.startMonth,
    range.endMonth,
  );
  final novelMinutes = _rangeMinutes(
    novelSecondsByDay,
    year,
    range.startMonth,
    range.endMonth,
  );
  final monthlyTotal = List<int>.filled(12, 0);
  for (var month = range.startMonth; month <= range.endMonth; month++) {
    monthlyTotal[month - 1] =
        anime.monthlyMinutes[month - 1] +
        _rangeMinutes(mangaSecondsByDay, year, month, month) +
        _rangeMinutes(novelSecondsByDay, year, month, month);
  }
  final allDays = <String>{};
  for (final map in [mangaSecondsByDay, novelSecondsByDay]) {
    for (final entry in map.entries) {
      if (entry.value <= 0 || entry.key.length != 10) continue;
      final y = int.tryParse(entry.key.substring(0, 4));
      final m = int.tryParse(entry.key.substring(5, 7));
      if (y == year &&
          m != null &&
          m >= range.startMonth &&
          m <= range.endMonth) {
        allDays.add(entry.key);
      }
    }
  }
  final readingDays = allDays.length;
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updated = DateTime.fromMillisecondsSinceEpoch(
        progress.effectiveUpdatedAtMs(history.lastWatchTime),
      );
      if (updated.year != year ||
          updated.month < range.startMonth ||
          updated.month > range.endMonth) {
        continue;
      }
      String two(int v) => v.toString().padLeft(2, '0');
      allDays.add('$year-${two(updated.month)}-${two(updated.day)}');
    }
  }
  var busiestMonth = 0;
  var best = 0;
  for (var month = range.startMonth; month <= range.endMonth; month++) {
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
    readingActiveDays: readingDays,
    activeDays: allDays.length,
    monthlyTotalMinutes: monthlyTotal,
    busiestMonth: busiestMonth,
    mangaChaptersFinished: mangaChaptersFinished,
    mangaPagesRead: mangaPagesRead,
  );
}
