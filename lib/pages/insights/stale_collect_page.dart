import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/collect/stale_collect.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B390 (#6): stale-collection reminders — long-unwatched
/// watching titles, suspected-finished unfinished ones
/// and long-shelved want-to-watch titles. Thresholds are
/// adjustable in local state only (not persisted yet;
/// suggested setting key `collectStaleDays`, see
/// stale_collect.dart).
class StaleCollectPage extends StatefulWidget {
  const StaleCollectPage({super.key});

  @override
  State<StaleCollectPage> createState() => _StaleCollectPageState();
}

class _StaleCollectPageState extends State<StaleCollectPage> {
  int _watchingDays = defaultStaleWatchingDays;
  int _wantedDays = defaultStaleWantedDays;

  @override
  void initState() {
    super.initState();
    try {
      _watchingDays = GStorage.getSetting(SettingsKeys.collectStaleDays)
          .clamp(5, 365);
      _wantedDays = GStorage.getSetting(SettingsKeys.collectStaleWantedDays)
          .clamp(10, 730);
    } catch (_) {
      // Defaults above stand when storage is not ready.
    }
  }

  @override
  Widget build(BuildContext context) => GuestGuard(
        title: S.t('收藏过期提醒'),
        builder: _buildGuarded,
      );

  Widget _buildGuarded(BuildContext context) {
    final report = loadStaleCollect(
      watchingDays: _watchingDays,
      wantedDays: _wantedDays,
    );
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final noteStyle = theme.textTheme.bodySmall?.copyWith(
            color: ImmersivePalette.muted,
          );
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(title: Text(S.t('收藏过期提醒'))),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Text(
                  S.t('按本机收藏与观看历史判定：久未观看指在看作品最近一次观看（无记录则按收藏时间）距今达到阈值；想看久置指想看作品最近一次观看或收藏距今达到阈值。'),
                  style: noteStyle,
                ),
                const SizedBox(height: 6),
                Text(
                  S.t('本地数据没有可靠的完结标记，「疑似已完结」是按开播日期加总集数乘以 7 天估算放送结束、再过 30 天仍未看完的推测，不代表已确认完结。'),
                  style: noteStyle,
                ),
                const SizedBox(height: 12),
                _thresholdRow(
                  label: S.f('久未观看阈值 {} 天', [_watchingDays]),
                  onStep: (d) => setState(
                    () {
                      _watchingDays =
                          (_watchingDays + d * 5).clamp(5, 365);
                      GStorage.putSetting(
                        SettingsKeys.collectStaleDays,
                        _watchingDays,
                      );
                    },
                  ),
                ),
                _thresholdRow(
                  label: S.f('想看久置阈值 {} 天', [_wantedDays]),
                  onStep: (d) => setState(
                    () {
                      _wantedDays = (_wantedDays + d * 10).clamp(10, 730);
                      GStorage.putSetting(
                        SettingsKeys.collectStaleWantedDays,
                        _wantedDays,
                      );
                    },
                  ),
                ),
                const SizedBox(height: 20),
                if (report.isEmpty)
                  _emptyState(theme)
                else ...[
                  Text(
                    S.f('共 {} 部需要留意', [report.total]),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  for (final kind in StaleCollectKind.values)
                    if (report.ofKind(kind).isNotEmpty)
                      ..._group(context, theme, kind, report.ofKind(kind)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _thresholdRow({
    required String label,
    required ValueChanged<int> onStep,
  }) {
    return Row(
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
    );
  }

  Widget _emptyState(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(top: 48),
      child: Column(
        children: [
          const Icon(
            AnikumoIcons.check_circle_rounded,
            size: 48,
            color: ImmersivePalette.accent,
          ),
          const SizedBox(height: 16),
          Text(
            S.t('没有需要提醒的收藏'),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            S.t('在看、想看的作品都很新鲜，暂时没有久置或疑似完结未看完的条目。'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: ImmersivePalette.muted,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _group(
    BuildContext context,
    ThemeData theme,
    StaleCollectKind kind,
    List<StaleCollectEntry> entries,
  ) {
    final title = switch (kind) {
      StaleCollectKind.longUnwatched => S.t('久未观看'),
      StaleCollectKind.suspectedFinished => S.t('疑似已完结未看完'),
      StaleCollectKind.longWanted => S.t('想看久置'),
    };
    return [
      const SizedBox(height: 20),
      Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            S.f('{} 部', [entries.length]),
            style: theme.textTheme.bodySmall?.copyWith(
              color: ImmersivePalette.muted,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      for (final entry in entries)
        Card(
          color: ImmersivePalette.soft,
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: Icon(
              switch (kind) {
                StaleCollectKind.longUnwatched =>
                  AnikumoIcons.history_rounded,
                StaleCollectKind.suspectedFinished =>
                  AnikumoIcons.hourglass_empty_rounded,
                StaleCollectKind.longWanted =>
                  AnikumoIcons.bookmark_outline,
              },
              color: ImmersivePalette.accent,
            ),
            title: Text(entry.title),
            subtitle: Text(_subtitle(entry)),
            trailing: const Icon(
              AnikumoIcons.arrow_forward_ios_rounded,
              size: 14,
            ),
            onTap: () => context.pushNamed(
              '/info/',
              arguments: entry.collected.bangumiItem,
            ),
          ),
        ),
    ];
  }

  String _subtitle(StaleCollectEntry entry) {
    final days = entry.daysSinceActivity;
    final watched = entry.watchedEpisodes;
    final total = entry.totalEpisodes;
    return switch (entry.kind) {
      StaleCollectKind.longUnwatched => total > 0
          ? S.f('{} 天未看 · 已看 {}/{} 集', [days, watched, total])
          : watched > 0
              ? S.f('{} 天未看 · 已看 {} 集', [days, watched])
              : S.f('{} 天未看 · 尚未开始', [days]),
      StaleCollectKind.suspectedFinished =>
        S.f('{} 天未动 · 已看 {}/{} 集', [days, watched, total]),
      StaleCollectKind.longWanted => watched > 0
          ? S.f('{} 天未动 · 已看 {} 集', [days, watched])
          : S.f('收藏 {} 天 · 尚未开始', [days]),
    };
  }
}
