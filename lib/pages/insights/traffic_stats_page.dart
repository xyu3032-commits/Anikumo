import 'package:flutter/material.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/network/traffic_stats.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 304 (#12): 流量用量 — per-day bars for the
/// traffic the app's HTTP layer sees （接口/站点请求 +
/// 离线下载）, with this-month totals. Playback streaming
/// and image loading run outside that layer and are not
/// counted; the page says so instead of guessing.
class TrafficStatsPage extends StatefulWidget {
  const TrafficStatsPage({super.key});

  @override
  State<TrafficStatsPage> createState() => _TrafficStatsPageState();
}

class _TrafficStatsPageState extends State<TrafficStatsPage> {
  int _rangeDays = 7;

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('流量用量'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final buckets = TrafficStats.load();
    final now = DateTime.now();
    final days = trafficLastDays(buckets, now: now, days: _rangeDays);
    final month = trafficThisMonth(buckets, now: now);
    final week = trafficLastDays(buckets, now: now, days: 7);
    final weekTotal = week.fold<int>(0, (sum, d) => sum + d.totalBytes);
    final rangeTotal = days.fold<int>(0, (sum, d) => sum + d.totalBytes);
    final maxDay = days.fold<int>(
      0,
      (max, d) => d.totalBytes > max ? d.totalBytes : max,
    );

    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              title: Text(S.t('流量用量')),
              actions: [
                IconButton(
                  tooltip: S.t('清空统计'),
                  icon: const Icon(AnikumoIcons.delete_outline),
                  onPressed: () async {
                    await TrafficStats.clear();
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _TotalTile(
                        label: S.t('近 7 天'),
                        value: _formatBytes(weekTotal),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _TotalTile(
                        label: S.t('本月'),
                        value: _formatBytes(
                          month.apiBytes + month.downloadBytes,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _TotalTile(
                        label: S.t('本月接口与站点'),
                        value: _formatBytes(month.apiBytes),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _TotalTile(
                        label: S.t('本月离线下载'),
                        value: _formatBytes(month.downloadBytes),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Center(
                  child: SegmentedButton<int>(
                    segments: [
                      ButtonSegment(value: 7, label: Text(S.t('7 天'))),
                      ButtonSegment(value: 30, label: Text(S.t('30 天'))),
                    ],
                    selected: {_rangeDays},
                    onSelectionChanged: (selection) =>
                        setState(() => _rangeDays = selection.first),
                  ),
                ),
                const SizedBox(height: 16),
                if (rangeTotal == 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      S.t('这段时间还没有统计到流量'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  )
                else
                  SizedBox(
                    height: 140,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final day in days)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 1,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Tooltip(
                                    message:
                                        '${day.day.month}/${day.day.day} · ${_formatBytes(day.totalBytes)}',
                                    child: Container(
                                      height: maxDay == 0
                                          ? 2
                                          : 4 + 110 * day.totalBytes / maxDay,
                                      decoration: BoxDecoration(
                                        color: ImmersivePalette.accent,
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _rangeDays == 7
                                        ? '${day.day.day}'
                                        : (day.day.day == 1 || day == days.last
                                              ? '${day.day.month}/${day.day.day}'
                                              : ''),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 20),
                // B363 (#59): monthly cap + per-source ranking.
                Builder(
                  builder: (context) {
                    final capMb = readSettingOrDefault(
                      SettingsKeys.trafficMonthlyCapMb,
                    );
                    final used = month.apiBytes + month.downloadBytes;
                    final cap = trafficCapState(usedBytes: used, capMb: capMb);
                    final ranking = trafficSourceRanking(buckets, now: now);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                S.t('本月流量上限'),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            DropdownButton<int>(
                              value:
                                  const [
                                    0,
                                    500,
                                    1024,
                                    2048,
                                    5120,
                                    10240,
                                  ].contains(capMb)
                                  ? capMb
                                  : 0,
                              items: [
                                DropdownMenuItem(
                                  value: 0,
                                  child: Text(S.t('不设上限')),
                                ),
                                for (final mb in const [
                                  500,
                                  1024,
                                  2048,
                                  5120,
                                  10240,
                                ])
                                  DropdownMenuItem(
                                    value: mb,
                                    child: Text(
                                      mb >= 1024
                                          ? '${(mb / 1024).toStringAsFixed(mb % 1024 == 0 ? 0 : 1)} GB'
                                          : '$mb MB',
                                    ),
                                  ),
                              ],
                              onChanged: (value) async {
                                if (value == null) return;
                                await GStorage.putSetting(
                                  SettingsKeys.trafficMonthlyCapMb,
                                  value,
                                );
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                        if (cap.state != TrafficCapState.none) ...[
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: cap.fraction.clamp(0, 1).toDouble(),
                            color: cap.state == TrafficCapState.over
                                ? theme.colorScheme.error
                                : null,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            cap.state == TrafficCapState.over
                                ? S.t('本月流量已超过上限')
                                : cap.state == TrafficCapState.near
                                ? S.t('本月流量已用超过八成')
                                : S.f('本月已用 {}%', [
                                    (cap.fraction * 100).round(),
                                  ]),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cap.state == TrafficCapState.over
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.outline,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Text(
                          S.t('本月按来源排行'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (ranking.isEmpty)
                          Text(
                            S.t('还没有按来源的统计，之后的新流量会记在这里。'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          )
                        else
                          for (final row in ranking)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      row.source,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Text(_formatBytes(row.bytes)),
                                ],
                              ),
                            ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 20),
                Text(
                  S.t(
                    '统计的是应用内接口、站点请求与离线下载的流量（按响应大小估算）；在线播放的视频流与图片加载不经过这层，不计入。数据只存在本机。',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TotalTile extends StatelessWidget {
  const _TotalTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: ImmersivePalette.soft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
