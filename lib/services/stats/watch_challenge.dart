import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/stats/report_stats.dart'
    show dailyEpisodeCounts;
import 'package:anikumo/services/stats/weekly_report.dart'
    show computeWeeklyReport, weekStartOf;
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 311 (#11): 观看挑战/目标 — weekly episode +
/// minutes goals over the existing history, a streak of
/// consecutive active days, and a one-per-week completion
/// notification into the inbox. The episode goal reuses
/// the report page's existing key; minutes goal 0 = unset.

class WatchChallenge {
  const WatchChallenge({
    required this.weekStart,
    required this.episodes,
    required this.minutes,
    required this.episodeGoal,
    required this.minutesGoal,
    required this.streakDays,
    required this.activeToday,
  });

  final DateTime weekStart;
  final int episodes;
  final int minutes;
  final int episodeGoal;

  /// 0 = no minutes goal set.
  final int minutesGoal;
  final int streakDays;
  final bool activeToday;

  double get episodeProgress =>
      episodeGoal <= 0 ? 0 : (episodes / episodeGoal).clamp(0, 1).toDouble();

  double get minutesProgress =>
      minutesGoal <= 0 ? 0 : (minutes / minutesGoal).clamp(0, 1).toDouble();

  bool get episodeGoalMet => episodeGoal > 0 && episodes >= episodeGoal;
  bool get minutesGoalMet => minutesGoal > 0 && minutes >= minutesGoal;

  /// Every set goal met (at least the episode goal counts).
  bool get achieved => episodeGoalMet && (minutesGoal <= 0 || minutesGoalMet);

  /// Overall ring progress: the slower of the set goals.
  double get overallProgress => minutesGoal <= 0
      ? episodeProgress
      : (episodeProgress < minutesProgress ? episodeProgress : minutesProgress);
}

/// Consecutive active days ending today (or yesterday when
/// today has no viewing yet, so the streak does not read
/// as broken in the morning). Pure.
int streakFromDailyCounts(Map<DateTime, int> daily, DateTime today) {
  var day = DateTime(today.year, today.month, today.day);
  if ((daily[day] ?? 0) <= 0) {
    day = day.subtract(const Duration(days: 1));
    if ((daily[day] ?? 0) <= 0) return 0;
  }
  var streak = 0;
  while ((daily[day] ?? 0) > 0) {
    streak++;
    day = day.subtract(const Duration(days: 1));
  }
  return streak;
}

WatchChallenge computeWatchChallenge(
  List<History> histories, {
  required DateTime now,
  required int episodeGoal,
  required int minutesGoal,
}) {
  final weekly = computeWeeklyReport(histories, now: now);
  final daily = dailyEpisodeCounts(histories, today: now, days: 370);
  final today = DateTime(now.year, now.month, now.day);
  return WatchChallenge(
    weekStart: weekStartOf(now),
    episodes: weekly.episodes,
    minutes: weekly.minutes,
    episodeGoal: episodeGoal,
    minutesGoal: minutesGoal,
    streakDays: streakFromDailyCounts(daily, now),
    activeToday: (daily[today] ?? 0) > 0,
  );
}

/// Stable per-week stamp for the once-a-week notification.
String challengeWeekStamp(DateTime weekStart) =>
    '${weekStart.year}-${weekStart.month}-${weekStart.day}';

/// Posts the completion notification once per week when
/// the challenge is achieved. Returns true when posted.
Future<bool> maybeNotifyChallengeAchieved(WatchChallenge challenge) async {
  if (!challenge.achieved) return false;
  final stamp = challengeWeekStamp(challenge.weekStart);
  if (readSettingOrDefault(SettingsKeys.watchChallengeNotifiedWeek) == stamp) {
    return false;
  }
  await GStorage.putSetting(SettingsKeys.watchChallengeNotifiedWeek, stamp);
  await UpdateNotificationService.showExternal(
    key: 'challenge:$stamp',
    title: S.t('本周观看目标已达成'),
    body: S.f('本周已看 {} 集 / {} 分钟，连续打卡 {} 天', [
      challenge.episodes,
      challenge.minutes,
      challenge.streakDays,
    ]),
  );
  return true;
}
