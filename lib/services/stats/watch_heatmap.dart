/// B372 (#24): full-year watch heatmap aggregation.
///
/// Honest scope, shown on the page: anime contributes
/// per-episode progress timestamps and recorded minutes;
/// manga / novel / film only store one last-activity
/// timestamp per work, so they contribute one activity
/// count on that day and no minutes. Nothing is invented
/// for days or zones without records.
enum HeatZone { anime, manga, novel, film }

class HeatEvent {
  const HeatEvent({
    required this.zone,
    required this.title,
    required this.subtitle,
    required this.timeMs,
    this.minutes = 0,
  });
  final HeatZone zone;
  final String title;
  final String subtitle;
  final int timeMs;
  final int minutes;
}

class HeatDay {
  HeatDay(this.day);
  final DateTime day;
  int count = 0;
  int minutes = 0;
  final Map<HeatZone, int> byZone = {};
  final List<HeatEvent> events = [];

  /// 0 = empty, 1..4 intensity buckets for cell colour.
  int get level {
    if (count <= 0) return 0;
    if (count == 1) return 1;
    if (count <= 3) return 2;
    if (count <= 6) return 3;
    return 4;
  }
}

class YearHeatmap {
  const YearHeatmap({
    required this.year,
    required this.days,
    required this.activeDays,
    required this.totalCount,
    required this.totalMinutes,
    required this.busiest,
  });
  final int year;

  /// Every day of the year, Jan 1 first (365/366 entries).
  final List<HeatDay> days;
  final int activeDays;
  final int totalCount;

  /// Anime recorded minutes only (see scope note).
  final int totalMinutes;
  final HeatDay? busiest;
}

bool isLeapYear(int year) =>
    (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;

YearHeatmap buildYearHeatmap(List<HeatEvent> events, int year) {
  final dayCount = isLeapYear(year) ? 366 : 365;
  final days = [
    for (var i = 0; i < dayCount; i++)
      HeatDay(DateTime(year, 1, 1).add(Duration(days: i))),
  ];
  for (final e in events) {
    if (e.timeMs <= 0) continue;
    final at = DateTime.fromMillisecondsSinceEpoch(e.timeMs);
    if (at.year != year) continue;
    final index = DateTime(at.year, at.month, at.day)
        .difference(DateTime(year, 1, 1))
        .inDays;
    if (index < 0 || index >= days.length) continue;
    final day = days[index];
    day.count++;
    day.minutes += e.minutes < 0 ? 0 : e.minutes;
    day.byZone[e.zone] = (day.byZone[e.zone] ?? 0) + 1;
    day.events.add(e);
  }
  var active = 0, total = 0, minutes = 0;
  HeatDay? busiest;
  for (final day in days) {
    day.events.sort((a, b) => b.timeMs.compareTo(a.timeMs));
    if (day.count > 0) active++;
    total += day.count;
    minutes += day.minutes;
    if (day.count > 0 && (busiest == null || day.count > busiest.count)) {
      busiest = day;
    }
  }
  return YearHeatmap(
    year: year,
    days: days,
    activeDays: active,
    totalCount: total,
    totalMinutes: minutes,
    busiest: busiest,
  );
}

/// Years that have any event, newest first; always
/// includes [currentYear] so the page opens on this year.
List<int> heatmapYears(List<HeatEvent> events, int currentYear) {
  final years = <int>{currentYear};
  for (final e in events) {
    if (e.timeMs > 0) {
      years.add(DateTime.fromMillisecondsSinceEpoch(e.timeMs).year);
    }
  }
  return years.toList()..sort((a, b) => b.compareTo(a));
}
