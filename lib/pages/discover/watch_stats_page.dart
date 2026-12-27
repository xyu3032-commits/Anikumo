import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/glass/glass_surface.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/services/novel/novel_stats.dart';
import 'package:anikumo/services/stats/reading_time_stats.dart';
import 'package:anikumo/services/stats/watch_stats.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';

/// 观看统计 (hub 区二）: totals and charts computed from
/// local playback history (see [computeWatchStats]).
///
/// Batch 286 (#1): the page is now three zone sections —
/// anime viewing (totals, last 7 days, last 12 months),
/// manga reading and novel reading (totals + monthly
/// bars from the per-day second buckets). Manga time
/// has been recorded since Batch 15; novel time only
/// since this batch, and its section says so.
class WatchStatsPage extends StatelessWidget {
  const WatchStatsPage({super.key});

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('观看统计'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final histories = inject<IHistoryRepository>().getAllHistories();
    final stats = computeWatchStats(histories);
    final mangaStats = MangaStatsStore.load();
    final novelStats = NovelStatsStore.load();
    final hasAnyData = stats.totalEpisodes > 0 ||
        mangaStats.secondsRead > 0 ||
        novelStats.secondsRead > 0;
    return Scaffold(
      appBar: SysAppBar(title: Text(S.t('观看统计'))),
      body: !hasAnyData
          ? GeneralEmptyState(
              icon: AnikumoIcons.bar_chart_rounded,
              title: S.t('还没有观看记录'),
            )
          : ListView(
              padding: const EdgeInsets.all(StyleString.pagePadding),
              children: [
                if (stats.totalEpisodes > 0) ...[
                  _sectionTitle(context, S.t('动漫观看')),
                  const SizedBox(height: StyleString.sectionHeaderSpace),
                  Row(
                    children: [
                      Expanded(
                        child: _StatTile(
                          icon: AnikumoIcons.play_circle_outline,
                          value: '${stats.totalEpisodes}',
                          label: S.t('看过的集数'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _StatTile(
                          icon: AnikumoIcons.schedule_outlined,
                          value: _formatMinutes(stats.totalMinutes),
                          label: S.t('观看时长'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _StatTile(
                          icon: AnikumoIcons.movie_outlined,
                          value: '${stats.distinctAnime}',
                          label: S.t('看过的番剧'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: StyleString.sectionSpace),
                  _sectionTitle(context, S.t('最近 7 天')),
                  const SizedBox(height: StyleString.sectionHeaderSpace),
                  GlassSurface(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                    child: SizedBox(
                      height: 200,
                      child: _WeekChart(values: stats.last7DaysEpisodes),
                    ),
                  ),
                  if (stats.mostWatchedWeekday > 0) ...[
                    const SizedBox(height: StyleString.sectionSpace),
                    GlassSurface(
                      padding: const EdgeInsets.all(StyleString.pagePadding),
                      child: Row(
                        children: [
                          const Icon(AnikumoIcons.favorite_outline),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              S.f('你最爱在星期{}看番', [S.t('周${'一二三四五六日'[stats.mostWatchedWeekday - 1]}')]),
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: StyleString.sectionSpace),
                  _sectionTitle(context, S.t('近 12 个月')),
                  const SizedBox(height: StyleString.sectionHeaderSpace),
                  GlassSurface(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                    child: SizedBox(
                      height: 200,
                      child: Builder(builder: (context) {
                        final monthly = computeMonthlyWatchStats(histories);
                        return _MonthlyChart(
                          values: [for (final m in monthly) m.minutes],
                          labels: [for (final m in monthly) '${m.month}'],
                        );
                      }),
                    ),
                  ),
                ],
                if (mangaStats.secondsRead > 0) ...[
                  const SizedBox(height: StyleString.sectionSpace),
                  _readingSection(
                    context,
                    title: S.t('漫画阅读'),
                    secondsByDay: mangaStats.secondsByDay,
                    totalSeconds: mangaStats.secondsRead,
                  ),
                ],
                if (novelStats.secondsRead > 0) ...[
                  const SizedBox(height: StyleString.sectionSpace),
                  _readingSection(
                    context,
                    title: S.t('小说阅读'),
                    secondsByDay: novelStats.secondsByDay,
                    totalSeconds: novelStats.secondsRead,
                    note: S.t('阅读时长自本版本开始统计'),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Text(
      title,
      style: Theme.of(context)
          .textTheme
          .titleMedium
          ?.copyWith(fontWeight: FontWeight.w700),
    );
  }

  Widget _readingSection(
    BuildContext context, {
    required String title,
    required Map<String, int> secondsByDay,
    required int totalSeconds,
    String? note,
  }) {
    final now = DateTime.now();
    final monthly = monthlyReadingSeconds(secondsByDay, now: now);
    final thisMonth = monthly.isEmpty ? 0 : monthly.last.seconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(context, title),
        const SizedBox(height: StyleString.sectionHeaderSpace),
        Row(
          children: [
            Expanded(
              child: _StatTile(
                icon: AnikumoIcons.schedule_outlined,
                value: _formatSeconds(totalSeconds),
                label: S.t('总阅读时长'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatTile(
                icon: AnikumoIcons.date_range_outlined,
                value: _formatSeconds(thisMonth),
                label: S.t('本月阅读'),
              ),
            ),
          ],
        ),
        const SizedBox(height: StyleString.sectionHeaderSpace),
        GlassSurface(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
          child: SizedBox(
            height: 200,
            child: _MonthlyChart(
              values: [
                for (final month in monthly) (month.seconds / 60).round(),
              ],
              labels: [for (final month in monthly) '${month.month}'],
            ),
          ),
        ),
        if (note != null) ...[
          const SizedBox(height: 8),
          Text(
            note,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.outline,
                ),
          ),
        ],
      ],
    );
  }

  static String _formatMinutes(int minutes) {
    if (minutes < 60) return S.f('{} 分钟', [minutes]);
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return rest == 0 ? S.f('{} 小时', [hours]) : S.f('{} 小时 {} 分', [hours, rest]);
  }

  static String _formatSeconds(int seconds) {
    if (seconds <= 0) return S.f('{} 分钟', [0]);
    return _formatMinutes((seconds / 60).ceil());
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      child: Column(
        children: [
          Icon(icon, size: 20),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.values});

  final List<int> values;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxValue = values.fold(0, math.max);
    final maxY = math.max(5, (maxValue * 1.25).ceil()).toDouble();
    final today = DateTime.now();
    String dayLabel(int index) {
      final date = today.subtract(Duration(days: 6 - index));
      return '日一二三四五六'[date.weekday % 7];
    }

    return BarChart(
      BarChartData(
        maxY: maxY,
        borderData: FlBorderData(show: false),
        gridData: const FlGridData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 26,
              getTitlesWidget: (value, meta) {
                final index = value.toInt();
                if (index < 0 || index > 6) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    S.t(dayLabel(index)),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                );
              },
            ),
          ),
        ),
        barGroups: List.generate(7, (index) {
          return BarChartGroupData(
            x: index,
            barRods: [
              BarChartRodData(
                toY: values[index].toDouble(),
                width: 18,
                color: scheme.primary,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(6),
                ),
                backDrawRodData: BackgroundBarChartRodData(
                  show: true,
                  toY: maxY,
                  color: scheme.surfaceContainerHighest,
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

/// Batch 286 (#1): twelve monthly bars (values in
/// minutes), labelled by month number.
class _MonthlyChart extends StatelessWidget {
  const _MonthlyChart({required this.values, required this.labels});

  final List<int> values;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxValue = values.fold(0, math.max);
    final maxY = math.max(5, (maxValue * 1.25).ceil()).toDouble();
    return BarChart(
      BarChartData(
        maxY: maxY,
        borderData: FlBorderData(show: false),
        gridData: const FlGridData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 26,
              getTitlesWidget: (value, meta) {
                final index = value.toInt();
                if (index < 0 || index >= labels.length) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    labels[index],
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                );
              },
            ),
          ),
        ),
        barGroups: List.generate(values.length, (index) {
          return BarChartGroupData(
            x: index,
            barRods: [
              BarChartRodData(
                toY: values[index].toDouble(),
                width: 12,
                color: scheme.primary,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(4),
                ),
                backDrawRodData: BackgroundBarChartRodData(
                  show: true,
                  toY: maxY,
                  color: scheme.surfaceContainerHighest,
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}
