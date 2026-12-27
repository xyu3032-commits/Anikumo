import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/anime/catchup_plan.dart';
import 'package:anikumo/services/calendar/calendar_ics.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';

/// B355 (#28): 完结撒花 + 补番计划 — finished works get
/// a celebration card; works still behind get a
/// per-day catch-up schedule exportable as .ics.
class CatchupPlanPage extends StatefulWidget {
  const CatchupPlanPage({super.key});

  @override
  State<CatchupPlanPage> createState() => _CatchupPlanPageState();
}

class _CatchupPlanPageState extends State<CatchupPlanPage> {
  List<CatchupCandidate> _candidates = const [];
  List<CatchupPlan> _plans = const [];
  Set<int> _celebrated = {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _candidates = CatchupPlanStore.candidates();
    _plans = CatchupPlanStore.plans();
    _celebrated = CatchupPlanStore.celebratedIds();
  }

  String _dateLabel(DateTime date) => '${date.month}月${date.day}日';

  Future<void> _makePlan(CatchupCandidate candidate) async {
    var perDay = 2;
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(S.f('补番计划：《{}》', [candidate.title])),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                S.f('还剩 {} 集（已看 {}/{}）', [
                  candidate.remaining,
                  candidate.watchedEpisodes,
                  candidate.totalEpisodes,
                ]),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final n in [1, 2, 3, 4, 6])
                    ChoiceChip(
                      label: Text(S.f('每天 {} 集', [n])),
                      selected: perDay == n,
                      onSelected: (_) => setLocal(() => perDay = n),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(perDay),
              child: Text(S.t('生成计划')),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final now = DateTime.now();
    await CatchupPlanStore.savePlan(
      CatchupPlan(
        bangumiId: candidate.bangumiId,
        title: candidate.title,
        perDay: picked,
        startDateMs: DateTime(
          now.year,
          now.month,
          now.day,
        ).millisecondsSinceEpoch,
        watchedAtStart: candidate.watchedEpisodes,
        totalEpisodes: candidate.totalEpisodes,
      ),
    );
    if (mounted) setState(_reload);
  }

  Future<void> _export(CatchupPlan plan) async {
    try {
      final file = await CatchupPlanStore.exportIcsFile(plan);
      await Clipboard.setData(
        ClipboardData(
          text: IcsBuilder.buildCalendar(
            events: catchupIcsEvents(plan),
            dtstamp: DateTime.now(),
          ),
        ),
      );
      AnikumoDialog.showToast(message: S.f('日历文件已保存到 {}，内容也已复制', [file.path]));
    } catch (_) {
      AnikumoDialog.showToast(message: S.t('导出失败，请稍后重试'));
    }
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('补番计划'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    final finished = [
      for (final c in _candidates)
        if (c.finished && c.totalEpisodes > 0) c,
    ];
    final behind = [
      for (final c in _candidates)
        if (c.needsCatchup) c,
    ];
    final unknown = [
      for (final c in _candidates)
        if (c.totalEpisodes <= 0 && c.collectType != 4) c,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(S.t('补番计划'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (finished.isNotEmpty) ...[
            Text(
              S.t('完结撒花'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            for (final c in finished)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.celebration_rounded),
                  title: Text(S.f('《{}》完结啦', [c.title])),
                  subtitle: Text(
                    _celebrated.contains(c.bangumiId)
                        ? S.f('共 {} 集，已庆祝过', [c.totalEpisodes])
                        : S.f('共 {} 集，撒花庆祝一下', [c.totalEpisodes]),
                  ),
                  trailing: _celebrated.contains(c.bangumiId)
                      ? const Icon(Icons.check_rounded)
                      : FilledButton(
                          onPressed: () async {
                            await CatchupPlanStore.markCelebrated(c.bangumiId);
                            if (mounted) setState(_reload);
                          },
                          child: Text(S.t('撒花')),
                        ),
                ),
              ),
            const SizedBox(height: 16),
          ],
          Text(
            S.t('待补番'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          if (behind.isEmpty)
            Text(
              S.t('没有落后的追番，进度都跟上了。'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            )
          else
            for (final c in behind)
              ListTile(
                title: Text(c.title),
                subtitle: Text(
                  S.f('已看 {}/{}，还剩 {} 集', [
                    c.watchedEpisodes,
                    c.totalEpisodes,
                    c.remaining,
                  ]),
                ),
                trailing: FilledButton.tonal(
                  onPressed: () => _makePlan(c),
                  child: Text(S.t('排计划')),
                ),
              ),
          if (_plans.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              S.t('我的补番计划'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            for (final plan in _plans)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        S.f('《{}》每天 {} 集', [plan.title, plan.perDay]),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        plan.schedule.isEmpty
                            ? S.t('计划已完成')
                            : S.f('{} 开始，{} 补完，共 {} 天', [
                                _dateLabel(plan.schedule.first.date),
                                _dateLabel(plan.schedule.last.date),
                                plan.schedule.length,
                              ]),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () => _export(plan),
                            icon: const Icon(Icons.calendar_month_rounded),
                            label: Text(S.t('导出日历')),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () async {
                              await CatchupPlanStore.removePlan(plan.bangumiId);
                              if (mounted) setState(_reload);
                            },
                            child: Text(S.t('删除计划')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
          if (unknown.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              S.f('另有 {} 部总集数未知，无法排期（资料补全后自动出现）。', [unknown.length]),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
