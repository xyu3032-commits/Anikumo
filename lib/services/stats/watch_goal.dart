import 'dart:convert';

import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B385 (#32): daily watch goal + pomodoro linkage.
///
/// The goal is measured from local playback history only:
/// episodes touched today and the sum of their recorded
/// progress minutes (the same approximation as
/// [computeWatchStats] in watch_stats.dart — progress
/// position, not wall-clock viewing time). The pomodoro
/// timer itself lives in the page; this file holds the
/// settings keys, the pure aggregation / goal evaluation
/// and the pure phase-advance rule so they stay testable.
///
/// Keys are declared locally (literal names) until the
/// parent registers them in SettingsKeys; the stored
/// names are the contract and must not change.
abstract final class WatchGoalKeys {
  /// Daily goal in minutes; 0 = goal off.
  static const goalMinutes = SettingKey<int>(
    'watchGoalMinutes',
    60,
    group: SettingGroup.misc,
  );

  /// Daily goal in episodes; 0 = goal off.
  static const goalEpisodes = SettingKey<int>(
    'watchGoalEpisodes',
    0,
    group: SettingGroup.misc,
  );

  static const focusMinutes = SettingKey<int>(
    'pomodoroFocusMinutes',
    25,
    group: SettingGroup.misc,
  );

  static const breakMinutes = SettingKey<int>(
    'pomodoroBreakMinutes',
    5,
    group: SettingGroup.misc,
  );

  /// JSON {"day":"2026-12-29","cycles":2} — completed
  /// focus cycles for that local day only.
  static const cyclesJson = SettingKey<String>(
    'pomodoroCyclesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Local day (yyyy-MM-dd) the goal-reached toast was
  /// last shown, so it fires at most once per day.
  static const reachedDay = SettingKey<String>(
    'watchGoalReachedDay',
    '',
    group: SettingGroup.misc,
  );
}

/// Local calendar day key, e.g. 2026-12-29. Pure.
String watchGoalDayKey(DateTime time) {
  final m = time.month.toString().padLeft(2, '0');
  final d = time.day.toString().padLeft(2, '0');
  return '${time.year}-$m-$d';
}

/// What was watched today, from history progress entries
/// whose last update falls on [now]'s local day.
class TodayWatch {
  const TodayWatch({required this.minutes, required this.episodes});

  final int minutes;
  final int episodes;

  static const empty = TodayWatch(minutes: 0, episodes: 0);
}

/// Pure aggregation; [now] injectable for tests.
TodayWatch computeTodayWatch(List<History> histories, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  final today = DateTime(reference.year, reference.month, reference.day);
  var minutes = 0;
  var episodes = 0;
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updated = DateTime.fromMillisecondsSinceEpoch(
        progress.effectiveUpdatedAtMs(history.lastWatchTime),
      );
      final day = DateTime(updated.year, updated.month, updated.day);
      if (day != today) continue;
      episodes += 1;
      minutes += progress.progress.inMinutes;
    }
  }
  return TodayWatch(minutes: minutes, episodes: episodes);
}

/// Goal evaluation: a goal of 0 is off; reached means
/// every enabled goal is met (and at least one is on).
class WatchGoalProgress {
  const WatchGoalProgress({
    required this.today,
    required this.goalMinutes,
    required this.goalEpisodes,
  });

  final TodayWatch today;
  final int goalMinutes;
  final int goalEpisodes;

  bool get minutesEnabled => goalMinutes > 0;
  bool get episodesEnabled => goalEpisodes > 0;
  bool get anyEnabled => minutesEnabled || episodesEnabled;

  bool get minutesReached => minutesEnabled && today.minutes >= goalMinutes;
  bool get episodesReached => episodesEnabled && today.episodes >= goalEpisodes;

  bool get reached =>
      anyEnabled &&
      (!minutesEnabled || minutesReached) &&
      (!episodesEnabled || episodesReached);

  /// 0..1 fraction for the minutes bar (0 when off).
  double get minutesFraction =>
      minutesEnabled ? (today.minutes / goalMinutes).clamp(0.0, 1.0) : 0;

  double get episodesFraction =>
      episodesEnabled ? (today.episodes / goalEpisodes).clamp(0.0, 1.0) : 0;
}

enum PomodoroPhase { focus, rest }

/// Pure phase rule: focus ends -> rest; rest ends ->
/// focus and one completed cycle is counted at the end
/// of the focus phase (see [pomodoroCompletesCycle]).
PomodoroPhase nextPomodoroPhase(PomodoroPhase phase) =>
    phase == PomodoroPhase.focus ? PomodoroPhase.rest : PomodoroPhase.focus;

bool pomodoroCompletesCycle(PomodoroPhase endingPhase) =>
    endingPhase == PomodoroPhase.focus;

/// Seconds in a phase, clamped to sane bounds. Pure.
int pomodoroPhaseSeconds(
  PomodoroPhase phase, {
  required int focusMinutes,
  required int breakMinutes,
}) {
  final minutes = phase == PomodoroPhase.focus
      ? focusMinutes.clamp(1, 180)
      : breakMinutes.clamp(1, 60);
  return minutes * 60;
}

/// mm:ss countdown label. Pure.
String pomodoroClockLabel(int remainingSeconds) {
  final total = remainingSeconds < 0 ? 0 : remainingSeconds;
  final m = (total ~/ 60).toString().padLeft(2, '0');
  final s = (total % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Settings accessors (GStorage; reads never throw).
abstract final class WatchGoalStore {
  static int get goalMinutes =>
      readSettingOrDefault(WatchGoalKeys.goalMinutes).clamp(0, 1440);
  static int get goalEpisodes =>
      readSettingOrDefault(WatchGoalKeys.goalEpisodes).clamp(0, 100);
  static int get focusMinutes =>
      readSettingOrDefault(WatchGoalKeys.focusMinutes).clamp(1, 180);
  static int get breakMinutes =>
      readSettingOrDefault(WatchGoalKeys.breakMinutes).clamp(1, 60);

  static Future<void> saveGoal({int? minutes, int? episodes}) async {
    if (minutes != null) {
      await GStorage.putSetting(
        WatchGoalKeys.goalMinutes,
        minutes.clamp(0, 1440),
      );
    }
    if (episodes != null) {
      await GStorage.putSetting(
        WatchGoalKeys.goalEpisodes,
        episodes.clamp(0, 100),
      );
    }
  }

  static Future<void> savePomodoro({int? focus, int? rest}) async {
    if (focus != null) {
      await GStorage.putSetting(
        WatchGoalKeys.focusMinutes,
        focus.clamp(1, 180),
      );
    }
    if (rest != null) {
      await GStorage.putSetting(WatchGoalKeys.breakMinutes, rest.clamp(1, 60));
    }
  }

  /// Completed focus cycles today (0 on a new day).
  static int cyclesToday({DateTime? now}) {
    final raw = readSettingOrDefault(WatchGoalKeys.cyclesJson);
    if (raw.trim().isEmpty) return 0;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return 0;
      if (decoded['day'] != watchGoalDayKey(now ?? DateTime.now())) {
        return 0;
      }
      final cycles = decoded['cycles'];
      return cycles is num ? cycles.toInt().clamp(0, 1000) : 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<int> addCycle({DateTime? now}) async {
    final next = cyclesToday(now: now) + 1;
    await GStorage.putSetting(
      WatchGoalKeys.cyclesJson,
      jsonEncode({
        'day': watchGoalDayKey(now ?? DateTime.now()),
        'cycles': next,
      }),
    );
    return next;
  }

  /// True when the reached toast still owes the user one
  /// today; marking it shown is a separate write so a
  /// failed toast does not silently swallow the notice.
  static bool reachedToastDue({DateTime? now}) =>
      readSettingOrDefault(WatchGoalKeys.reachedDay) !=
      watchGoalDayKey(now ?? DateTime.now());

  static Future<void> markReachedToastShown({DateTime? now}) =>
      GStorage.putSetting(
        WatchGoalKeys.reachedDay,
        watchGoalDayKey(now ?? DateTime.now()),
      );
}
