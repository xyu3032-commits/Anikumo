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

/// B360 (#46): share-card templates. Colors are ARGB ints
/// so this stays pure; the card widget maps them.
enum BadgeShareTemplate { classic, midnight, sakura, mono }

extension BadgeShareTemplateX on BadgeShareTemplate {
  String get storageValue => name;

  /// Chinese label key for S.t.
  String get labelKey => switch (this) {
    BadgeShareTemplate.classic => '经典紫金',
    BadgeShareTemplate.midnight => '午夜蓝',
    BadgeShareTemplate.sakura => '樱花粉',
    BadgeShareTemplate.mono => '黑白简约',
  };

  /// (gradientStart, gradientEnd, accent) ARGB.
  (int, int, int) get colors => switch (this) {
    BadgeShareTemplate.classic => (0xFF141A2E, 0xFF3E2A84, 0xFFD8B45A),
    BadgeShareTemplate.midnight => (0xFF050B1A, 0xFF123B6D, 0xFF6EC3FF),
    BadgeShareTemplate.sakura => (0xFF2A1020, 0xFF8E3A5B, 0xFFFFB7C9),
    BadgeShareTemplate.mono => (0xFF111111, 0xFF333333, 0xFFFFFFFF),
  };
}

BadgeShareTemplate badgeShareTemplateFromStorage(String? raw) {
  for (final t in BadgeShareTemplate.values) {
    if (t.name == raw) return t;
  }
  return BadgeShareTemplate.classic;
}
