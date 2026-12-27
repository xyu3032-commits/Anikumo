import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/repositories/collect_repository.dart';
import 'package:anikumo/repositories/download_repository.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/calendar/watch_calendar.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 304 (#9): 观影日历 — a month grid marking
/// followed shows' broadcast days, days actually watched
/// (local history) and download-completion days. Tapping
/// a day lists what happened; tapping an entry opens the
/// show. Empty days stay empty.
class WatchCalendarPage extends StatefulWidget {
  const WatchCalendarPage({super.key});

  @override
  State<WatchCalendarPage> createState() => _WatchCalendarPageState();
}

class _WatchCalendarPageState extends State<WatchCalendarPage> {
  late int _year;
  late int _month;
  DateTime? _selected;
  List<BroadcastSlot> _broadcasts = const [];
  final Map<int, BangumiItem> _broadcastItems = {};
  bool _broadcastFailed = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _year = now.year;
    _month = now.month;
    _selected = DateTime(now.year, now.month, now.day);
    _loadBroadcasts();
  }

  Future<void> _loadBroadcasts() async {
    try {
      final calendar = await BangumiApi.getCalendar();
      final watching = inject<ICollectRepository>().getBangumiIdsByType(
        CollectType.watching,
      );
      final slots = <BroadcastSlot>[];
      for (var i = 0; i < calendar.length && i < 7; i++) {
        for (final item in calendar[i]) {
          if (!watching.contains(item.id)) continue;
          _broadcastItems[item.id] = item;
          slots.add((
            bangumiId: item.id,
            title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
            weekday: i + 1,
          ));
        }
      }
      if (mounted) {
        setState(() {
          _broadcasts = slots;
          _broadcastFailed = calendar.isEmpty;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _broadcastFailed = true);
    }
  }

  void _shiftMonth(int delta) {
    setState(() {
      var month = _month + delta;
      var year = _year;
      while (month < 1) {
        month += 12;
        year -= 1;
      }
      while (month > 12) {
        month -= 12;
        year += 1;
      }
      _year = year;
      _month = month;
      _selected = null;
    });
  }

  Color _kindColor(WatchCalendarKind kind) => switch (kind) {
    WatchCalendarKind.broadcast => ImmersivePalette.accent,
    WatchCalendarKind.watched => const Color(0xFF9DBE9C),
    WatchCalendarKind.download => const Color(0xFF8FA8C8),
  };

  String _kindLabel(WatchCalendarKind kind) => switch (kind) {
    WatchCalendarKind.broadcast => S.t('更新'),
    WatchCalendarKind.watched => S.t('观看'),
    WatchCalendarKind.download => S.t('下载完成'),
  };

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('观影日历'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final entries = buildWatchCalendarMonth(
      year: _year,
      month: _month,
      histories: inject<IHistoryRepository>().getAllHistories(),
      downloads: inject<IDownloadRepository>().getAllRecords(),
      broadcasts: _broadcasts,
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final firstDay = DateTime(_year, _month, 1);
    final leadingBlanks = firstDay.weekday - 1;
    final daysInMonth = DateTime(_year, _month + 1, 0).day;
    final selectedEntries = _selected == null
        ? const <WatchCalendarEntry>[]
        : entries[_selected] ?? const [];

    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(title: Text(S.t('观影日历'))),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      tooltip: S.t('上个月'),
                      onPressed: () => _shiftMonth(-1),
                      icon: const Icon(AnikumoIcons.chevron_left_rounded),
                    ),
                    Text(
                      S.f('{} 年 {} 月', [_year, _month]),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      tooltip: S.t('下个月'),
                      onPressed: () => _shiftMonth(1),
                      icon: const Icon(AnikumoIcons.chevron_right_rounded),
                    ),
                  ],
                ),
                Row(
                  children: [
                    for (final label in const [
                      '周一',
                      '周二',
                      '周三',
                      '周四',
                      '周五',
                      '周六',
                      '周日',
                    ])
                      Expanded(
                        child: Center(
                          child: Text(
                            S.t(label),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                  ),
                  itemCount: leadingBlanks + daysInMonth,
                  itemBuilder: (context, index) {
                    if (index < leadingBlanks) return const SizedBox();
                    final day = DateTime(
                      _year,
                      _month,
                      index - leadingBlanks + 1,
                    );
                    final dayEntries = entries[day] ?? const [];
                    final kinds = dayEntries.map((e) => e.kind).toSet();
                    final selected = day == _selected;
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => setState(() => _selected = day),
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: selected
                              ? ImmersivePalette.accent.withValues(alpha: 0.18)
                              : null,
                          border: day == today
                              ? Border.all(color: ImmersivePalette.accent)
                              : null,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '${day.day}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: day == today
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                for (final kind in WatchCalendarKind.values)
                                  if (kinds.contains(kind))
                                    Container(
                                      width: 5,
                                      height: 5,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: _kindColor(kind),
                                      ),
                                    ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  children: [
                    for (final kind in WatchCalendarKind.values)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _kindColor(kind),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _kindLabel(kind),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                  ],
                ),
                if (_broadcastFailed) ...[
                  const SizedBox(height: 8),
                  Text(
                    S.t('放送表暂时拉不到，更新日可能不全'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (_selected != null) ...[
                  Text(
                    S.f('{} 月 {} 日', [_selected!.month, _selected!.day]),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (selectedEntries.isEmpty)
                    Text(
                      S.t('这一天没有记录'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    )
                  else
                    for (final entry in selectedEntries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _kindColor(entry.kind),
                          ),
                        ),
                        title: Text(entry.title),
                        subtitle: Text(switch (entry.kind) {
                          WatchCalendarKind.broadcast => S.t('今天更新'),
                          WatchCalendarKind.watched => S.f('看到第 {} 集', [
                            entry.detail,
                          ]),
                          WatchCalendarKind.download => S.f('下载完成：{}', [
                            entry.detail,
                          ]),
                        }),
                        trailing: entry.bangumiId > 0
                            ? const Icon(
                                AnikumoIcons.arrow_forward_ios_rounded,
                                size: 14,
                              )
                            : null,
                        onTap: entry.bangumiId > 0
                            ? () => _openShow(entry)
                            : null,
                      ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  void _openShow(WatchCalendarEntry entry) {
    // Broadcast entries carry their item from the
    // calendar fetch; watched/download entries resolve
    // through local history.
    final broadcastItem = _broadcastItems[entry.bangumiId];
    if (broadcastItem != null) {
      context.pushNamed('/info/', arguments: broadcastItem);
      return;
    }
    final histories = inject<IHistoryRepository>().getAllHistories();
    for (final history in histories) {
      if (history.bangumiItem.id == entry.bangumiId) {
        context.pushNamed('/info/', arguments: history.bangumiItem);
        return;
      }
    }
  }
}
