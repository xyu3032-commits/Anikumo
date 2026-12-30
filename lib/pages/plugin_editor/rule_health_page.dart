import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/pages/plugin_editor/rule_health_widgets.dart';
import 'package:anikumo/services/plugin/rule_health_check.dart';

/// Rule-source health result page: one row per installed
/// rule showing normal / timeout / error, one-tap retest,
/// failed rules highlighted in red with a repair suggestion.
/// Probing only marks rules — nothing is deleted here.
class RuleHealthPage extends StatefulWidget {
  const RuleHealthPage({super.key, required this.controller});

  final PluginsController controller;

  @override
  State<RuleHealthPage> createState() => _RuleHealthPageState();
}

class _RuleHealthPageState extends State<RuleHealthPage> {
  RuleHealthStore get _store => ruleHealthStore;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final plugins = widget.controller.pluginList.toList();
      if (plugins.isNotEmpty && _store.results.isEmpty && !_store.running) {
        unawaited(_run(plugins, announce: false));
      }
    });
  }

  Future<void> _run(List<Plugin> plugins, {bool announce = true}) async {
    if (plugins.isEmpty || _store.running) return;
    final results = await _store.run(plugins);
    if (!mounted || !announce) return;
    final bad = results.where((r) => r.isFailed).length;
    AnikumoDialog.showToast(
      message: bad == 0
          ? S.f('检测完成：{} 条规则全部正常', [results.length])
          : S.f('检测完成：{} 条正常，{} 条失效', [results.length - bad, bad]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('规则源检测')),
      actions: [
        ListenableBuilder(
          listenable: _store,
          builder: (context, _) => IconButton(
            tooltip: S.t('一键重测'),
            onPressed: _store.running || widget.controller.pluginList.isEmpty
                ? null
                : () => unawaited(_run(widget.controller.pluginList.toList())),
            icon: const Icon(AnikumoIcons.refresh_rounded),
          ),
        ),
        const SizedBox(width: 8),
      ],
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: ListenableBuilder(
              listenable: _store,
              builder: (context, _) => _buildBody(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final plugins = widget.controller.pluginList.toList();
    if (plugins.isEmpty) {
      return GeneralEmptyState(
        icon: AnikumoIcons.heart_broken,
        title: S.t('还没有可检测的规则'),
      );
    }
    final results = _store.results;
    final ok = results.values.where((r) => r.status == RuleHealthStatus.ok);
    final timeout = results.values.where(
      (r) => r.status == RuleHealthStatus.timeout,
    );
    final error = results.values.where(
      (r) => r.status == RuleHealthStatus.error,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(
          S.t('逐个通过搜索接口探活已装规则，只标记不删除；失效规则点按即可编辑修复。'),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            RuleHealthCountChip(
              label: S.f('全部 {}', [plugins.length]),
              background: colors.surfaceContainerHighest,
              foreground: colors.onSurfaceVariant,
            ),
            RuleHealthCountChip(
              label: S.f('正常 {}', [ok.length]),
              background: colors.tertiaryContainer,
              foreground: colors.onTertiaryContainer,
            ),
            RuleHealthCountChip(
              label: S.f('超时 {}', [timeout.length]),
              background: colors.errorContainer,
              foreground: colors.onErrorContainer,
            ),
            RuleHealthCountChip(
              label: S.f('报错 {}', [error.length]),
              background: colors.errorContainer,
              foreground: colors.onErrorContainer,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            FilledButton.icon(
              onPressed: _store.running ? null : () => unawaited(_run(plugins)),
              icon: _store.running
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(AnikumoIcons.refresh_rounded),
              label: Text(_store.running ? S.t('检测中…') : S.t('一键重测')),
            ),
            const SizedBox(width: 12),
            if (_store.running)
              Expanded(
                child: Text(
                  S.t('正在逐个探测规则源，稍候…'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        for (final plugin in plugins)
          RuleHealthCard(
            key: ValueKey('health_${plugin.name}'),
            plugin: plugin,
            result: _store.resultFor(plugin.name),
            running: _store.running,
            onEdit: () => _edit(plugin),
            onApplyFix: _applyFix,
          ),
      ],
    );
  }

  void _edit(Plugin plugin) {
    context.pushNamed('/settings/plugin/editor', arguments: plugin);
  }

  /// B385 (#34): saves an auto-fixed rule through the
  /// existing path (updatePlugin persists + archives
  /// the outgoing version), then retests just that rule
  /// so the card reflects the fix immediately.
  Future<bool> _applyFix(Plugin fixed) async {
    try {
      await widget.controller.updatePlugin(fixed);
    } catch (_) {
      return false;
    }
    if (!mounted) return true;
    setState(() {});
    final result = await RuleSourceHealthService.probePlugin(fixed);
    if (mounted) _store.updateResult(result);
    return true;
  }
}
