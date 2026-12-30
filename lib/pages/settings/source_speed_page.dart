import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/film_prefs.dart';
import 'package:anikumo/services/liuguang/film_probes.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/pages/settings/source_speed_trend.dart';
import 'package:anikumo/services/plugin/rule_health_check.dart';
import 'package:anikumo/services/plugin/source_speed_history.dart';
import 'package:anikumo/services/plugin/source_speed_rank.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B338 (#39): source speed ranking — installed rule
/// sources (B321 probe) and film sources (existing speed
/// probe) in one ranked list: response time, success rate,
/// slow/failed marking, cached results across restarts.
/// Marking only; nothing is deleted or disabled here.
class SourceSpeedPage extends StatefulWidget {
  const SourceSpeedPage({super.key});

  @override
  State<SourceSpeedPage> createState() => _SourceSpeedPageState();
}

class _SourceSpeedPageState extends State<SourceSpeedPage> {
  bool _running = false;

  /// B376: cooperative cancel — checked between the
  /// rule-source phase and the film-source phase, and
  /// before results are saved. In-flight probes finish
  /// in the background; their results are discarded.
  bool _cancelRequested = false;
  int _done = 0;
  int _total = 0;
  List<SourceSpeedEntry> _entries = const [];

  /// B385 (#33): archived runs for the trend chart.
  List<SourceSpeedRecord> _history = const [];

  @override
  void initState() {
    super.initState();
    _entries = rankSourceSpeeds(_collect());
    _history = SourceSpeedHistoryStore.load();
  }

  /// Current sources merged with cached probe history.
  /// Film entries also fold in the shared speed table and
  /// availability history so earlier probes count.
  List<SourceSpeedEntry> _collect() {
    final cache = {
      for (final e in decodeSourceSpeedCache(
        readSettingOrDefault(SettingsKeys.sourceSpeedRankJson),
      ))
        e.cacheKey: e,
    };
    final entries = <SourceSpeedEntry>[];
    for (final plugin in inject<PluginsController>().pluginList) {
      final key = '${SourceSpeedKind.rule.name}:${plugin.name}';
      entries.add(
        cache[key]?.copyWith(name: plugin.name) ??
            SourceSpeedEntry(
              kind: SourceSpeedKind.rule,
              id: plugin.name,
              name: plugin.name,
            ),
      );
    }
    final service = VideoEngineService.instance;
    service.loadRegistry();
    for (final source in service.sources) {
      final key = '${SourceSpeedKind.film.name}:${source.id}';
      var entry =
          cache[key]?.copyWith(name: source.name) ??
          SourceSpeedEntry(
            kind: SourceSpeedKind.film,
            id: source.id,
            name: source.name,
          );
      if (!entry.measured) {
        final record = FilmSourceSpeeds.recordOf(source.id);
        final history = FilmSourceHistory.of(source.id);
        if (record != null || history.isNotEmpty) {
          entry = entry.copyWith(
            ms: record != null && record.ms >= 0 ? record.ms : null,
            clearMs: record == null || record.ms < 0,
            attempts: history.isEmpty ? 1 : history.length,
            successes: history.where((r) => r.ok).length,
            atMs: record?.at.millisecondsSinceEpoch ?? 0,
          );
        }
      }
      entries.add(entry);
    }
    return entries;
  }

  Future<void> _runAll() async {
    if (_running) return;
    final plugins = inject<PluginsController>().pluginList.toList();
    final service = VideoEngineService.instance;
    service.loadRegistry();
    final film = service.sources.where((s) => s.enabled).toList();
    setState(() {
      _running = true;
      _cancelRequested = false;
      _done = 0;
      _total = plugins.length + film.length;
    });
    try {
      final byKey = {for (final e in _collect()) e.cacheKey: e};
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      // B385 (#33): this run's archive rows; only saved
      // on the success path below (cancel records none).
      final runRecords = <SourceSpeedRecord>[];
      final ruleResults = await RuleSourceHealthService.probeAll(plugins);
      if (_cancelRequested) return;
      for (final r in ruleResults) {
        runRecords.add(
          SourceSpeedRecord(
            atMs: nowMs,
            kind: SourceSpeedKind.rule,
            id: r.pluginName,
            name: r.pluginName,
            ok: !r.isFailed,
            ms: r.isFailed ? null : r.latencyMs,
          ),
        );
        final key = '${SourceSpeedKind.rule.name}:${r.pluginName}';
        byKey[key] = mergeProbeOutcome(
          byKey[key],
          kind: SourceSpeedKind.rule,
          id: r.pluginName,
          name: r.pluginName,
          ok: !r.isFailed,
          ms: r.isFailed ? null : r.latencyMs,
          atMs: nowMs,
        );
      }
      if (mounted) setState(() => _done = plugins.length);
      await probeAllFilmSourceSpeeds(
        film,
        onProgress: (done, _) {
          if (mounted) setState(() => _done = plugins.length + done);
        },
      );
      if (_cancelRequested) return;
      for (final source in film) {
        final record = FilmSourceSpeeds.recordOf(source.id);
        final ok = record != null && record.ms >= 0;
        runRecords.add(
          SourceSpeedRecord(
            atMs: nowMs,
            kind: SourceSpeedKind.film,
            id: source.id,
            name: source.name,
            ok: ok,
            ms: ok ? record.ms : null,
          ),
        );
        final key = '${SourceSpeedKind.film.name}:${source.id}';
        byKey[key] = mergeProbeOutcome(
          byKey[key],
          kind: SourceSpeedKind.film,
          id: source.id,
          name: source.name,
          ok: ok,
          ms: ok ? record.ms : null,
          atMs: nowMs,
        );
      }
      final ranked = rankSourceSpeeds(byKey.values.toList());
      await GStorage.putSetting(
        SettingsKeys.sourceSpeedRankJson,
        encodeSourceSpeedCache(ranked),
      );
      final history = await SourceSpeedHistoryStore.append(runRecords);
      if (!mounted) return;
      setState(() {
        _entries = ranked;
        _history = history;
      });
    } finally {
      // B376: running/cancel always reset — an error in
      // a probe used to leave the page stuck on 测速中.
      if (mounted) {
        setState(() {
          _running = false;
          _cancelRequested = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SettingsDetailScaffold(
      title: Text(S.t('源站测速排行')),
      actions: [
        IconButton(
          tooltip: S.t('一键测速'),
          onPressed: _running ? null : () => unawaited(_runAll()),
          icon: const Icon(AnikumoIcons.speed_rounded),
        ),
        const SizedBox(width: 8),
      ],
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: _entries.isEmpty && _history.isEmpty
                ? GeneralEmptyState(
                    icon: AnikumoIcons.speed_rounded,
                    title: S.t('还没有可测速的源'),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      Text(
                        S.t('规则源与影视源一起测速排行，只标记较慢与失效，不会自动删除或停用任何源。'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _running ? null : () => unawaited(_runAll()),
                        icon: _running
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(AnikumoIcons.speed_rounded),
                        label: Text(
                          _running
                              ? S.f('测速中 {}/{}', [_done, _total])
                              : S.t('一键测速'),
                        ),
                      ),
                      if (_running) ...[
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          value: _total == 0 ? null : _done / _total,
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _cancelRequested
                                ? null
                                : () => setState(() => _cancelRequested = true),
                            child: Text(
                              _cancelRequested ? S.t('正在取消…') : S.t('取消测速'),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      SourceSpeedTrendSection(records: _history),
                      for (var i = 0; i < _entries.length; i++)
                        _row(context, i + 1, _entries[i]),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int rank, SourceSpeedEntry entry) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = S.t(sourceSpeedStatusLabelKey(entry));
    final msText = entry.ms == null ? '—' : '${entry.ms} ms';
    final rate = entry.successRate;
    final rateText = rate == null
        ? S.t('未测速')
        : S.f('成功率 {}%', [(rate * 100).round()]);
    final label =
        '${S.f('第 {} 名', [rank])} ${entry.name} '
        '${S.t(sourceSpeedKindLabelKey(entry.kind))} $msText '
        '$rateText $status';
    return Semantics(
      label: label,
      child: Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: CircleAvatar(child: Text('$rank')),
          title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${S.t(sourceSpeedKindLabelKey(entry.kind))} · $rateText',
          ),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(msText, style: theme.textTheme.titleSmall),
              Text(
                status,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: entry.failed
                      ? colors.error
                      : entry.slow
                      ? colors.tertiary
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
