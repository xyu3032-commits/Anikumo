import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/stats/watch_stats.dart';

/// One milestone on the 观看成就 page.
class Achievement {
  const Achievement({
    required this.id,
    required this.title,
    required this.description,
    required this.current,
    required this.threshold,
  });

  final String id;
  final String title;
  final String description;

  /// Current progress value (episodes / hours / titles / days).
  final int current;

  /// Value at which the achievement unlocks.
  final int threshold;

  bool get unlocked => current >= threshold;

  double get progressRatio =>
      threshold <= 0 ? 1 : (current / threshold).clamp(0, 1).toDouble();
}

class _Milestone {
  const _Milestone(this.threshold, this.title, this.description);

  final int threshold;
  final String title;
  final String description;
}

/// Evaluates every milestone against the user's history. Unlocked
/// achievements come first (highest tier first within each series is
/// NOT guaranteed — series order is preserved), then locked ones by
/// closeness to unlocking.
List<Achievement> evaluateAchievements(List<History> histories) {
  final stats = computeWatchStats(histories);
  final activeDays = _activeDays(histories);
  final hours = stats.totalMinutes ~/ 60;

  Achievement build(String series, _Milestone m, int current) {
    return Achievement(
      id: '$series-${m.threshold}',
      title: m.title,
      description: m.description,
      current: current,
      threshold: m.threshold,
    );
  }

  final all = <Achievement>[
    for (final m in const [
      _Milestone(10, '初露锋芒', '累计看过 10 集'),
      _Milestone(50, '渐入佳境', '累计看过 50 集'),
      _Milestone(100, '百集斩', '累计看过 100 集'),
      _Milestone(300, '追番达人', '累计看过 300 集'),
      _Milestone(500, '五百集传说', '累计看过 500 集'),
      _Milestone(1000, '千集王', '累计看过 1000 集'),
    ])
      build('episodes', m, stats.totalEpisodes),
    for (final m in const [
      _Milestone(10, '十小时俱乐部', '累计观看 10 小时'),
      _Milestone(50, '沉浸者', '累计观看 50 小时'),
      _Milestone(100, '百小时修行', '累计观看 100 小时'),
      _Milestone(300, '时间领主', '累计观看 300 小时'),
    ])
      build('hours', m, hours),
    for (final m in const [
      _Milestone(5, '初探异世界', '看过 5 部番剧'),
      _Milestone(20, '阅番无数', '看过 20 部番剧'),
      _Milestone(50, '活字片单', '看过 50 部番剧'),
      _Milestone(100, '百番斩', '看过 100 部番剧'),
    ])
      build('titles', m, stats.distinctAnime),
    for (final m in const [
      _Milestone(7, '一周不断更', '有观看记录的天数达到 7 天'),
      _Milestone(30, '月度常客', '有观看记录的天数达到 30 天'),
      _Milestone(100, '百日追番', '有观看记录的天数达到 100 天'),
    ])
      build('days', m, activeDays),
  ];

  final unlocked = all.where((a) => a.unlocked).toList();
  final locked = all.where((a) => !a.unlocked).toList()
    ..sort((a, b) => b.progressRatio.compareTo(a.progressRatio));
  return [...unlocked, ...locked];
}

int _activeDays(List<History> histories) {
  final days = <int>{};
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updatedMs = progress.effectiveUpdatedAtMs(history.lastWatchTime);
      final updated = DateTime.fromMillisecondsSinceEpoch(updatedMs);
      days.add(updated.year * 10000 + updated.month * 100 + updated.day);
    }
  }
  return days.length;
}

/// Batch 313 (#23): badge inputs beyond watch history.
/// B360 (#46) adds genre exploration, cross-zone activity
/// and reading time.
class BadgeInputs {
  final int collectCount;
  final int downloadCount;
  final int danmakuSentCount;

  /// Distinct genre/tag names across watched titles.
  final int genreCount;

  /// Zones with any activity (anime/manga/novel/film), 0-4.
  final int zonesActive;

  /// Manga + novel reading minutes.
  final int readingMinutes;

  /// B365 (#68): total focus-mode minutes.
  final int focusMinutes;

  const BadgeInputs({
    this.collectCount = 0,
    this.downloadCount = 0,
    this.danmakuSentCount = 0,
    this.genreCount = 0,
    this.zonesActive = 0,
    this.readingMinutes = 0,
    this.focusMinutes = 0,
  });
}

/// B360 (#46): distinct genre names from watched titles'
/// tags (top tags only, so one title cannot flood the
/// count). Pure.
int genreCountOf(List<History> histories, {int tagsPerTitle = 3}) {
  final genres = <String>{};
  for (final h in histories) {
    for (final tag in h.bangumiItem.tags.take(tagsPerTitle)) {
      final name = tag.name.trim();
      if (name.isNotEmpty) genres.add(name);
    }
  }
  return genres.length;
}

/// B360 (#46): longest consecutive active-day run ever
/// (not just the current streak). Pure over day keys.
int longestStreakDays(Set<int> activeDayKeys) {
  if (activeDayKeys.isEmpty) return 0;
  final days = <DateTime>[
    for (final k in activeDayKeys)
      DateTime(k ~/ 10000, (k ~/ 100) % 100, k % 100),
  ]..sort();
  var best = 1;
  var run = 1;
  for (var i = 1; i < days.length; i++) {
    if (days[i].difference(days[i - 1]).inDays == 1) {
      run++;
      if (run > best) best = run;
    } else {
      run = 1;
    }
  }
  return best;
}

/// Consecutive active days ending today (or yesterday,
/// so a streak is not shown broken before today's first
/// watch). Pure over the day set for tests.
int streakDays(Set<int> activeDayKeys, DateTime now) {
  int keyOf(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
  var cursor = DateTime(now.year, now.month, now.day);
  if (!activeDayKeys.contains(keyOf(cursor))) {
    cursor = cursor.subtract(const Duration(days: 1));
    if (!activeDayKeys.contains(keyOf(cursor))) return 0;
  }
  var streak = 0;
  while (activeDayKeys.contains(keyOf(cursor))) {
    streak++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return streak;
}

Set<int> activeDayKeysOf(List<History> histories) {
  final days = <int>{};
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updatedMs = progress.effectiveUpdatedAtMs(history.lastWatchTime);
      final updated = DateTime.fromMillisecondsSinceEpoch(updatedMs);
      days.add(updated.year * 10000 + updated.month * 100 + updated.day);
    }
  }
  return days;
}

/// Full badge wall: the original history milestones plus
/// collect / download / danmaku-sent / streak series.
List<Achievement> evaluateBadges(
  List<History> histories, {
  BadgeInputs inputs = const BadgeInputs(),
  DateTime? now,
}) {
  final base = evaluateAchievements(histories);
  Achievement build(String series, _Milestone m, int current) => Achievement(
    id: '$series-${m.threshold}',
    title: m.title,
    description: m.description,
    current: current,
    threshold: m.threshold,
  );
  final streak = streakDays(activeDayKeysOf(histories), now ?? DateTime.now());
  final extra = <Achievement>[
    for (final m in const [
      _Milestone(3, '连续三日', '连续打卡观看 3 天'),
      _Milestone(7, '一周全勤', '连续打卡观看 7 天'),
      _Milestone(30, '月度全勤', '连续打卡观看 30 天'),
    ])
      build('streak', m, streak),
    for (final m in const [
      _Milestone(10, '收藏入门', '收藏 10 部作品'),
      _Milestone(50, '收藏家', '收藏 50 部作品'),
      _Milestone(100, '私人片库', '收藏 100 部作品'),
    ])
      build('collect', m, inputs.collectCount),
    for (final m in const [
      _Milestone(5, '离线先锋', '下载 5 集离线内容'),
      _Milestone(30, '离线大户', '下载 30 集离线内容'),
      _Milestone(100, '移动硬盘', '下载 100 集离线内容'),
    ])
      build('download', m, inputs.downloadCount),
    for (final m in const [
      _Milestone(1, '弹幕首发', '发送第 1 条弹幕'),
      _Milestone(50, '弹幕常客', '累计发送 50 条弹幕'),
      _Milestone(200, '弹幕达人', '累计发送 200 条弹幕'),
    ])
      build('danmaku', m, inputs.danmakuSentCount),
    // B360 (#46): longest-ever streak, genre exploration,
    // four-zone activity and reading time.
    for (final m in const [
      _Milestone(14, '连看两周', '最长连续观看 14 天'),
      _Milestone(60, '连看两月', '最长连续观看 60 天'),
      _Milestone(180, '半年不断更', '最长连续观看 180 天'),
    ])
      build('longstreak', m, longestStreakDays(activeDayKeysOf(histories))),
    for (final m in const [
      _Milestone(5, '题材初探', '看过 5 种题材的作品'),
      _Milestone(15, '口味广博', '看过 15 种题材的作品'),
      _Milestone(30, '题材全图鉴', '看过 30 种题材的作品'),
    ])
      build('genre', m, inputs.genreCount),
    for (final m in const [
      _Milestone(2, '双区玩家', '在 2 个区有活动记录'),
      _Milestone(3, '三区常客', '在 3 个区有活动记录'),
      _Milestone(4, '四区全勤', '动漫、漫画、小说、影视四区都有活动记录'),
    ])
      build('zones', m, inputs.zonesActive.clamp(0, 4)),
    for (final m in const [
      _Milestone(10, '阅读入门', '漫画与小说累计阅读 10 小时'),
      _Milestone(50, '书虫', '漫画与小说累计阅读 50 小时'),
      _Milestone(200, '活字图书馆', '漫画与小说累计阅读 200 小时'),
    ])
      build('reading', m, inputs.readingMinutes ~/ 60),
    // B365 (#68): focus-mode time.
    for (final m in const [
      _Milestone(60, '专注初体验', '专注模式累计 1 小时'),
      _Milestone(600, '心无旁骛', '专注模式累计 10 小时'),
      _Milestone(3000, '入定', '专注模式累计 50 小时'),
    ])
      build('focus', m, inputs.focusMinutes),
  ];
  final all = [...base, ...extra];
  final unlocked = all.where((a) => a.unlocked).toList();
  final locked = all.where((a) => !a.unlocked).toList()
    ..sort((a, b) => b.progressRatio.compareTo(a.progressRatio));
  return [...unlocked, ...locked];
}

/// Badges unlocked now that were not in [notifiedIds] —
/// the ones that should post an inbox notification.
List<Achievement> newlyUnlocked(
  List<Achievement> badges,
  Set<String> notifiedIds,
) => [
  for (final b in badges)
    if (b.unlocked && !notifiedIds.contains(b.id)) b,
];

/// Next locked tier per series prefix, for progress UI.
Achievement? nextTierOf(List<Achievement> badges, String series) {
  Achievement? best;
  for (final b in badges) {
    if (!b.id.startsWith('$series-') || b.unlocked) continue;
    if (best == null || b.threshold < best.threshold) best = b;
  }
  return best;
}
