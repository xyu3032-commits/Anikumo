import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/stats/watch_goal.dart';
import 'package:anikumo/services/stats/watch_goal_weekly.dart';

/// B385 (#32): daily watch goal + pomodoro. Goal from
/// local history (approximation, disclosed on page);
/// timer runs only while the page is open (no
/// background timer/notification — disclosed). Goal
/// reached: banner here + one toast per day.
class WatchGoalPage extends StatefulWidget {
  const WatchGoalPage({super.key});

  @override
  State<WatchGoalPage> createState() => _WatchGoalPageState();
}

class _WatchGoalPageState extends State<WatchGoalPage> {
  Timer? _timer;
  PomodoroPhase _phase = PomodoroPhase.focus;
  int _remaining = 0;
  bool _running = false;
  int _cycles = 0;
  WatchGoalProgress? _progress;

  int get _focus => WatchGoalStore.focusMinutes;
  int get _rest => WatchGoalStore.breakMinutes;
  int get _phaseSeconds =>
      pomodoroPhaseSeconds(_phase, focusMinutes: _focus, breakMinutes: _rest);

  @override
  void initState() {
    super.initState();
    _remaining = _phaseSeconds;
    _cycles = WatchGoalStore.cyclesToday();
    _refreshProgress(announce: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _refreshProgress({bool announce = false}) {
    final progress = WatchGoalProgress(
      today: computeTodayWatch(inject<IHistoryRepository>().getAllHistories()),
      goalMinutes: WatchGoalStore.goalMinutes,
      goalEpisodes: WatchGoalStore.goalEpisodes,
    );
    if (mounted) setState(() => _progress = progress);
    if (announce && progress.reached && WatchGoalStore.reachedToastDue()) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        AnikumoDialog.showToast(message: S.t('今日观看目标已达成，辛苦了！'));
        await WatchGoalStore.markReachedToastShown();
      });
    }
  }

  void _toggleTimer() {
    _timer?.cancel();
    if (_running) {
      setState(() => _running = false);
      return;
    }
    setState(() => _running = true);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_remaining > 1) {
        setState(() => _remaining -= 1);
      } else {
        unawaited(_advancePhase());
      }
    });
  }

  Future<void> _advancePhase() async {
    final ending = _phase;
    if (pomodoroCompletesCycle(ending)) {
      _cycles = await WatchGoalStore.addCycle();
    }
    if (!mounted) return;
    setState(() {
      _phase = nextPomodoroPhase(ending);
      _remaining = _phaseSeconds;
    });
    AnikumoDialog.showToast(
      message: ending == PomodoroPhase.focus
          ? S.f('专注完成，休息 {} 分钟吧', [_rest])
          : S.t('休息结束，开始下一轮专注'),
    );
    _refreshProgress(announce: true);
  }

  void _resetTimer() {
    _timer?.cancel();
    setState(() {
      _running = false;
      _phase = PomodoroPhase.focus;
      _remaining = _phaseSeconds;
    });
  }

  Future<void> _stepGoal({int? minutes, int? episodes}) async {
    await WatchGoalStore.saveGoal(minutes: minutes, episodes: episodes);
    _refreshProgress(announce: true);
  }

  Future<void> _stepPomodoro({int? focus, int? rest}) async {
    await WatchGoalStore.savePomodoro(focus: focus, rest: rest);
    if (!_running) {
      _resetTimer();
    } else if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('观看目标与番茄钟'), builder: _buildGuarded);

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final progress = _progress;
    final noteStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return SettingsDetailScaffold(
      title: Text(S.t('观看目标与番茄钟')),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                if (progress != null && progress.reached) ...[
                  Card(
                    color: colors.tertiaryContainer,
                    child: ListTile(
                      leading: Icon(
                        AnikumoIcons.check_circle_rounded,
                        color: colors.onTertiaryContainer,
                      ),
                      title: Text(S.t('今日观看目标已达成，辛苦了！')),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Text(S.t('每日观看目标'), style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  S.t('按本机观看历史估算：今天碰过的集数与播放进度分钟数，不是实际观看墙钟时间。目标设为 0 表示关闭该项。'),
                  style: noteStyle,
                ),
                const SizedBox(height: 12),
                if (progress != null) ...[
                  _stepperRow(
                    label: S.f('今日 {} 分钟 / 目标 {} 分钟', [
                      progress.today.minutes,
                      progress.goalMinutes,
                    ]),
                    fraction: progress.minutesEnabled
                        ? progress.minutesFraction
                        : null,
                    onStep: (d) => unawaited(
                      _stepGoal(
                        minutes: (progress.goalMinutes + d * 15).clamp(0, 600),
                      ),
                    ),
                  ),
                  _stepperRow(
                    label: S.f('今日 {} 集 / 目标 {} 集', [
                      progress.today.episodes,
                      progress.goalEpisodes,
                    ]),
                    fraction: progress.episodesEnabled
                        ? progress.episodesFraction
                        : null,
                    onStep: (d) => unawaited(
                      _stepGoal(
                        episodes: (progress.goalEpisodes + d).clamp(0, 50),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(S.t('观看目标周报推送')),
                  subtitle: Text(
                    S.t('每周首次打开应用时推送近 7 天目标达成情况；访客模式下不推送。'),
                    style: noteStyle,
                  ),
                  value: WatchGoalWeeklyReport.enabled,
                  onChanged: (value) async {
                    await WatchGoalWeeklyReport.setEnabled(value);
                    if (mounted) setState(() {});
                  },
                ),
                const SizedBox(height: 24),
                Text(S.t('番茄钟'), style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  S.t('专注与休息自动循环；计时只在本页打开时运行，离开页面会停止，也不会发系统通知。'),
                  style: noteStyle,
                ),
                const SizedBox(height: 16),
                Center(
                  child: Column(
                    children: [
                      Text(
                        _phase == PomodoroPhase.focus ? S.t('专注中') : S.t('休息中'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.primary,
                        ),
                      ),
                      Text(
                        pomodoroClockLabel(_remaining),
                        style: theme.textTheme.displayLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(S.f('今日已完成 {} 个番茄', [_cycles])),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        children: [
                          FilledButton.icon(
                            onPressed: _toggleTimer,
                            icon: Icon(
                              _running
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                            ),
                            label: Text(_running ? S.t('暂停') : S.t('开始')),
                          ),
                          OutlinedButton(
                            onPressed: _resetTimer,
                            child: Text(S.t('重置')),
                          ),
                          OutlinedButton(
                            onPressed: () => unawaited(_advancePhase()),
                            child: Text(S.t('跳过本段')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _stepperRow(
                  label: S.f('专注 {} 分钟', [_focus]),
                  onStep: (d) =>
                      unawaited(_stepPomodoro(focus: _focus + d * 5)),
                ),
                _stepperRow(
                  label: S.f('休息 {} 分钟', [_rest]),
                  onStep: (d) => unawaited(_stepPomodoro(rest: _rest + d)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Label + steppers; progress bar on goal rows only.
  Widget _stepperRow({
    required String label,
    required ValueChanged<int> onStep,
    double? fraction,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label)),
              IconButton(
                tooltip: S.t('减少'),
                onPressed: () => onStep(-1),
                icon: const Icon(Icons.remove_rounded),
              ),
              IconButton(
                tooltip: S.t('增加'),
                onPressed: () => onStep(1),
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          if (fraction != null) LinearProgressIndicator(value: fraction),
        ],
      ),
    );
  }
}
