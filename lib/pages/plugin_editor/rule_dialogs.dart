import 'dart:convert';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/loading_indicator.dart';
import 'package:anikumo/pages/plugin_editor/rule_import_validation_dialog.dart';
import 'package:anikumo/pages/plugin_editor/rule_management_widgets.dart';
import 'package:anikumo/pages/plugin_editor/rule_sandbox_dialog.dart';
import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/plugin/plugin_import_parser.dart';
import 'package:anikumo/services/plugin/rule_import_validation.dart';
import 'package:anikumo/services/plugin/rule_repository.dart';
import 'package:anikumo/utils/encoding.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

enum RuleAddSource { clipboard, file, create }

Future<RuleAddSource?> showRuleAddDialog(BuildContext context) =>
    AnikumoDialog.show<RuleAddSource>(
      context: context,
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return _RuleDialog(
          title: '添加规则',
          icon: AnikumoIcons.add_circle_outline_rounded,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(S.t('选择一种方式，添加新的番剧来源。')),
              const SizedBox(height: 20),
              for (final option in [
                (
                  RuleAddSource.clipboard,
                  AnikumoIcons.content_paste_rounded,
                  '从剪贴板导入',
                  '粘贴规则链接或 JSON',
                ),
                (
                  RuleAddSource.file,
                  AnikumoIcons.file_open_outlined,
                  '从文件导入',
                  '读取本地 JSON 规则文件',
                ),
                (
                  RuleAddSource.create,
                  AnikumoIcons.edit_note_rounded,
                  '新建规则',
                  '从模板开始编写',
                ),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      minVerticalPadding: 14,
                      leading: Icon(option.$2, color: colors.onSurfaceVariant),
                      title: Text(S.t(option.$3)),
                      subtitle: Text(S.t(option.$4)),
                      trailing: const Icon(
                        AnikumoIcons.arrow_forward_rounded,
                        size: 20,
                      ),
                      onTap: () => Navigator.of(context).pop(option.$1),
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(S.t('取消')),
            ),
          ],
        );
      },
    );

Future<bool> confirmRuleDeletion(
  BuildContext context,
  Set<String> names,
) async =>
    await AnikumoDialog.show<bool>(
      context: context,
      builder: (context) => _RuleDialog(
        title: names.length == 1
            ? S.t('删除这条规则？')
            : S.f('删除 {} 条规则？', [names.length]),
        icon: AnikumoIcons.delete_outline_rounded,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              names.take(5).join('、') + (names.length > 5 ? S.t(' 等') : ''),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Text(S.t('删除后将不再使用这些来源搜索番剧。你可以稍后重新导入规则。')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(S.t('保留')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
              minimumSize: const Size(88, 48),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    ) ??
    false;

Future<void> showRuleShareDialog(BuildContext context, Plugin plugin) async {
  final link = jsonToAnikumoBase64(jsonEncode(plugin.toJson()));
  await AnikumoDialog.show<void>(
    context: context,
    builder: (context) => _RuleDialog(
      title: '分享规则',
      icon: AnikumoIcons.ios_share_rounded,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(plugin.name, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(S.t('复制规则链接，对方可在「添加规则」中从剪贴板导入。')),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            constraints: const BoxConstraints(maxHeight: 180),
            child: SingleChildScrollView(
              child: SelectableText(
                link,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(S.t('关闭')),
        ),
        FilledButton.icon(
          icon: const Icon(AnikumoIcons.copy_rounded, size: 18),
          label: Text(S.t('复制链接')),
          onPressed: () async {
            try {
              await Clipboard.setData(ClipboardData(text: link));
              if (!context.mounted) return;
              AnikumoDialog.dismiss(context: context);
              AnikumoDialog.showToast(message: S.t('规则链接已复制'));
            } catch (_) {
              if (context.mounted) {
                AnikumoDialog.showToast(
                  context: context,
                  message: S.t('复制失败，请重试'),
                );
              }
            }
          },
        ),
      ],
    ),
  );
}

/// Batch 62: returns the repository address to open when
/// the pasted content turns out to be a rule repository
/// (the caller then navigates to the repository page);
/// null when the dialog finished (or was dismissed) normally.
Future<String?> showRuleImportDialog(
  BuildContext context,
  PluginsController controller, {
  String initialValue = '',
}) => AnikumoDialog.show<String>(
  context: context,
  clickMaskDismiss: false,
  builder: (context) =>
      _RuleImportDialog(controller: controller, initialValue: initialValue),
);

class _RuleImportDialog extends StatefulWidget {
  const _RuleImportDialog({
    required this.controller,
    required this.initialValue,
  });
  final PluginsController controller;
  final String initialValue;

  @override
  State<_RuleImportDialog> createState() => _RuleImportDialogState();
}

class _RuleImportDialogState extends State<_RuleImportDialog> {
  late final _text = TextEditingController(text: widget.initialValue);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    if (_saving) return;
    // Batch 62: a pasted repository address (GitHub repo
    // page or a raw index.json directory) is not a rule
    // file — hand it to the repository page, where the
    // user can batch-import from it.
    if (PluginImportParser.parse(_text.text).plugins.isEmpty &&
        RuleRepository.normalizeBase(_text.text) != null) {
      Navigator.of(context).pop(_text.text.trim());
      return;
    }
    // Batch 62 optimization: one shared import pipeline —
    // local JSON/links first; if those yield nothing, every
    // standalone URL line is downloaded (bounded
    // concurrency, one transient retry each) and merged.
    setState(() {
      _saving = true;
      _error = null;
    });
    final PluginImportParseResult result;
    try {
      result = await importFromPastedText(_text.text);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = S.t('导入失败，请检查网络后重试。');
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (result.plugins.isEmpty) {
      setState(
        () => _error = result.failures.isEmpty
            ? S.t('没有识别到规则，请粘贴规则链接或 JSON。')
            : result.failures.first,
      );
      return;
    }
    // B394 (#32): dedup/validation against installed
    // rules before saving; issues need confirmation.
    final validation = validateRuleImportBatch(
      result.plugins,
      installed: widget.controller.pluginList,
    );
    if (!await confirmRuleImportValidation(context, validation)) return;
    if (!mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.updatePlugins(validation.accepted);
      if (!mounted) return;
      AnikumoDialog.dismiss(context: context);
      showRuleImportSummary(
        context,
        imported: validation.accepted.length,
        duplicates: result.duplicateCount + validation.skippedCount,
        failures: result.failureCount,
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = S.t('保存失败，内容已保留，请重试。');
        });
      }
    }
  }

  /// B366 (#72): sandbox preview — trial-run first,
  /// import only the confirmed, non-blocked sources.
  Future<void> _sandbox() async {
    if (_saving) return;
    final selected = await showRuleSandboxDialog(
      context,
      pastedText: _text.text,
      installedNames: {
        for (final plugin in widget.controller.pluginList) plugin.name,
      },
    );
    if (selected == null || selected.isEmpty || !mounted) return;
    // B396 (#13): the sandbox door goes through the same
    // import validation as paste/file — no bypass.
    final validation = validateRuleImportBatch(
      selected,
      installed: widget.controller.pluginList,
    );
    if (!await confirmRuleImportValidation(context, validation)) return;
    if (!mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.updatePlugins(validation.accepted);
      if (!mounted) return;
      AnikumoDialog.dismiss(context: context);
      AnikumoDialog.showToast(
        message: S.f('沙盒通过，已导入 {} 条规则', [validation.accepted.length]),
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = S.t('保存失败，内容已保留，请重试。');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: _RuleDialog(
      title: '导入规则',
      icon: AnikumoIcons.content_paste_go_rounded,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            S.t(
              '支持规则文件 URL（http/https 直链）、规则仓库地址（GitHub 仓库或 index.json 目录，会转到仓库页批量导入）、多条 anikumo:// 链接、单条 JSON 或 JSON 数组。同名规则会被替换。',
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _text,
            enabled: !_saving,
            minLines: 4,
            maxLines: 8,
            onChanged: (_) => setState(() => _error = null),
            decoration:
                ruleInputDecoration(
                  context,
                  label: S.t('规则内容'),
                  hint: S.t('在这里粘贴规则链接或 JSON'),
                ).copyWith(
                  alignLabelWithHint: true,
                  errorText: _error,
                  errorMaxLines: 4,
                ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(S.t('取消')),
        ),
        OutlinedButton(
          onPressed: _saving || _text.text.trim().isEmpty ? null : _sandbox,
          child: Text(S.t('沙盒预览')),
        ),
        FilledButton.icon(
          onPressed: _saving || _text.text.trim().isEmpty ? null : _import,
          icon: _saving
              ? const LoadingIndicator(size: 20)
              : const Icon(AnikumoIcons.download_rounded, size: 18),
          label: Text(_saving ? S.t('正在导入') : S.t('导入规则')),
        ),
      ],
    ),
  );
}

class _RuleDialog extends StatelessWidget {
  const _RuleDialog({
    required this.title,
    required this.icon,
    required this.content,
    required this.actions,
  });

  final String title;
  final IconData icon;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      backgroundColor: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      constraints: const BoxConstraints(maxWidth: 560),
      insetPadding: const EdgeInsets.all(24),
      scrollable: true,
      icon: Icon(icon, color: colors.secondary, size: 32),
      title: Text(S.t(title)),
      content: SizedBox(width: 480, child: content),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      actionsOverflowButtonSpacing: 8,
      actions: actions,
    );
  }
}
