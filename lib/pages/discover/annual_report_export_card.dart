import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/stats/annual_report.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B385 (#30): the captured annual-report card itself
/// (see annual_report_export.dart for the export flow).
class AnnualReportExportCard extends StatelessWidget {
  const AnnualReportExportCard({super.key, required this.report, this.periodLabel});

  final AnnualReport report;
  final String? periodLabel;

  String _hours(int minutes) => (minutes / 60).toStringAsFixed(1);

  Widget _stat(String value, String label) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(
            color: ImmersivePalette.ink,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          label,
          style: const TextStyle(color: ImmersivePalette.muted, fontSize: 11),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final maxMonthly = report.monthlyTotalMinutes.fold<int>(
      0,
      (a, b) => a > b ? a : b,
    );
    return Container(
      width: 320,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ImmersivePalette.background,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: ImmersivePalette.accent.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'ANIKUMO',
            style: TextStyle(
              color: ImmersivePalette.muted,
              fontSize: 11,
              letterSpacing: 4,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            periodLabel ?? S.f('{} 年数据年报', [report.year]),
            style: const TextStyle(
              color: ImmersivePalette.ink,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _stat(S.f('{} 小时', [_hours(report.totalMinutes)]), S.t('总时长')),
              _stat(S.f('{} 集', [report.anime.episodes]), S.t('观看集数')),
              _stat(S.f('{} 天', [report.activeDays]), S.t('活跃天数')),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _stat(S.f('{} 小时', [_hours(report.anime.minutes)]), S.t('观看时长')),
              _stat(S.f('{} 小时', [_hours(report.mangaMinutes)]), S.t('漫画阅读')),
              _stat(S.f('{} 小时', [_hours(report.novelMinutes)]), S.t('小说阅读')),
            ],
          ),
          if (report.anime.topTitleName.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              S.t('年度最爱'),
              style: const TextStyle(
                color: ImmersivePalette.accent,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              S.f('{} · {} 集', [
                report.anime.topTitleName,
                report.anime.topTitleEpisodes,
              ]),
              style: const TextStyle(
                color: ImmersivePalette.ink,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (report.busiestMonth > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '${S.t('最活跃月份')} · ${S.f('{} 月', [report.busiestMonth])}',
                style: const TextStyle(
                  color: ImmersivePalette.muted,
                  fontSize: 12,
                ),
              ),
            ),
          if (report.anime.topTags.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tag in report.anime.topTags.take(5))
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: ImmersivePalette.soft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      tag.name,
                      style: const TextStyle(
                        color: ImmersivePalette.ink,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Text(
            S.t('每月总时长'),
            style: const TextStyle(color: ImmersivePalette.muted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 64,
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
                              : 3 +
                                    42 *
                                        report.monthlyTotalMinutes[month - 1] /
                                        maxMonthly,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: month == report.busiestMonth
                                ? ImmersivePalette.accent
                                : ImmersivePalette.accent.withValues(
                                    alpha: 0.35,
                                  ),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$month',
                          style: const TextStyle(
                            color: ImmersivePalette.muted,
                            fontSize: 9,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
