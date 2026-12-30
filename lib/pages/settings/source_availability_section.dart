import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/source_availability.dart';
import 'package:anikumo/services/plugin/source_speed_history.dart';
import 'package:anikumo/services/plugin/source_speed_rank.dart';

/// B394 (#31): availability score ranking under the
/// speed trend chart. Score blends recency-weighted
/// success rate with latency; sample-poor sources are
/// labelled and ranked last. Display only.
class SourceAvailabilitySection extends StatelessWidget {
  const SourceAvailabilitySection({super.key, required this.records});

  final List<SourceSpeedRecord> records;

  @override
  Widget build(BuildContext context) {
    final ranked = rankSourceAvailability(records);
    if (ranked.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.t('源可用性评分排行'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              S.t(
                '按测速历史计算：近期成功率占七成、平均耗时占三成；少于 3 次记录的源标为样本不足排在最后。仅供参考，不会自动禁用源。',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < ranked.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${i + 1}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: ranked[i].samplePoor
                              ? colors.onSurfaceVariant
                              : colors.primary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${ranked[i].name} · '
                            '${S.t(sourceSpeedKindLabelKey(ranked[i].kind))}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            S.f('{} 次 · 成功率 {}% · 平均 {} · {}', [
                              ranked[i].samples,
                              (ranked[i].successRate * 100).round(),
                              ranked[i].averageMs == null
                                  ? '—'
                                  : '${ranked[i].averageMs} ms',
                              S.t(ranked[i].gradeLabelKey),
                            ]),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      ranked[i].score == null
                          ? '—'
                          : ranked[i].score!.round().toString(),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
