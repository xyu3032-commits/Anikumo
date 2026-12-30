import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/glass/glass_surface.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/stats/report_stats.dart';
import 'package:anikumo/services/stats/watch_stats.dart';
import 'package:anikumo/services/stats/watch_challenge.dart';
import 'package:anikumo/services/stats/weekly_report.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/services/novel/novel_stats.dart';
import 'package:anikumo/pages/discover/weekly_report_card.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/discover/report_share_card.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';

const _weekdayNames = ['', '周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const _goalOptions = [3, 5, 7, 10, 15, 20, 30];

/// 观看报告： the current month's viewing — episodes, minutes,
/// active days, favourite tags, busiest weekday — plus the weekly
/// goal progress and a 12-week activity heatmap.
class ReportPage extends StatefulWidget {
  const ReportPage({super.key});

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  late int _year;
  late int _month;

  /// Batch 273 (#9): month report vs year report.
  bool _yearMode = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _year = now.year;
    _month = now.month;
  }

  void _shiftMonth(int delta) {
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
    final clamped = clampReportMonth(year, month);
    if (clamped.year == _year && clamped.month == _month) return;
    setState(() {
      _month = clamped.month;
      _year = clamped.year;
    });
  }

  Future<void> _editGoal(int currentGoal, int weekEpisodes) async {
    final picked = await AnikumoDialog.show<int>(
      immersive: true,
      builder: (dialogContext) => SimpleDialog(
        title: Text(S.t('每周观看目标')),
        children: [
          for (final option in _goalOptions)
            SimpleDialogOption(
              onPressed: () => AnikumoDialog.dismiss(
                context: dialogContext,
                popWith: option,
              ),
              child: Text(S.f('每周 {} 集', [option])),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await GStorage.putSetting(SettingsKeys.weeklyGoalEpisodes, picked);
    if (mounted) setState(() {});
  }

  /// Batch 311 (#11): weekly minutes goal (0 = unset).
  Future<void> _editMinutesGoal(int current) async {
    const options = [0, 120, 300, 600, 900, 1500];
    final picked = await AnikumoDialog.show<int>(
      immersive: true,
      builder: (dialogContext) => SimpleDialog(
        title: Text(S.t('每周时长目标')),
        children: [
          for (final option in options)
            SimpleDialogOption(
              onPressed: () => AnikumoDialog.dismiss(
                context: dialogContext,
                popWith: option,
              ),
              child: Text(
                option == 0 ? S.t('不设时长目标') : S.f('每周 {} 分钟', [option]),
              ),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await GStorage.putSetting(SettingsKeys.weeklyGoalMinutes, picked);
    if (mounted) setState(() {});
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('观看报告'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    final histories = inject<IHistoryRepository>().getAllHistories();
    final report = computeMonthlyReport(histories, year: _year, month: _month);
    // Batch 286 (#2): the year report only offers years
    // that actually have viewing data — stepping moves
    // within that set and an out-of-set selection clamps
    // to the nearest data year.
    final dataYears = reportYearsWithData(histories);
    var displayYear = _year;
    if (_yearMode && dataYears.isNotEmpty && !dataYears.contains(_year)) {
      displayYear = dataYears.lastWhere(
        (year) => year <= _year,
        orElse: () => dataYears.first,
      );
    }
    int? yearStep(int delta) {
      final index = dataYears.indexOf(displayYear);
      if (index < 0) return null;
      final next = index + delta;
      if (next < 0 || next >= dataYears.length) return null;
      return dataYears[next];
    }

    final yearReport = _yearMode
        ? computeYearlyReport(histories, year: displayYear)
        : YearlyReport.empty;
    final maxMonthlyMinutes = yearReport.monthlyMinutes.fold<int>(
      0,
      (a, b) => a > b ? a : b,
    );
    // Unified numbers for the shared tiles below.
    final periodEpisodes = _yearMode ? yearReport.episodes : report.episodes;
    final periodMinutes = _yearMode ? yearReport.minutes : report.minutes;
    final periodDays = _yearMode ? yearReport.activeDays : report.activeDays;
    final periodTags = _yearMode ? yearReport.topTags : report.topTags;
    final stats = computeWatchStats(histories);
    final weekEpisodes = stats.last7DaysEpisodes.fold<int>(
      0,
      (sum, count) => sum + count,
    );
    final goal = GStorage.getSetting(SettingsKeys.weeklyGoalEpisodes);
    // Batch 311 (#11): weekly challenge — episode + minutes
    // goals, streak, once-a-week completion notification.
    final challenge = computeWatchChallenge(
      histories,
      now: DateTime.now(),
      episodeGoal: goal,
      minutesGoal: readSettingOrDefault(SettingsKeys.weeklyGoalMinutes),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      maybeNotifyChallengeAchieved(challenge);
    });
    final heatmap = dailyEpisodeCounts(histories, today: DateTime.now());
    // Batch 304 (#22): weekly report card data.
    final weekly = computeWeeklyReport(
      histories,
      now: DateTime.now(),
      mangaSecondsByDay: MangaStatsStore.load().secondsByDay,
      novelSecondsByDay: NovelStatsStore.load().secondsByDay,
    );
    final maxHeat = heatmap.values.fold<int>(0, (a, b) => a > b ? a : b);

    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('观看报告')),
        actions: [
          // Batch 276 (#59): share card for this period.
          IconButton(
            tooltip: S.t('分享卡'),
            icon: const Icon(AnikumoIcons.ios_share_rounded),
            onPressed: () => showReportShareCard(
              context,
              periodLabel: _yearMode
                  ? S.f('{} 年观看报告', [displayYear])
                  : S.f('{} 年 {} 月观看报告', [_year, _month]),
              episodes: periodEpisodes,
              minutes: periodMinutes,
              activeDays: periodDays,
              topTags: [for (final tag in periodTags) tag.name],
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          StyleString.pagePadding,
          8,
          StyleString.pagePadding,
          StyleString.sectionSpace,
        ),
        children: [
          Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(S.t('月报'))),
                  ButtonSegment(value: true, label: Text(S.t('年报'))),
                ],
                selected: {_yearMode},
                onSelectionChanged: (selection) =>
                    setState(() => _yearMode = selection.first),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: S.t(_yearMode ? '上一年' : '上个月'),
                onPressed: _yearMode
                    ? (yearStep(-1) == null
                          ? null
                          : () => setState(() => _year = yearStep(-1)!))
                    : () => _shiftMonth(-1),
                icon: const Icon(AnikumoIcons.chevron_left_rounded),
              ),
              Text(
                _yearMode
                    ? S.f('{} 年', [displayYear])
                    : S.f('{} 年 {} 月', [_year, _month]),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              IconButton(
                tooltip: S.t(_yearMode ? '下一年' : '下个月'),
                onPressed: _yearMode
                    ? (yearStep(1) == null
                          ? null
                          : () => setState(() => _year = yearStep(1)!))
                    : (isCurrentReportMonth(_year, _month)
                          ? null
                          : () => _shiftMonth(1)),
                icon: const Icon(AnikumoIcons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: GlassSurface(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  child: _StatTile(
                    label: _yearMode ? S.t('本年集数') : S.t('本月集数'),
                    value: '$periodEpisodes',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassSurface(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  child: _StatTile(
                    label: _yearMode ? S.t('本年时长') : S.t('本月时长'),
                    value: periodMinutes >= 60
                        ? S.f('{} 小时', [
                            (periodMinutes / 60).toStringAsFixed(1),
                          ])
                        : S.f('{} 分钟', [periodMinutes]),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassSurface(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  child: _StatTile(label: S.t('活跃天数'), value: '$periodDays'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GlassSurface(
            onTap: () => _editGoal(goal, weekEpisodes),
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                // Batch 311 (#11): progress ring + streak.
                SizedBox(
                  width: 64,
                  height: 64,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: challenge.episodeProgress,
                        strokeWidth: 6,
                        backgroundColor:
                            theme.colorScheme.surfaceContainerHighest,
                      ),
                      Center(
                        child: Text(
                          '${(challenge.episodeProgress * 100).round()}%',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            AnikumoIcons.flag_rounded,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              S.f('本周目标：{} / {} 集', [challenge.episodes, goal]),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            challenge.achieved ? S.t('已达成') : S.t('点此修改'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        challenge.minutesGoal > 0
                            ? S.f('时长 {} / {} 分钟', [
                                challenge.minutes,
                                challenge.minutesGoal,
                              ])
                            : S.f('本周已看 {} 分钟（未设时长目标）', [challenge.minutes]),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            AnikumoIcons.local_fire_department_rounded,
                            size: 16,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            challenge.streakDays > 0
                                ? S.f('连续打卡 {} 天', [challenge.streakDays])
                                : S.t('今天看一集开始打卡'),
                            style: theme.textTheme.bodySmall,
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () =>
                                _editMinutesGoal(challenge.minutesGoal),
                            child: Text(S.t('时长目标')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          WeeklyReportCard(report: weekly),
          if (_yearMode && yearReport.episodes > 0) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: GlassSurface(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    child: _StatTile(
                      label: S.t('追番部数'),
                      value: '${yearReport.titles}',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GlassSurface(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    child: _StatTile(
                      label: S.t('最忙的月份'),
                      value: yearReport.busiestMonth > 0
                          ? S.f('{} 月', [yearReport.busiestMonth])
                          : '—',
                    ),
                  ),
                ),
              ],
            ),
            // Batch 286 (#2): favourite title of the year.
            if (yearReport.topTitleName.isNotEmpty) ...[
              const SizedBox(height: 10),
              GlassSurface(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: _StatTile(
                  label: S.t('最爱作品'),
                  value: yearReport.topTitleName,
                ),
              ),
            ],
            // Batch 286 (#2): the year's monthly curve.
            const SizedBox(height: 12),
            GlassSurface(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    S.t('月度趋势'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (var month = 1; month <= 12; month++) ...[
                    Row(
                      children: [
                        SizedBox(
                          width: 40,
                          child: Text(
                            S.f('{} 月', [month]),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: maxMonthlyMinutes == 0
                                ? 0
                                : yearReport.monthlyMinutes[month - 1] /
                                      maxMonthlyMinutes,
                            minHeight: 6,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 76,
                          child: Text(
                            yearReport.monthlyMinutes[month - 1] >= 60
                                ? S.f('{} 小时', [
                                    (yearReport.monthlyMinutes[month - 1] / 60)
                                        .toStringAsFixed(1),
                                  ])
                                : S.f('{} 分钟', [
                                    yearReport.monthlyMinutes[month - 1],
                                  ]),
                            textAlign: TextAlign.end,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                    if (month < 12) const SizedBox(height: 6),
                  ],
                ],
              ),
            ),
          ],
          if (periodTags.isNotEmpty) ...[
            const SizedBox(height: 12),
            GlassSurface(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _yearMode ? S.t('本年最常看的类型') : S.t('本月最常看的类型'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final tag in periodTags)
                        Chip(
                          label: Text('${tag.name} · ${tag.count}'),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  if (!_yearMode && report.busiestWeekday > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      S.f('最爱在{}看番', [
                        S.t(_weekdayNames[report.busiestWeekday]),
                      ]),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(
            S.t('近 12 周观看热力'),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 12,
              mainAxisSpacing: 3,
              crossAxisSpacing: 3,
            ),
            itemCount: heatmap.length,
            itemBuilder: (context, index) {
              final count = heatmap.values.elementAt(index);
              final intensity = maxHeat == 0
                  ? 0.0
                  : (count / maxHeat).clamp(0.0, 1.0);
              return Container(
                decoration: BoxDecoration(
                  color: count == 0
                      ? theme.colorScheme.surfaceContainerHighest
                      : theme.colorScheme.primary.withValues(
                          alpha: 0.25 + 0.75 * intensity,
                        ),
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            },
          ),
          const SizedBox(height: 6),
          Text(
            S.t('颜色越深，那天看得越多'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
      ],
    );
  }
}
