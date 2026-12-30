import 'package:flutter/material.dart';

import '../../bean/dialog/dialog.dart';
import '../../services/i18n/app_strings.dart';
import '../../services/novel/novel_purification.dart';
import '../../services/novel/novel_purification_subs.dart';
import 'novel_purification_subs_section.dart';
import '../../services/ui/immersive_home.dart';

class NovelPurificationPage extends StatefulWidget {
  const NovelPurificationPage({super.key});
  @override
  State<NovelPurificationPage> createState() => _NovelPurificationPageState();
}

class _NovelPurificationPageState extends State<NovelPurificationPage> {
  List<NovelPurificationRule> _rules = NovelPurification.load();
  bool _busy = false;
  final _preview = TextEditingController();

  @override
  void dispose() {
    _preview.dispose();
    super.dispose();
  }

  Future<void> _save(List<NovelPurificationRule> rules) async {
    setState(() => _busy = true);
    try {
      await NovelPurification.save(rules);
      if (mounted) setState(() => _rules = rules);
    } catch (_) {
      if (mounted) AnikumoDialog.showToast(message: S.t('操作失败'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([NovelPurificationRule? rule]) async {
    final updated = await showDialog<NovelPurificationRule>(
      context: context,
      // B378: dialog from the State context (above the
      // page Theme) — wrap immersive explicitly.
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: _RuleDialog(rule: rule),
      ),
    );
    if (updated != null && mounted) {
      await _save([
        for (final r in _rules)
          if (r.id != updated.id) r,
        updated,
      ]);
    }
  }

  @override
  // B378: direct push — immersive shell (B377 shape).
  Widget build(BuildContext context) => Theme(
    data: immersiveHomeTheme(Theme.of(context)),
    child: Scaffold(
      backgroundColor: ImmersivePalette.background,
      appBar: AppBar(
        backgroundColor: ImmersivePalette.background,
        foregroundColor: ImmersivePalette.ink,
        title: Text(S.t('小说净化规则')),
        actions: [
          IconButton(
            tooltip: S.t('添加规则'),
            onPressed: _busy ? null : _edit,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(S.t('匹配内容将删除，不修改原始章节缓存')),
            for (final rule in _rules)
              ListTile(
                title: Text(rule.pattern),
                subtitle: Text(
                  rule.builtIn
                      ? S.t('内置净化规则')
                      : rule.regex
                      ? S.t('正则表达式')
                      : S.t('关键词规则'),
                ),
                leading: Switch(
                  value: rule.enabled,
                  onChanged: _busy
                      ? null
                      : (value) => _save([
                          for (final r in _rules)
                            r.id == rule.id ? r.withEnabled(value) : r,
                        ]),
                ),
                onTap: rule.builtIn || _busy ? null : () => _edit(rule),
                trailing: rule.builtIn
                    ? null
                    : IconButton(
                        tooltip: S.t('删除'),
                        icon: const Icon(Icons.delete_outline),
                        onPressed: _busy
                            ? null
                            : () => _save(
                                _rules.where((r) => r.id != rule.id).toList(),
                              ),
                      ),
              ),
            const Divider(),
            NovelPurificationSubsSection(onChanged: () => setState(() {})),
            const Divider(),
            TextField(
              controller: _preview,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: S.t('测试预览一句')),
            ),
            const SizedBox(height: 12),
            SelectableText(
              NovelPurification.apply(
                _preview.text,
                NovelPurificationSubs.mergeRules(
                  _rules,
                  NovelPurificationSubs.load(),
                ),
              ).text,
            ),
          ],
        ),
      ),
    ),
  );
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({this.rule});
  final NovelPurificationRule? rule;
  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late final _pattern = TextEditingController(text: widget.rule?.pattern ?? '');
  late bool _regex = widget.rule?.regex ?? false;
  String? _error;
  @override
  void dispose() {
    _pattern.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(S.t('小说净化规则')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _pattern,
          autofocus: true,
          decoration: InputDecoration(
            labelText: S.t('规则内容'),
            errorText: _error,
          ),
        ),
        SwitchListTile(
          title: Text(S.t('正则表达式')),
          value: _regex,
          onChanged: (v) => setState(() => _regex = v),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(S.t('取消')),
      ),
      FilledButton(
        child: Text(S.t('保存')),
        onPressed: () {
          final rule = NovelPurificationRule(
            id:
                widget.rule?.id ??
                'user-${DateTime.now().microsecondsSinceEpoch}',
            pattern: _pattern.text,
            regex: _regex,
            enabled: widget.rule?.enabled ?? true,
          );
          final error = rule.validationError;
          if (error != null) {
            setState(
              () => _error = error == 'empty'
                  ? S.t('净化规则不能为空')
                  : S.t('正则表达式无效，请检查后保存'),
            );
            return;
          }
          Navigator.pop(context, rule);
        },
      ),
    ],
  );
}
