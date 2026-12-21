import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/anime/anime_stats.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// Batch 233 （观影报告 pack): the watch report page —
/// exists only while the pack is installed (the entry in
/// 扩展设置 is gated, and this page double-checks via the
/// caller's navigation). All numbers come from the local
/// history store.
class AnimeStatsPage extends StatelessWidget {
  const AnimeStatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final histories = inject<IHistoryRepository>().getAllHistories();
    final stats = AnimeWatchStats.fromHistories(histories);
    final theme = Theme.of(context);
    final maxDay = stats.lastSevenDays.fold<Duration>(
      Duration.zero,
      (a, b) => b > a ? b : a,
    );
    return Scaffold(
      appBar: AppBar(title: Text(S.t('观影报告'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Text(
            S.f('累计观看 {}', [formatWatchDuration(stats.totalWatchTime)]),
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 6),
          Text(
            S.f('共 {} 部番 · {} 集（按本机历史里每集的最远进度统计）', [
              stats.titlesWatched,
              stats.episodesWatched,
            ]),
            style: theme.textTheme.bodySmall,
          ),
          if (stats.mostWatchedTitle.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(S.t('看得最多'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              S.f('《{}》 · {}', [
                stats.mostWatchedTitle,
                formatWatchDuration(stats.mostWatchedTime),
              ]),
            ),
          ],
          const SizedBox(height: 24),
          Text(S.t('最近 7 天'), style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          SizedBox(
            height: 120,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            height: maxDay.inMilliseconds == 0
                                ? 2
                                : 8 +
                                      72 *
                                          (stats
                                                  .lastSevenDays[i]
                                                  .inMilliseconds /
                                              maxDay.inMilliseconds),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(
                                alpha: i == 6 ? 1 : 0.45,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 6),
                          // B346: long translations must
                          // not wrap inside the fixed-height
                          // chart column.
                          Text(
                            i == 6 ? S.t('今天') : S.f('{}天前', [6 - i]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            S.t('柱子按每集最后更新的那天归集，是大致节奏，不是精确账单。'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
