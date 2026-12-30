import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/stats/watch_goal.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B394 (#30): weekly watch-goal report push. Once per
/// ISO week (checked on launch, like the AI weekly
/// digest — no background scheduler is claimed) it
/// posts how the last 7 days went against the daily
/// goal: total minutes/episodes, days the goal was
/// reached and the current streak. Guest mode and a
/// locked privacy space skip the push entirely and do
/// not stamp the week, so the report still arrives
/// after unlocking. Hidden works never enter the
/// numbers (same filter as the goal page numbers the
/// user sees is history-wide; here hidden titles are
/// excluded so the notification cannot leak them).

class WatchGoalWeek {
  const WatchGoalWeek({
    required this.minutes,
    required this.episodes,
    required this.reachedDays,
    required this.activeDays,
    required this.streakDays,
    required this.dailyMinutes,
  });

  final int minutes;
  final int episodes;

  /// Days in the window meeting every enabled goal.
  final int reachedDays;
  final int activeDays;

  /// Consecutive reached days ending today/yesterday.
  final int streakDays;

  /// Minutes per day, oldest first, length 7.
  final List<int> dailyMinutes;
}

/// Pure aggregation over the 7 local days ending on
/// [now]'s day. A goal of 0 disables that dimension;
/// with both off, reachedDays stays 0.
WatchGoalWeek computeWatchGoalWeek(
  List<History> histories, {
  required int goalMinutes,
  required int goalEpisodes,
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  final today = DateTime(reference.year, reference.month, reference.day);
  final dailyMinutes = List<int>.filled(7, 0);
  final dailyEpisodes = List<int>.filled(7, 0);
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updated = DateTime.fromMillisecondsSinceEpoch(
        progress.effectiveUpdatedAtMs(history.lastWatchTime),
      );
      final day = DateTime(updated.year, updated.month, updated.day);
      final offset = today.difference(day).inDays;
      if (offset < 0 || offset > 6) continue;
      final index = 6 - offset;
      dailyEpisodes[index] += 1;
      dailyMinutes[index] += progress.progress.inMinutes;
    }
  }
  bool reached(int i) =>
      (goalMinutes > 0 || goalEpisodes > 0) &&
      (goalMinutes <= 0 || dailyMinutes[i] >= goalMinutes) &&
      (goalEpisodes <= 0 || dailyEpisodes[i] >= goalEpisodes);
  var streak = 0;
  for (var i = 6; i >= 0; i--) {
    if (reached(i)) {
      streak++;
    } else if (i == 6) {
      continue; // today not reached yet: streak may end yesterday
    } else {
      break;
    }
  }
  return WatchGoalWeek(
    minutes: dailyMinutes.fold(0, (a, b) => a + b),
    episodes: dailyEpisodes.fold(0, (a, b) => a + b),
    reachedDays: [
      for (var i = 0; i < 7; i++)
        if (reached(i)) i,
    ].length,
    activeDays: dailyEpisodes.where((e) => e > 0).length,
    streakDays: streak,
    dailyMinutes: dailyMinutes,
  );
}

/// ISO week key like 2026-W53. Pure.
String watchGoalWeekKey(DateTime now) {
  final day = DateTime(now.year, now.month, now.day);
  final thursday = day.add(Duration(days: 4 - day.weekday));
  final yearStart = DateTime(thursday.year, 1, 1);
  final week = ((thursday.difference(yearStart).inDays) ~/ 7) + 1;
  return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
}

bool watchGoalWeeklyDue({
  required bool enabled,
  required String lastWeekKey,
  required DateTime now,
}) => enabled && lastWeekKey != watchGoalWeekKey(now);

/// Notification body. Pure given the numbers.
String buildWatchGoalWeeklyBody(
  WatchGoalWeek week, {
  required int goalMinutes,
  required int goalEpisodes,
}) {
  final parts = <String>[
    S.f('近 7 天观看 {} 分钟 · {} 集 · 活跃 {} 天', [
      week.minutes,
      week.episodes,
      week.activeDays,
    ]),
  ];
  if (goalMinutes > 0 || goalEpisodes > 0) {
    parts.add(S.f('目标达成 {} 天，连续达成 {} 天', [week.reachedDays, week.streakDays]));
  } else {
    parts.add(S.t('尚未设置每日目标，可在观看目标页设置'));
  }
  return parts.join('；');
}

abstract final class WatchGoalWeeklyReport {
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.watchGoalWeeklyReportEnabled);

  static Future<void> setEnabled(bool value) =>
      GStorage.putSetting(SettingsKeys.watchGoalWeeklyReportEnabled, value);

  static bool _checking = false;

  /// Launch-time check; failures never block launch
  /// and leave the week unstamped for a later retry.
  static Future<void> checkAndNotify({DateTime? now}) async {
    if (_checking) return;
    _checking = true;
    try {
      final reference = now ?? DateTime.now();
      if (!watchGoalWeeklyDue(
        enabled: enabled,
        lastWeekKey: readSettingOrDefault(
          SettingsKeys.watchGoalWeeklyReportLastWeek,
        ),
        now: reference,
      )) {
        return;
      }
      if (PrivacyGate.guestMode) return;
      final hidden = PrivacySpace.hiddenChecker();
      final histories = inject<IHistoryRepository>()
          .getAllHistories()
          .where((h) => !hidden('anime:${h.bangumiItem.id}'))
          .toList();
      final week = computeWatchGoalWeek(
        histories,
        goalMinutes: WatchGoalStore.goalMinutes,
        goalEpisodes: WatchGoalStore.goalEpisodes,
        now: reference,
      );
      final weekKey = watchGoalWeekKey(reference);
      await UpdateNotificationService.showExternal(
        key: 'goal:weekly:$weekKey',
        title: S.t('观看目标周报'),
        body: buildWatchGoalWeeklyBody(
          week,
          goalMinutes: WatchGoalStore.goalMinutes,
          goalEpisodes: WatchGoalStore.goalEpisodes,
        ),
      );
      await GStorage.putSetting(
        SettingsKeys.watchGoalWeeklyReportLastWeek,
        weekKey,
      );
    } catch (_) {
      // Next launch retries.
    } finally {
      _checking = false;
    }
  }
}
