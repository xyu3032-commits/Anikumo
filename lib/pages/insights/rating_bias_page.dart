import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/collect/rating_bias.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B390 (#8): my rating distribution vs the community's
/// (vote-weighted), mean bias and the titles I score
/// most above / below the community. Bars are plain
/// Containers sized by share — no chart library. With
/// fewer than [ratingBiasMinSample] sample titles the
/// distributions still show, but no bias conclusion or
/// ranking is presented.
class RatingBiasPage extends StatelessWidget {
  const RatingBiasPage({super.key});

  @override
  Widget build(BuildContext context) => GuestGuard(
        title: S.t('评分分布与个人偏差'),
        builder: _buildGuarded,
      );

  Widget _buildGuarded(BuildContext context) {
    final report = loadRatingBias();
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final noteStyle = theme.textTheme.bodySmall?.copyWith(
            color: ImmersivePalette.muted,
          );
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(title: Text(S.t('评分分布与个人偏差'))),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Text(
                  S.t('只统计仍在收藏中、我评过分且有社区分的作品；社区分布按每部作品各分数的投票数加权汇总，投票越多权重越大。'),
                  style: noteStyle,
                ),
                const SizedBox(height: 20),
                if (report.sampleCount == 0)
                  _emptyState(theme)
                else ...[
                  if (!report.enoughSample) ...[
                    Card(
                      color: ImmersivePalette.soft,
                      child: ListTile(
                        leading: const Icon(
                          AnikumoIcons.info_outline_rounded,
                          color: ImmersivePalette.accent,
                        ),
                        title: Text(
                          S.f(
                            '样本不足：至少需要 {} 部有社区分的已评分收藏作品才能给出偏差结论，当前 {} 部。以下分布仅供参考。',
                            [ratingBiasMinSample, report.sampleCount],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  _sectionTitle(theme, S.t('我的评分分布')),
                  const SizedBox(height: 8),
                  _distribution(
                    theme,
                    values: report.personalDistribution,
                    total: report.sampleCount,
                    countLabel: (n) => S.f('{} 部', [n]),
                    color: ImmersivePalette.accent,
                  ),
                  const SizedBox(height: 24),
                  _sectionTitle(theme, S.t('社区评分分布')),
                  const SizedBox(height: 8),
                  if (report.communityVoteTotal == 0)
                    Text(
                      S.t('社区分布数据不足：收藏作品缺少各分数投票明细。'),
                      style: noteStyle,
                    )
                  else
                    _distribution(
                      theme,
                      values: report.communityDistribution,
                      total: report.communityVoteTotal,
                      countLabel: (n) => S.f('{} 票', [n]),
                      color: ImmersivePalette.muted,
                    ),
                  if (report.enoughSample) ...[
                    const SizedBox(height: 24),
                    Text(
                      S.f('样本 {} 部 · 我的平均 {} · 社区平均 {}', [
                        report.sampleCount,
                        report.myAverage.toStringAsFixed(2),
                        report.communityAverage.toStringAsFixed(2),
                      ]),
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      S.f(
                        '平均偏差 {}（正数表示我打分比社区宽松，负数表示更严格）',
                        [_signed(report.meanBias)],
                      ),
                      style: noteStyle,
                    ),
                    if (report.overrated.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _sectionTitle(theme, S.t('我高估的作品')),
                      const SizedBox(height: 8),
                      for (final entry in report.overrated)
                        _biasTile(context, entry),
                    ],
                    if (report.underrated.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _sectionTitle(theme, S.t('我低估的作品')),
                      const SizedBox(height: 8),
                      for (final entry in report.underrated)
                        _biasTile(context, entry),
                    ],
                  ],
                  if (report.excludedCount > 0) ...[
                    const SizedBox(height: 24),
                    Text(
                      S.f('另有 {} 部已评分作品不在收藏中或无社区分，未计入。', [
                        report.excludedCount,
                      ]),
                      style: noteStyle,
                    ),
                  ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  String _signed(double value) =>
      '${value >= 0 ? '+' : ''}${value.toStringAsFixed(2)}';

  Widget _sectionTitle(ThemeData theme, String title) => Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      );

  Widget _emptyState(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(top: 48),
      child: Column(
        children: [
          const Icon(
            AnikumoIcons.star_rounded,
            size: 48,
            color: ImmersivePalette.accent,
          ),
          const SizedBox(height: 16),
          Text(
            S.t('还没有可统计的评分'),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            S.t('给收藏的作品打分后，这里会对比你的评分分布与社区分布。'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: ImmersivePalette.muted,
            ),
          ),
        ],
      ),
    );
  }

  /// Ten rows (score 10 down to 1), bar width = share of
  /// [total] via FractionallySizedBox inside a track.
  Widget _distribution(
    ThemeData theme, {
    required List<int> values,
    required int total,
    required String Function(int) countLabel,
    required Color color,
  }) {
    return Column(
      children: [
        for (var score = 10; score >= 1; score--)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Text(
                    '$score',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Container(
                    height: 14,
                    decoration: BoxDecoration(
                      color: ImmersivePalette.soft,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor:
                          total <= 0 ? 0 : (values[score - 1] / total)
                              .clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 72,
                  child: Text(
                    countLabel(values[score - 1]),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: ImmersivePalette.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _biasTile(BuildContext context, RatingBiasEntry entry) {
    return Card(
      color: ImmersivePalette.soft,
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: const Icon(
          AnikumoIcons.star_rounded,
          color: ImmersivePalette.accent,
        ),
        title: Text(entry.title),
        subtitle: Text(
          S.f('我 {} 分 · 社区 {} 分 · 偏差 {}', [
            entry.myScore,
            entry.communityScore.toStringAsFixed(1),
            _signed(entry.bias),
          ]),
        ),
        trailing: const Icon(
          AnikumoIcons.arrow_forward_ios_rounded,
          size: 14,
        ),
        onTap: () => context.pushNamed(
          '/info/',
          arguments: entry.collected.bangumiItem,
        ),
      ),
    );
  }
}
