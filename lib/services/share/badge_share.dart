import 'package:anikumo/services/stats/achievements.dart';
import 'package:anikumo/services/stats/weekly_report.dart';

/// Batch 326 (#14): 成就/周报分享图 data assembly — pure,
/// so the card widget only renders. Badge titles stay as
/// source strings; the widget localizes with S.t.
class BadgeShareData {
  const BadgeShareData({
    required this.unlockedCount,
    required this.totalCount,
    required this.badgeTitles,
    required this.nextBadgeTitle,
    required this.nextBadgeCurrent,
    required this.nextBadgeThreshold,
    required this.weekStart,
    required this.weekEpisodes,
    required this.weekMinutes,
    required this.weekActiveDays,
    required this.weekTopTitle,
    required this.weekMangaMinutes,
    required this.weekNovelMinutes,
  });

  final int unlockedCount;
  final int totalCount;

  /// Up to 6 unlocked badge titles, highest threshold first.
  final List<String> badgeTitles;

  /// Closest locked badge, '' when everything is unlocked.
  final String nextBadgeTitle;
  final int nextBadgeCurrent;
  final int nextBadgeThreshold;

  final DateTime weekStart;
  final int weekEpisodes;
  final int weekMinutes;
  final int weekActiveDays;
  final String weekTopTitle;
  final int weekMangaMinutes;
  final int weekNovelMinutes;

  bool get hasBadges => badgeTitles.isNotEmpty;
  bool get hasNext => nextBadgeTitle.isNotEmpty;
  bool get weekIsEmpty =>
      weekEpisodes == 0 && weekMangaMinutes == 0 && weekNovelMinutes == 0;

  double get unlockRatio =>
      totalCount <= 0 ? 0 : (unlockedCount / totalCount).clamp(0, 1).toDouble();
}

BadgeShareData assembleBadgeShare(
  List<Achievement> achievements,
  WeeklyReport weekly, {
  int maxBadges = 6,
}) {
  final unlocked = achievements.where((a) => a.unlocked).toList()
    ..sort((a, b) => b.threshold.compareTo(a.threshold));
  final locked = achievements.where((a) => !a.unlocked).toList()
    ..sort((a, b) => b.progressRatio.compareTo(a.progressRatio));
  final next = locked.isEmpty ? null : locked.first;
  return BadgeShareData(
    unlockedCount: unlocked.length,
    totalCount: achievements.length,
    badgeTitles: [for (final a in unlocked.take(maxBadges)) a.title],
    nextBadgeTitle: next?.title ?? '',
    nextBadgeCurrent: next?.current ?? 0,
    nextBadgeThreshold: next?.threshold ?? 0,
    weekStart: weekly.weekStart,
    weekEpisodes: weekly.episodes,
    weekMinutes: weekly.minutes,
    weekActiveDays: weekly.activeDays,
    weekTopTitle: weekly.topTitle,
    weekMangaMinutes: weekly.mangaSeconds ~/ 60,
    weekNovelMinutes: weekly.novelSeconds ~/ 60,
  );
}
