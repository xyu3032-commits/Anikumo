import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/repositories/collect_repository.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/anime/catchup_plan.dart';
import 'package:anikumo/services/calendar/daily_plan.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/novel/novel_auto_update.dart';

/// B361 (#49): AI 追番管家每日计划 — today's broadcasts,
/// behind-schedule catch-ups and novel updates packed
/// into the free-time budget by local rules. No AI call
/// is required; nothing here invents an episode.
class DailyPlanPage extends StatefulWidget {
  const DailyPlanPage({super.key});

  @override
  State<DailyPlanPage> createState() => _DailyPlanPageState();
}

class _DailyPlanPageState extends State<DailyPlanPage> {
  List<DailyPlanCandidate> _candidates = const [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final candidates = <DailyPlanCandidate>[];
    try {
      final calendar = await BangumiApi.getCalendar();
      final watching = inject<ICollectRepository>().getBangumiIdsByType(
        CollectType.watching,
      );
      final today = DateTime.now().weekday - 1;
      if (today >= 0 && today < calendar.length) {
        for (final item in calendar[today]) {
          if (!watching.contains(item.id)) continue;
          candidates.add(
            DailyPlanCandidate(
              id: 'anime-${item.id}',
              kind: DailyPlanKind.anime,
              title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
              detail: S.t('今日放送'),
              minutes: 24,
              priority: 2,
            ),
          );
        }
      }
    } catch (_) {
      _failed = true;
    }
    for (final c in CatchupPlanStore.candidates()) {
      if (c.totalEpisodes > 0 && c.watchedEpisodes < c.totalEpisodes) {
        candidates.add(
          DailyPlanCandidate(
            id: 'catchup-${c.bangumiId}',
            kind: DailyPlanKind.anime,
            title: c.title,
            detail: S.f('补番，还剩 {} 集', [c.totalEpisodes - c.watchedEpisodes]),
            minutes: 24,
            priority: 1,
          ),
        );
      }
    }
    for (final line in NovelAutoUpdate.pendingUpdates()) {
      candidates.add(
        DailyPlanCandidate(
          id: 'novel-$line',
          kind: DailyPlanKind.novel,
          title: line,
          detail: S.t('小说更新'),
          minutes: 15,
        ),
      );
    }
    if (mounted) {
      setState(() {
        _candidates = candidates;
        _loading = false;
      });
    }
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('每日计划'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final done = DailyPlanStore.doneIds(now);
    final plan = buildDailyPlan(
      candidates: _candidates,
      freeMinutes: DailyPlanStore.freeMinutes(),
      doneIds: done,
    );
    return Scaffold(
      appBar: AppBar(title: Text(S.t('每日计划'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            S.f('今天有 {} 分钟空闲，计划用 {} 分钟', [plan.freeMinutes, plan.totalMinutes]),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final minutes in [30, 60, 90, 120, 180])
                ChoiceChip(
                  label: Text(S.f('{} 分钟', [minutes])),
                  selected: DailyPlanStore.freeMinutes() == minutes,
                  onSelected: (_) async {
                    await DailyPlanStore.setFreeMinutes(minutes);
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (plan.items.isEmpty)
            Text(
              _failed ? S.t('放送表加载失败，稍后再试。') : S.t('今天没有要追的更新，自由安排。'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            )
          else
            for (final item in plan.items)
              Card(
                child: CheckboxListTile(
                  value: false,
                  onChanged: (_) async {
                    await DailyPlanStore.setDone(item.id, true, now);
                    if (mounted) setState(() {});
                  },
                  title: Text(item.title),
                  subtitle: Text(
                    '${item.detail} · ${S.f('约 {} 分钟', [item.minutes])}',
                  ),
                ),
              ),
          if (done.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              S.f('今天已完成 {} 项', [done.length]),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
