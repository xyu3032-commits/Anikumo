import 'dart:convert';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B365 (#68): focus-mode session stats. Each finished
/// session of at least a minute is booked into a per-day
/// ledger (minutes + session count); achievements and
/// the weekly digest read from it. Short accidental
/// toggles are not counted.

class FocusDayStat {
  const FocusDayStat({this.minutes = 0, this.sessions = 0});
  final int minutes;
  final int sessions;
}

String focusDayKey(DateTime day) =>
    '${day.year}-${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// Pure codec: {yyyy-MM-dd: {m: minutes, s: sessions}}.
Map<String, FocusDayStat> decodeFocusStats(String raw) {
  if (raw.trim().isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return {
        for (final e in decoded.entries)
          if (e.value is Map)
            e.key.toString(): FocusDayStat(
              minutes: (e.value['m'] is num)
                  ? (e.value['m'] as num).toInt()
                  : 0,
              sessions: (e.value['s'] is num)
                  ? (e.value['s'] as num).toInt()
                  : 0,
            ),
      };
    }
  } catch (_) {}
  return {};
}

String encodeFocusStats(Map<String, FocusDayStat> stats) {
  final keys = stats.keys.toList()..sort();
  return jsonEncode({
    for (final k in keys)
      k: {'m': stats[k]!.minutes, 's': stats[k]!.sessions},
  });
}

/// Pure: book one session; under a minute is ignored.
/// Keeps at most [keepDays] most recent day entries.
Map<String, FocusDayStat> bookFocusSession(
  Map<String, FocusDayStat> stats, {
  required DateTime endedAt,
  required Duration duration,
  int keepDays = 400,
}) {
  if (duration.inSeconds < 60) return stats;
  final key = focusDayKey(endedAt);
  final prev = stats[key] ?? const FocusDayStat();
  final next = {...stats};
  next[key] = FocusDayStat(
    minutes: prev.minutes + duration.inMinutes,
    sessions: prev.sessions + 1,
  );
  if (next.length > keepDays) {
    final keys = next.keys.toList()..sort();
    for (final k in keys.take(next.length - keepDays)) {
      next.remove(k);
    }
  }
  return next;
}

int focusTotalMinutes(Map<String, FocusDayStat> stats) =>
    stats.values.fold(0, (a, s) => a + s.minutes);

int focusTotalSessions(Map<String, FocusDayStat> stats) =>
    stats.values.fold(0, (a, s) => a + s.sessions);

/// Minutes in the Mon-Sun week containing [now].
int focusWeekMinutes(Map<String, FocusDayStat> stats, DateTime now) {
  final monday = DateTime(
    now.year,
    now.month,
    now.day,
  ).subtract(Duration(days: now.weekday - 1));
  var total = 0;
  for (var i = 0; i < 7; i++) {
    total += stats[focusDayKey(monday.add(Duration(days: i)))]?.minutes ?? 0;
  }
  return total;
}

abstract final class FocusStatsStore {
  static Map<String, FocusDayStat> load() =>
      decodeFocusStats(readSettingOrDefault(SettingsKeys.focusStatsJson));

  static Future<void> recordSession({
    required DateTime endedAt,
    required Duration duration,
  }) async {
    final next = bookFocusSession(
      load(),
      endedAt: endedAt,
      duration: duration,
    );
    await GStorage.putSetting(
      SettingsKeys.focusStatsJson,
      encodeFocusStats(next),
    );
  }
}
