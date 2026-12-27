import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/film_prefs.dart';
import 'package:anikumo/services/liuguang/film_probes.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/plugin/rule_health_check.dart';
import 'package:anikumo/services/plugin/source_health_report.dart';
import 'package:anikumo/services/plugin/source_speed_rank.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
/// B360 (#47): source health report — all rule + film sources,
/// health score from probe history, worst first. One tap
/// disables failed sources; nothing is deleted, rows re-enable.
class SourceHealthReportPage extends StatefulWidget {
  const SourceHealthReportPage({super.key});  @override
  State<SourceHealthReportPage> createState() => _SourceHealthReportPageState();
}
class _SourceHealthReportPageState extends State<SourceHealthReportPage> {
  bool _running = false;
  List<SourceSpeedEntry> _entries = const [];
  Set<String> _disabledRules = {};
  Set<String> _disabledFilmIds = {};
  @override
  void initState() {
    super.initState();
    _refresh();
  }
  void _refresh() {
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
    _disabledFilmIds = {
      for (final s in service.sources)
        if (!s.enabled) s.id,
    };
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
    _disabledRules = DisabledRuleSources.load();
    _entries = sortByHealthWorstFirst(entries);
  }
  bool _isDisabled(SourceSpeedEntry e) => e.kind == SourceSpeedKind.rule
      ? _disabledRules.contains(e.id)
      : _disabledFilmIds.contains(e.id);
  Future<void> _runAll() async {
    if (_running) return;
    final plugins = inject<PluginsController>().pluginList.toList();
    final service = VideoEngineService.instance;
    service.loadRegistry();
    final film = service.sources.where((s) => s.enabled).toList();
    setState(() => _running = true);
    final byKey = {for (final e in _entries) e.cacheKey: e};
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final ruleResults = await RuleSourceHealthService.probeAll(plugins);
    for (final r in ruleResults) {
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
    await probeAllFilmSourceSpeeds(film);
    for (final source in film) {
      final record = FilmSourceSpeeds.recordOf(source.id);
      final ok = record != null && record.ms >= 0;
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
    await GStorage.putSetting(
      SettingsKeys.sourceSpeedRankJson,
      encodeSourceSpeedCache(byKey.values.toList()),
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _refresh();
    });
  }
  Future<void> _setDisabled(SourceSpeedEntry e, bool disabled) async {
    if (e.kind == SourceSpeedKind.rule) {
      await DisabledRuleSources.setDisabled(e.id, disabled);
    } else {
      await VideoEngineService.instance.setSourceEnabled(e.id, !disabled);
    }
    if (mounted) setState(_refresh);
  }
  Future<void> _disableAllFailed() async {
    final candidates = disableCandidates(
      _entries,
    ).where((e) => !_isDisabled(e)).toList();
    if (candidates.isEmpty) return;
    await DisabledRuleSources.disableAll([
      for (final e in candidates)
        if (e.kind == SourceSpeedKind.rule) e.id,
    ]);
    for (final e in candidates) {
      if (e.kind == SourceSpeedKind.film) {
        await VideoEngineService.instance.setSourceEnabled(e.id, false);
      }
    }
    if (!mounted) return;
    setState(_refresh);
    AnikumoDialog.showToast(
      message: S.f('已停用 {} 个失效源（未删除，可随时恢复）', [candidates.length]),
    );
  }
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = summarizeSourceHealth(_entries);
    final failedEnabled = disableCandidates(
      _entries,
    ).where((e) => !_isDisabled(e)).length;
    return SettingsDetailScaffold(
      title: Text(S.t('源站体检报告')),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: _entries.isEmpty
                ? GeneralEmptyState(
                    icon: Icons.monitor_heart_outlined,
                    title: S.t('还没有可体检的源'),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      Text(
                        S.t('所有规则源与影视源的健康分汇总（按成功率与响应时间）。停用只是跳过搜索，不删除，随时可恢复。'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Chip(
                            label: Text(
                              summary.averageScore == null
                                  ? S.t('平均健康分：未检测')
                                  : S.f('平均健康分 {}', [summary.averageScore]),
                            ),
                          ),
                          for (final (label, count) in [
                            ('健康 {}', summary.good),
                            ('一般 {}', summary.fair),
                            ('较差 {}', summary.poor),
                            ('失效 {}', summary.failed),
                            ('未检测 {}', summary.unmeasured),
                          ])
                            Chip(label: Text(S.f(label, [count]))),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _running
                                  ? null
                                  : () => unawaited(_runAll()),
                              icon: _running
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.monitor_heart_outlined),
                              label: Text(S.t(_running ? '体检中…' : '一键体检')),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: failedEnabled == 0 || _running
                                  ? null
                                  : () => unawaited(_disableAllFailed()),
                              icon: const Icon(Icons.block_outlined),
                              label: Text(S.f('停用失效源（{}）', [failedEnabled])),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      for (final entry in _entries) _row(context, entry),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
  Widget _row(BuildContext context, SourceSpeedEntry entry) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final grade = sourceHealthGrade(entry);
    final score = sourceHealthScore(entry);
    final disabled = _isDisabled(entry);
    final gradeColor = switch (grade) {
      SourceHealthGrade.good => colors.primary,
      SourceHealthGrade.fair => colors.tertiary,
      SourceHealthGrade.poor => colors.tertiary,
      SourceHealthGrade.failed => colors.error,
      SourceHealthGrade.unmeasured => colors.onSurfaceVariant,
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(child: Text(score == null ? '—' : '$score')),
        title: Text(
          entry.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: disabled ? TextStyle(color: colors.onSurfaceVariant) : null,
        ),
        subtitle: Text(
          '${S.t(sourceSpeedKindLabelKey(entry.kind))} · '
          '${entry.ms == null ? '—' : '${entry.ms} ms'}'
          '${disabled ? ' · ${S.t('已停用')}' : ''}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              S.t(sourceHealthGradeLabelKey(grade)),
              style: theme.textTheme.bodySmall?.copyWith(color: gradeColor),
            ),
            Switch(
              value: !disabled,
              onChanged: (v) => unawaited(_setDisabled(entry, !v)),
            ),
          ],
        ),
      ),
    );
  }
}
