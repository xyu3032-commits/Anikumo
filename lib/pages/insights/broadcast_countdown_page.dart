import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/repositories/collect_repository.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/calendar/broadcast_countdown.dart';
import 'package:anikumo/services/calendar/watch_calendar.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 333 (#30): 放送倒计时 — in-app countdown cards for
/// followed shows' next broadcast day, with a selectable
/// subset persisted locally. The desktop home-screen
/// widget keeps showing 今日放送 (existing publisher); this
/// page is the countdown surface and says so.
class BroadcastCountdownPage extends StatefulWidget {
  const BroadcastCountdownPage({super.key});

  @override
  State<BroadcastCountdownPage> createState() => _BroadcastCountdownPageState();
}

class _BroadcastCountdownPageState extends State<BroadcastCountdownPage> {
  List<BroadcastSlot> _slots = const [];
  Set<int> _selected = {};
  bool _loading = true;
  bool _failed = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    try {
      _selected = parseCountdownSelection(
        GStorage.getSetting(SettingsKeys.countdownWidgetIds),
      );
    } catch (_) {
      _selected = {};
    }
    _load();
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final calendar = await BangumiApi.getCalendar();
      final watching = inject<ICollectRepository>().getBangumiIdsByType(
        CollectType.watching,
      );
      final slots = <BroadcastSlot>[];
      for (var i = 0; i < calendar.length && i < 7; i++) {
        for (final item in calendar[i]) {
          if (!watching.contains(item.id)) continue;
          slots.add((
            bangumiId: item.id,
            title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
            weekday: i + 1,
          ));
        }
      }
      if (mounted) {
        setState(() {
          _slots = slots;
          _loading = false;
          _failed = calendar.isEmpty;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _toggle(int id) async {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
    try {
      await GStorage.putSetting(
        SettingsKeys.countdownWidgetIds,
        encodeCountdownSelection(_selected),
      );
    } catch (_) {}
  }

  String _label(CountdownEntry entry, DateTime now) {
    final (days, isToday) = countdownDayLabel(entry, now);
    if (isToday) return S.t('今天放送');
    if (days == 1) return S.t('明天放送');
    return S.f('还有 {} 天', [days]);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final entries = buildCountdowns(
      slots: _slots,
      now: now,
      selectedIds: _selected,
    );
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: ImmersivePalette.ink,
          title: Text(S.t('放送倒计时')),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Text(
                    S.t('桌面小部件显示今日放送；这里按放送日倒计时，点选要展示的番（不选则全部展示）'),
                    style: const TextStyle(
                      color: ImmersivePalette.muted,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_failed)
                    Text(
                      S.t('放送数据加载失败，请检查网络后重试'),
                      style: const TextStyle(color: ImmersivePalette.muted),
                    )
                  else if (_slots.isEmpty)
                    Text(
                      S.t('暂无在追的放送番剧'),
                      style: const TextStyle(color: ImmersivePalette.muted),
                    )
                  else ...[
                    for (final entry in entries)
                      Card(
                        color: ImmersivePalette.soft,
                        child: ListTile(
                          title: Text(
                            entry.title,
                            style: const TextStyle(color: ImmersivePalette.ink),
                          ),
                          subtitle: Text(
                            S.f('{}月{}日放送', [
                              entry.nextAir.month,
                              entry.nextAir.day,
                            ]),
                            style: const TextStyle(
                              color: ImmersivePalette.muted,
                            ),
                          ),
                          trailing: Text(
                            _label(entry, now),
                            style: const TextStyle(
                              color: ImmersivePalette.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 20),
                    Text(
                      S.t('选择展示的番'),
                      style: const TextStyle(
                        color: ImmersivePalette.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    for (final slot in _slots)
                      CheckboxListTile(
                        value: _selected.contains(slot.bangumiId),
                        onChanged: (_) => _toggle(slot.bangumiId),
                        title: Text(
                          slot.title,
                          style: const TextStyle(color: ImmersivePalette.ink),
                        ),
                        activeColor: ImmersivePalette.accent,
                        contentPadding: EdgeInsets.zero,
                      ),
                  ],
                ],
              ),
      ),
    );
  }
}
