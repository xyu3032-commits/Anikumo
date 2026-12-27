import 'package:anikumo/services/calendar/watch_calendar.dart';

/// Batch 333 (#30): 放送倒计时 — next-air computation for
/// followed shows from their weekly broadcast slots (the
/// same Bangumi calendar data the watch calendar uses).
/// The calendar carries a weekday but no time of day, so
/// the countdown targets local midnight of the broadcast
/// day and the page labels it as the broadcast day, not a
/// precise air time.

class CountdownEntry {
  const CountdownEntry({
    required this.bangumiId,
    required this.title,
    required this.nextAir,
    required this.remaining,
  });

  final int bangumiId;
  final String title;
  final DateTime nextAir;
  final Duration remaining;

  bool get airsToday => remaining.inDays == 0;
}

/// Next broadcast day (local midnight) for [weekday]
/// (1 = Monday … 7 = Sunday) at or after [now]'s day.
/// Today counts when the weekday matches.
DateTime nextBroadcastDay(int weekday, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  var delta = (weekday - today.weekday) % 7;
  if (delta < 0) delta += 7;
  return today.add(Duration(days: delta));
}

/// Builds countdown entries sorted by soonest broadcast.
/// When [selectedIds] is non-empty only those shows are
/// kept; an empty selection means "all followed shows".
List<CountdownEntry> buildCountdowns({
  required List<BroadcastSlot> slots,
  required DateTime now,
  Set<int> selectedIds = const {},
}) {
  final entries = <CountdownEntry>[];
  final seen = <int>{};
  for (final slot in slots) {
    if (slot.weekday < 1 || slot.weekday > 7) continue;
    if (!seen.add(slot.bangumiId)) continue;
    if (selectedIds.isNotEmpty && !selectedIds.contains(slot.bangumiId)) {
      continue;
    }
    final next = nextBroadcastDay(slot.weekday, now);
    entries.add(
      CountdownEntry(
        bangumiId: slot.bangumiId,
        title: slot.title,
        nextAir: next,
        remaining: next.difference(now).isNegative
            ? Duration.zero
            : next.difference(now),
      ),
    );
  }
  entries.sort((a, b) => a.nextAir.compareTo(b.nextAir));
  return entries;
}

/// Parses the persisted selection ('1,2,3') tolerantly.
Set<int> parseCountdownSelection(String raw) {
  final result = <int>{};
  for (final part in raw.split(',')) {
    final id = int.tryParse(part.trim());
    if (id != null && id > 0) result.add(id);
  }
  return result;
}

String encodeCountdownSelection(Set<int> ids) =>
    (ids.toList()..sort()).join(',');

/// '今天放送' / '明天放送' / '还有 N 天' style label parts:
/// returns (days, isToday) so the page localizes.
(int, bool) countdownDayLabel(CountdownEntry entry, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final days = entry.nextAir.difference(today).inDays;
  return (days, days == 0);
}

/// B350 (#7): home-widget countdown lines — soonest
/// first, at most [maxLines]; (title, days) pairs so the
/// publisher localizes. Empty when nothing is followed.
List<(String, int)> countdownWidgetLines(
  List<CountdownEntry> entries,
  DateTime now, {
  int maxLines = 3,
}) {
  final sorted = [...entries]..sort((a, b) => a.nextAir.compareTo(b.nextAir));
  return [
    for (final entry in sorted.take(maxLines))
      (entry.title, countdownDayLabel(entry, now).$1),
  ];
}
