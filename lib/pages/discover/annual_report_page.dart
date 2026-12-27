import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/discover/report_share_card.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/services/novel/novel_stats.dart';
import 'package:anikumo/services/stats/annual_report.dart';
import 'package:anikumo/utils/constants.dart';

/// B337 (#38): 数据年报 — one calendar year across zones:
/// watching (episodes/minutes/favourite/types), manga and
/// novel reading time, active days and the busiest month,
/// with the existing share-card capture. Manga chapters/pages
/// are lifetime counters and labelled as such; novel has no
/// chapter counter, so none is shown.
class AnnualReportPage extends StatefulWidget {
  const AnnualReportPage({super.key});

  @override
  State<AnnualReportPage> createState() => _AnnualReportPageState();
}

class _AnnualReportPageState extends State<AnnualReportPage> {
  int? _year;

  String _hours(int minutes) => (minutes / 60).toStringAsFixed(1);

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('数据年报'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    final histories = inject<IHistoryRepository>().getAllHistories();
    final manga = MangaStatsStore.load();
    final novel = NovelStatsStore.load();
    final years = annualReportYears(
      histories,
      mangaSecondsByDay: manga.secondsByDay,
      novelSecondsByDay: novel.secondsByDay,
    );
    final year = (_year != null && years.contains(_year)) ? _year! : years.last;
    final report = computeAnnualReport(
      histories,
      year: year,
      mangaSecondsByDay: manga.secondsByDay,
      novelSecondsByDay: novel.secondsByDay,
      mangaChaptersFinished: manga.chaptersFinished,
      mangaPagesRead: manga.pagesRead,
    );
    final maxMonthly = report.monthlyTotalMinutes.fold<int>(
      0,
      (a, b) => a > b ? a : b,
    );

    Widget tile(String value, String label) => Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(
            children: [
              Text(
                value,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(label, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('数据年报')),
        actions: [
          IconButton(
            tooltip: S.t('分享卡'),
            icon: const Icon(AnikumoIcons.ios_share_rounded),
            onPressed: () => showReportShareCard(
              context,
              periodLabel: S.f('{} 年数据年报', [year]),
              episodes: report.anime.episodes,
              minutes: report.totalMinutes,
              activeDays: report.activeDays,
              topTags: [for (final tag in report.anime.topTags) tag.name],
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(StyleString.pagePadding),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: S.t('上一年'),
                icon: const Icon(Icons.chevron_left),
                onPressed: years.indexOf(year) > 0
                    ? () =>
                          setState(() => _year = years[years.indexOf(year) - 1])
                    : null,
              ),
              Text(
                S.f('{} 年', [year]),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              IconButton(
                tooltip: S.t('下一年'),
                icon: const Icon(Icons.chevron_right),
                onPressed: years.indexOf(year) < years.length - 1
                    ? () =>
                          setState(() => _year = years[years.indexOf(year) + 1])
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (report.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(child: Text(S.t('这一年还没有观看或阅读记录'))),
            )
          else ...[
            Row(
              children: [
                tile(S.f('{} 小时', [_hours(report.totalMinutes)]), S.t('总时长')),
                tile(S.f('{} 集', [report.anime.episodes]), S.t('观看集数')),
                tile(S.f('{} 天', [report.activeDays]), S.t('活跃天数')),
              ],
            ),
            Row(
              children: [
                tile(S.f('{} 小时', [_hours(report.anime.minutes)]), S.t('观看时长')),
                tile(S.f('{} 小时', [_hours(report.mangaMinutes)]), S.t('漫画阅读')),
                tile(S.f('{} 小时', [_hours(report.novelMinutes)]), S.t('小说阅读')),
              ],
            ),
            const SizedBox(height: StyleString.sectionSpace),
            if (report.anime.topTitleName.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.favorite_outline),
                title: Text(S.t('年度最爱')),
                subtitle: Text(
                  S.f('{} · {} 集', [
                    report.anime.topTitleName,
                    report.anime.topTitleEpisodes,
                  ]),
                ),
              ),
            if (report.busiestMonth > 0)
              ListTile(
                leading: const Icon(Icons.calendar_month_outlined),
                title: Text(S.t('最活跃月份')),
                subtitle: Text(S.f('{} 月', [report.busiestMonth])),
              ),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(S.t('漫画话数（累计）')),
              subtitle: Text(
                S.f('读完 {} 话 · {} 页', [
                  report.mangaChaptersFinished,
                  report.mangaPagesRead,
                ]),
              ),
            ),
            if (report.anime.topTags.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                S.t('类型分布'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < report.anime.topTags.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 96,
                        child: Text(
                          report.anime.topTags[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Expanded(
                        child: LinearProgressIndicator(
                          value: report.topTagShares[i],
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${(report.topTagShares[i] * 100).round()}%',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 8),
            Text(
              S.t('每月总时长'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 96,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var month = 1; month <= 12; month++)
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            height: maxMonthly == 0
                                ? 2
                                : 4 +
                                      64 *
                                          report.monthlyTotalMinutes[month -
                                              1] /
                                          maxMonthly,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              color: month == report.busiestMonth
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.primary.withValues(
                                      alpha: 0.35,
                                    ),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text('$month', style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: StyleString.sectionSpace),
          Text(
            S.t(
              '观看时长按播放进度估算；漫画话数与页数为累计值（无按年拆分）；'
              '小说暂无章节计数，只统计阅读时长。',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
