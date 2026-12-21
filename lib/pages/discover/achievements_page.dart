import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/glass/glass_surface.dart';
import 'dart:async';
import 'dart:convert';

import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/repositories/download_repository.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/danmaku/local_danmaku.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/services/novel/novel_stats.dart';
import 'package:anikumo/services/share/badge_share.dart';
import 'package:anikumo/pages/discover/badge_share_card.dart';
import 'package:anikumo/services/stats/achievements.dart';
import 'package:anikumo/services/stats/weekly_report.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// 观看成就： milestones over the local watch history — episodes,
/// hours, distinct titles and active days. Unlocked first, then the
/// closest locked ones with progress bars.
class AchievementsPage extends StatefulWidget {
  const AchievementsPage({super.key});

  @override
  State<AchievementsPage> createState() => _AchievementsPageState();
}

class _AchievementsPageState extends State<AchievementsPage> {
  late final List<Achievement> achievements;
  late final List<History> _histories;

  @override
  void initState() {
    super.initState();
    var collectCount = 0;
    var downloadCount = 0;
    try {
      collectCount = GStorage.collectibles.length;
    } catch (_) {}
    try {
      downloadCount = inject<IDownloadRepository>().getAllRecords().length;
    } catch (_) {}
    _histories = inject<IHistoryRepository>().getAllHistories();
    achievements = evaluateBadges(
      _histories,
      inputs: BadgeInputs(
        collectCount: collectCount,
        downloadCount: downloadCount,
        danmakuSentCount: LocalDanmakuStore.totalCount,
      ),
    );
    // Batch 313 (#23): newly unlocked badges post to
    // the notification inbox once.
    unawaited(_notifyNewUnlocks());
  }

  Future<void> _notifyNewUnlocks() async {
    try {
      final raw =
          GStorage.getSetting(SettingsKeys.achievementNotifiedJson);
      final notified = <String>{
        if (raw.isNotEmpty)
          for (final e in (jsonDecode(raw) as List)) e.toString(),
      };
      final fresh = newlyUnlocked(achievements, notified);
      if (fresh.isEmpty) return;
      for (final badge in fresh) {
        await UpdateNotificationService.showExternal(
          key: 'achievement:${badge.id}',
          title: S.t('成就解锁'),
          body: '${S.t(badge.title)} · ${S.t(badge.description)}',
        );
        notified.add(badge.id);
      }
      await GStorage.putSetting(
        SettingsKeys.achievementNotifiedJson,
        jsonEncode(notified.toList()),
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unlockedCount = achievements.where((a) => a.unlocked).length;
    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('成就徽章')),
        actions: [
          // Batch 326 (#14): badges + weekly report share image.
          IconButton(
            tooltip: S.t('成就与周报分享图'),
            icon: const Icon(AnikumoIcons.ios_share_rounded),
            onPressed: () {
              final weekly = computeWeeklyReport(
                _histories,
                now: DateTime.now(),
                mangaSecondsByDay: MangaStatsStore.load().secondsByDay,
                novelSecondsByDay: NovelStatsStore.load().secondsByDay,
              );
              showBadgeShareCard(
                context,
                assembleBadgeShare(achievements, weekly),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          StyleString.pagePadding,
          8,
          StyleString.pagePadding,
          StyleString.sectionSpace,
        ),
        children: [
          GlassSurface(
            strong: true,
            child: Row(
              children: [
                Icon(AnikumoIcons.emoji_events_rounded,
                    color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    S.f('已解锁 {} / {} 个成就', [unlockedCount, achievements.length]),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          for (final achievement in achievements) ...[
            Card(
              elevation: 0,
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(
                      achievement.unlocked
                          ? AnikumoIcons.verified_rounded
                          : AnikumoIcons.lock_outline_rounded,
                      color: achievement.unlocked
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outline,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            S.t(achievement.title),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            S.t(achievement.description),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                          if (!achievement.unlocked) ...[
                            const SizedBox(height: 8),
                            LinearProgressIndicator(
                              value: achievement.progressRatio,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${achievement.current} / ${achievement.threshold}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.outline,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}
