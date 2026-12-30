import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:anikumo/pages/settings/source_availability_section.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/source_speed_history.dart';
import 'package:anikumo/services/plugin/source_speed_rank.dart';

/// B385 (#33): speed-test history trend section for the
/// source speed page. One source at a time (picker
/// chips), latency over time as a line or bar chart
/// (CustomPaint, no chart package), failures marked in
/// the error color. Data is the archive written by
/// [SourceSpeedHistoryStore]; empty archive says so
/// instead of drawing a fake flat line.
class SourceSpeedTrendSection extends StatefulWidget {
  const SourceSpeedTrendSection({super.key, required this.records});

  final List<SourceSpeedRecord> records;

  @override
  State<SourceSpeedTrendSection> createState() =>
      _SourceSpeedTrendSectionState();
}

class _SourceSpeedTrendSectionState extends State<SourceSpeedTrendSection> {
  String? _selectedKey;
  bool _bars = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final groups = groupSourceSpeedHistory(widget.records);
    if (groups.isEmpty) {
      return Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Text(
            S.t('测速历史趋势：还没有存档，跑一次一键测速后这里会按源画出耗时变化。'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final selectedKey = groups.containsKey(_selectedKey)
        ? _selectedKey!
        : groups.keys.first;
    final records = groups[selectedKey]!;
    final stats = summarizeSourceSpeedTrend(records);
    String ms(int? value) => value == null ? '—' : '$value ms';
    return Column(
      children: [
        SourceAvailabilitySection(records: widget.records),
        Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    S.t('测速历史趋势'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: false, label: Text(S.t('折线'))),
                    ButtonSegment(value: true, label: Text(S.t('柱状'))),
                  ],
                  selected: {_bars},
                  onSelectionChanged: (s) => setState(() => _bars = s.first),
                  showSelectedIcon: false,
                ),
              ],
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in groups.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(
                          '${entry.value.last.name} · '
                          '${S.t(sourceSpeedKindLabelKey(entry.value.last.kind))}',
                        ),
                        selected: entry.key == selectedKey,
                        onSelected: (_) =>
                            setState(() => _selectedKey = entry.key),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              label: S.f('{} 共 {} 次测速，成功率 {}%', [
                records.last.name,
                stats.count,
                (stats.successRate * 100).round(),
              ]),
              child: SizedBox(
                height: 140,
                width: double.infinity,
                child: CustomPaint(
                  painter: _TrendPainter(
                    records: records,
                    bars: _bars,
                    lineColor: colors.primary,
                    failColor: colors.error,
                    gridColor: colors.outlineVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              S.f('共 {} 次 · 成功率 {}% · 最近 {} · 平均 {} · 最快 {}（红点为失败）', [
                stats.count,
                (stats.successRate * 100).round(),
                ms(stats.latestMs),
                ms(stats.averageMs),
                ms(stats.bestMs),
              ]),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            Text(
              S.f('每源最多保留 {} 次记录，超出自动删最旧的。', [kSpeedHistoryPerSource]),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
        ),
      ],
    );
  }
}

/// Latency chart: x = record order (oldest left),
/// y = ms scaled to the slowest success. Failures sit
/// on the baseline as error-colored markers; the line
/// connects successes only.
class _TrendPainter extends CustomPainter {
  const _TrendPainter({
    required this.records,
    required this.bars,
    required this.lineColor,
    required this.failColor,
    required this.gridColor,
  });

  final List<SourceSpeedRecord> records;
  final bool bars;
  final Color lineColor;
  final Color failColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (records.isEmpty || size.isEmpty) return;
    const pad = 8.0;
    final plotW = size.width - pad * 2;
    final plotH = size.height - pad * 2;
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = pad + plotH * i / 3;
      canvas.drawLine(Offset(pad, y), Offset(pad + plotW, y), grid);
    }
    final maxMs = records.fold<int>(
      1,
      (m, r) => r.ok && r.ms != null ? math.max(m, r.ms!) : m,
    );
    double xOf(int i) =>
        pad +
        (records.length == 1 ? plotW / 2 : plotW * i / (records.length - 1));
    double yOf(int ms) => pad + plotH * (1 - ms / maxMs);
    final barWidth = math.max(3.0, plotW / records.length * 0.6);
    final path = Path();
    var started = false;
    for (var i = 0; i < records.length; i++) {
      final record = records[i];
      final x = xOf(i);
      if (!record.ok || record.ms == null) {
        canvas.drawCircle(
          Offset(x, pad + plotH),
          4,
          Paint()..color = failColor,
        );
        continue;
      }
      final y = yOf(record.ms!);
      if (bars) {
        canvas.drawRect(
          Rect.fromLTRB(x - barWidth / 2, y, x + barWidth / 2, pad + plotH),
          Paint()..color = lineColor.withValues(alpha: 0.75),
        );
      } else {
        if (!started) {
          path.moveTo(x, y);
          started = true;
        } else {
          path.lineTo(x, y);
        }
        canvas.drawCircle(Offset(x, y), 3, Paint()..color = lineColor);
      }
    }
    if (!bars && started) {
      canvas.drawPath(
        path,
        Paint()
          ..color = lineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.records != records ||
      old.bars != bars ||
      old.lineColor != lineColor ||
      old.failColor != failColor;
}
