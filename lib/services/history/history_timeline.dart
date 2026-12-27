/// Batch 358 (#37): history timeline — pure day
/// grouping over the four zones' last-activity records.
///
/// Honest scope: every zone stores one last-activity
/// timestamp per work (not a per-episode event log), so
/// a day shows the works last touched that day, newest
/// first. Tapping a row jumps back into that work to
/// continue; the timeline never invents older events.
enum TimelineKind { anime, manga, novel, film }

class TimelineEntry {
  const TimelineEntry({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.timeMs,
    this.coverUrl = '',
    this.refId = '',
  });

  final TimelineKind kind;
  final String title;
  final String subtitle;
  final int timeMs;
  final String coverUrl;

  /// Zone-local identity the page uses to reopen the
  /// work (bangumi id / manga key / novel key / film
  /// media id), as a string.
  final String refId;
}

class TimelineDay {
  const TimelineDay({
    required this.dayStart,
    required this.daysAgo,
    required this.entries,
  });

  /// Local midnight of the day.
  final DateTime dayStart;

  /// 0 = today, 1 = yesterday, negative = future-dated
  /// record (clock skew) — grouped with today by the
  /// caller-visible label logic, kept separate here.
  final int daysAgo;
  final List<TimelineEntry> entries;

  Map<TimelineKind, int> get counts {
    final result = <TimelineKind, int>{};
    for (final e in entries) {
      result[e.kind] = (result[e.kind] ?? 0) + 1;
    }
    return result;
  }
}

DateTime timelineDayStart(DateTime at) => DateTime(at.year, at.month, at.day);

/// Groups [entries] by local calendar day, newest day
/// first, entries inside a day newest first. Entries
/// with a non-positive timestamp are dropped (no honest
/// day to file them under). [limitDays] caps how many
/// day sections come back.
List<TimelineDay> groupTimelineByDay(
  List<TimelineEntry> entries, {
  required DateTime now,
  int limitDays = 90,
}) {
  final today = timelineDayStart(now);
  final byDay = <DateTime, List<TimelineEntry>>{};
  for (final entry in entries) {
    if (entry.timeMs <= 0) continue;
    final day = timelineDayStart(
      DateTime.fromMillisecondsSinceEpoch(entry.timeMs),
    );
    byDay.putIfAbsent(day, () => []).add(entry);
  }
  final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final day in days.take(limitDays))
      TimelineDay(
        dayStart: day,
        daysAgo: today.difference(day).inDays,
        entries: byDay[day]!..sort((a, b) => b.timeMs.compareTo(a.timeMs)),
      ),
  ];
}

/// Which label lane a day header uses: 0 today,
/// 1 yesterday, 2 day-before, 3 plain date. Future
/// records read as today.
int timelineDayLabelLane(int daysAgo) {
  if (daysAgo <= 0) return 0;
  if (daysAgo == 1) return 1;
  if (daysAgo == 2) return 2;
  return 3;
}

/// 'HH:mm' local clock for a row.
String timelineClock(int timeMs) {
  final at = DateTime.fromMillisecondsSinceEpoch(timeMs);
  final h = at.hour.toString().padLeft(2, '0');
  final m = at.minute.toString().padLeft(2, '0');
  return '$h:$m';
}
