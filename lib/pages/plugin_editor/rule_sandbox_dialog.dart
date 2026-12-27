import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/loading_indicator.dart';
import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/plugin_import_parser.dart';
import 'package:anikumo/services/plugin/rule_debugger.dart';
import 'package:anikumo/services/plugin/rule_sandbox.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B366 (#72): sandbox preview before importing rules —
/// parses the pasted content without saving, trial-runs
/// each new source (search → chapters → playback), and
/// only returns the sources the user confirms. Blocked
/// sources (search/chapters failed) cannot be selected.
Future<List<Plugin>?> showRuleSandboxDialog(
  BuildContext context, {
  required String pastedText,
  required Set<String> installedNames,
}) => AnikumoDialog.show<List<Plugin>>(
  context: context,
  clickMaskDismiss: false,
  builder: (context) => _RuleSandboxDialog(
    pastedText: pastedText,
    installedNames: installedNames,
  ),
);

class _SandboxEntry {
  _SandboxEntry(this.plugin);
  final Plugin plugin;
  List<RuleDebugStage> stages = const [];
  RuleSandboxVerdict? verdict;
  bool selected = false;
  bool running = false;
}

class _RuleSandboxDialog extends StatefulWidget {
  const _RuleSandboxDialog({
    required this.pastedText,
    required this.installedNames,
  });

  final String pastedText;
  final Set<String> installedNames;

  @override
  State<_RuleSandboxDialog> createState() => _RuleSandboxDialogState();
}

class _RuleSandboxDialogState extends State<_RuleSandboxDialog> {
  final _keyword = TextEditingController();
  List<_SandboxEntry> _entries = const [];
  List<String> _failures = const [];
  bool _parsing = true;
  bool _runningAll = false;

  @override
  void initState() {
    super.initState();
    try {
      _keyword.text = GStorage.getSetting(SettingsKeys.ruleSandboxKeyword);
    } catch (_) {}
    if (_keyword.text.trim().isEmpty) _keyword.text = '进击的巨人';
    _parse();
  }

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  Future<void> _parse() async {
    try {
      final result = await importFromPastedText(widget.pastedText);
      if (!mounted) return;
      setState(() {
        _parsing = false;
        _entries = [for (final p in result.plugins) _SandboxEntry(p)];
        _failures = result.failures;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _parsing = false;
        _failures = [S.t('导入失败，请检查网络后重试。')];
      });
    }
  }

  Future<void> _runAll() async {
    final keyword = _keyword.text.trim();
    if (keyword.isEmpty || _runningAll) return;
    try {
      await GStorage.putSetting(SettingsKeys.ruleSandboxKeyword, keyword);
    } catch (_) {}
    setState(() => _runningAll = true);
    for (final entry in _entries) {
      if (!mounted) return;
      if (ruleSandboxFieldIssues(entry.plugin).isNotEmpty) {
        setState(() {
          entry.verdict = RuleSandboxVerdict.blocked;
          entry.selected = false;
        });
        continue;
      }
      setState(() => entry.running = true);
      final stages = await runRuleSandbox(entry.plugin, keyword: keyword);
      if (!mounted) return;
      setState(() {
        entry.running = false;
        entry.stages = stages;
        entry.verdict = ruleSandboxVerdict(stages);
        entry.selected = ruleSandboxImportable(entry.verdict!);
      });
    }
    if (mounted) setState(() => _runningAll = false);
  }

  String _verdictLabel(RuleSandboxVerdict verdict) => switch (verdict) {
    RuleSandboxVerdict.pass => S.t('通过'),
    RuleSandboxVerdict.warn => S.t('警告：播放解析未暴露直链，仍可导入'),
    RuleSandboxVerdict.blocked => S.t('已拦截：搜索或选集解析失败'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = [
      for (final e in _entries)
        if (e.selected) e.plugin,
    ];
    return AlertDialog(
      title: Text(S.t('规则源沙盒预览')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                S.t('导入前先试跑搜索 / 选集 / 播放解析，不保存任何内容。拦截的源不能导入。'),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _keyword,
                      decoration: InputDecoration(
                        labelText: S.t('测试关键词'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: _parsing || _runningAll || _entries.isEmpty
                        ? null
                        : _runAll,
                    child: _runningAll
                        ? const LoadingIndicator(size: 18)
                        : Text(S.t('沙盒试跑')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_parsing)
                const Center(child: LoadingIndicator(size: 24))
              else if (_entries.isEmpty)
                Text(
                  _failures.isEmpty
                      ? S.t('没有识别到规则，请粘贴规则链接或 JSON。')
                      : _failures.first,
                )
              else
                for (final entry in _entries) _entryTile(theme, entry),
              for (final failure in _failures)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    failure,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(S.t('取消')),
        ),
        FilledButton(
          onPressed: selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(selected),
          child: Text(S.f('确认导入 {} 条', [selected.length])),
        ),
      ],
    );
  }

  Widget _entryTile(ThemeData theme, _SandboxEntry entry) {
    final plugin = entry.plugin;
    final issues = ruleSandboxFieldIssues(plugin);
    final verdict = entry.verdict;
    final importable =
        verdict != null && ruleSandboxImportable(verdict) && issues.isEmpty;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: entry.selected,
              onChanged: importable
                  ? (value) => setState(() => entry.selected = value ?? false)
                  : null,
              title: Text(
                plugin.name.isEmpty ? S.t('未命名规则') : plugin.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (plugin.baseUrl.isNotEmpty) plugin.baseUrl,
                  if (widget.installedNames.contains(plugin.name))
                    S.t('同名规则将被替换'),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (entry.running)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: LoadingIndicator(size: 18),
              )
            else if (verdict == null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(S.t('尚未试跑'), style: theme.textTheme.bodySmall),
              )
            else ...[
              for (final issue in issues)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    '✗ $issue',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              for (final stage in entry.stages)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    ruleSandboxStageLine(stage),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 2),
                child: Text(
                  _verdictLabel(verdict),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: verdict == RuleSandboxVerdict.blocked
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
