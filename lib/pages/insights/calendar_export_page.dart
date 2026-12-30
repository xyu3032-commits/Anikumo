import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/calendar/calendar_ics.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B390 (#7): 追番订阅导出 — watching (type 1) collection
/// as a weekly .ics subscription: VALARM lead time is
/// selectable, the RRULE UNTIL is estimated from the
/// total episode count (stated as an estimate), shows
/// with unknown totals carry no UNTIL (stated), and the
/// preview counts exported / skipped-no-weekday shows
/// before anything is written. Hidden (privacy space)
/// titles never enter the plan; guest mode hides the
/// page whole via [GuestGuard].
class CalendarExportPage extends StatefulWidget {
  const CalendarExportPage({super.key});

  @override
  State<CalendarExportPage> createState() => _CalendarExportPageState();
}

class _CalendarExportPageState extends State<CalendarExportPage> {
  /// VALARM lead choices in minutes; null = no reminder.
  /// All-day events start at midnight, so 1440 = the
  /// evening before in practice (previous midnight).
  static const List<int?> _leadChoices = [null, 0, 60, 720, 1440];
  int? _alarmMinutes = 720;
  bool _exporting = false;

  static String _leadLabel(int? minutes) => switch (minutes) {
    null => S.t('不提醒'),
    0 => S.t('当天提醒'),
    60 => S.t('提前 1 小时'),
    720 => S.t('提前半天'),
    _ => S.t('提前 1 天'),
  };

  SubscriptionExportPlan _plan() {
    final hidden = PrivacySpace.hiddenChecker();
    return buildSubscriptionExport(
      [
        for (final c in GStorage.collectibles.values)
          (item: c.bangumiItem, collectType: c.type),
      ],
      from: DateTime.now(),
      alarmMinutes: _alarmMinutes,
      hiddenIds: {
        for (final c in GStorage.collectibles.values)
          if (hidden('anime:${c.bangumiItem.id}')) c.bangumiItem.id,
      },
    );
  }

  Future<void> _export(SubscriptionExportPlan plan) async {
    if (_exporting || plan.events.isEmpty) return;
    setState(() => _exporting = true);
    try {
      final ics = IcsBuilder.buildCalendar(
        events: plan.events,
        dtstamp: DateTime.now(),
      );
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('导出追番订阅日历'),
        fileName: 'anikumo-subscription-calendar.ics',
        bytes: utf8.encode(ics),
      );
      if (path != null && mounted) {
        AnikumoDialog.showToast(
          message: S.f('已导出 {} 部在看番剧的订阅日历', [plan.events.length]),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('追番订阅导出'), builder: _buildGuarded);

  Widget _buildGuarded(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final plan = _plan();
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('追番订阅导出')),
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Text(
                    S.t('只导出「在看」收藏：每周放送日一条全天日程，可导入系统日历。放送数据只有星期没有时刻，不会编造具体时间。'),
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    S.t('提醒提前量'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final choice in _leadChoices)
                        ChoiceChip(
                          label: Text(_leadLabel(choice)),
                          selected: _alarmMinutes == choice,
                          onSelected: (_) =>
                              setState(() => _alarmMinutes = choice),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(
                    S.t('导出预览'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _previewRow(
                    theme,
                    S.f('在看收藏 {} 部，可导出 {} 部', [
                      plan.watchingCount,
                      plan.events.length,
                    ]),
                  ),
                  if (plan.skippedNoWeekday > 0)
                    _previewRow(
                      theme,
                      S.f('{} 部没有放送星期信息，将跳过', [
                        plan.skippedNoWeekday,
                      ]),
                    ),
                  if (plan.estimatedEndCount > 0)
                    _previewRow(
                      theme,
                      S.f('{} 部的结束周按总集数估算，实际以放送为准', [
                        plan.estimatedEndCount,
                      ]),
                    ),
                  if (plan.unknownTotalCount > 0)
                    _previewRow(
                      theme,
                      S.f('{} 部总集数未知，不设置结束日期', [
                        plan.unknownTotalCount,
                      ]),
                    ),
                  if (plan.events.isEmpty)
                    _previewRow(
                      theme,
                      S.t('没有可导出的在看番剧。先在收藏里把追的番标为「在看」。'),
                    ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: plan.events.isEmpty || _exporting
                        ? null
                        : () => _export(plan),
                    icon: _exporting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(AnikumoIcons.event_available_rounded),
                    label: Text(S.t('导出 .ics 订阅文件')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _previewRow(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(
            AnikumoIcons.check_circle_outline_rounded,
            size: 16,
            color: ImmersivePalette.muted,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
      ],
    ),
  );
}
