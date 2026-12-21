import 'package:flutter/material.dart';

import '../../bean/dialog/dialog.dart';
import '../../services/i18n/app_strings.dart';
import '../../services/novel/novel_purification_subs.dart';

/// B331 (#25): subscription management inside the purification
/// page. URLs are user-supplied only — no built-in source, no
/// market. A failed update keeps the old rules.
class NovelPurificationSubsSection extends StatefulWidget {
  const NovelPurificationSubsSection({super.key, this.onChanged});

  /// Called after any change so the preview can re-merge.
  final VoidCallback? onChanged;

  @override
  State<NovelPurificationSubsSection> createState() =>
      _NovelPurificationSubsSectionState();
}

class _NovelPurificationSubsSectionState
    extends State<NovelPurificationSubsSection> {
  List<NovelPurificationSub> _subs = NovelPurificationSubs.load();
  final Set<String> _busyIds = {};

  Future<void> _save(List<NovelPurificationSub> subs) async {
    await NovelPurificationSubs.save(subs);
    if (!mounted) return;
    setState(() => _subs = subs);
    widget.onChanged?.call();
  }

  Future<void> _add() async {
    final added = await showDialog<NovelPurificationSub>(
      context: context,
      builder: (_) => const _AddSubDialog(),
    );
    if (added == null || !mounted) return;
    await _save([..._subs, added]);
    await _refresh(added);
  }

  Future<void> _refresh(NovelPurificationSub sub) async {
    setState(() => _busyIds.add(sub.id));
    final result = await NovelPurificationSubs.refresh(sub);
    if (!mounted) return;
    setState(() => _busyIds.remove(sub.id));
    if (result.ok) {
      await _save([
        for (final s in _subs) s.id == sub.id ? result.sub : s,
      ]);
      AnikumoDialog.showToast(
        message: S.f('订阅已更新，共 {} 条规则', [result.sub.rules.length]),
      );
    } else {
      // Old rules stay in place on any failure.
      AnikumoDialog.showToast(message: S.t('订阅更新失败，已保留原有规则'));
    }
  }

  String _subtitle(NovelPurificationSub sub) {
    final updated = sub.updatedAtMs <= 0
        ? S.t('尚未更新')
        : S.f('更新于 {}', [
            DateTime.fromMillisecondsSinceEpoch(
              sub.updatedAtMs,
            ).toString().substring(0, 16),
          ]);
    return '${S.f('{} 条规则', [sub.rules.length])} · $updated\n${sub.url}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                S.t('净化规则订阅'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: S.t('添加订阅'),
              onPressed: _add,
              icon: const Icon(Icons.add_link),
            ),
          ],
        ),
        Text(
          S.t('订阅地址由你自己填写，应用不内置任何规则源；更新失败时保留原有规则'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (_subs.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(S.t('还没有订阅')),
          ),
        for (final sub in _subs)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(sub.displayName, maxLines: 1),
            subtitle: Text(_subtitle(sub), maxLines: 3),
            leading: Switch(
              value: sub.enabled,
              onChanged: (value) => _save([
                for (final s in _subs)
                  s.id == sub.id ? s.copyWith(enabled: value) : s,
              ]),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: S.t('更新订阅'),
                  onPressed: _busyIds.contains(sub.id)
                      ? null
                      : () => _refresh(sub),
                  icon: _busyIds.contains(sub.id)
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
                IconButton(
                  tooltip: S.t('删除'),
                  onPressed: () =>
                      _save(_subs.where((s) => s.id != sub.id).toList()),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _AddSubDialog extends StatefulWidget {
  const _AddSubDialog();
  @override
  State<_AddSubDialog> createState() => _AddSubDialogState();
}

class _AddSubDialogState extends State<_AddSubDialog> {
  final _url = TextEditingController();
  final _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _url.text.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      setState(() => _error = S.t('请输入有效的 http/https 地址'));
      return;
    }
    Navigator.pop(
      context,
      NovelPurificationSub(
        id: 'sub-${DateTime.now().microsecondsSinceEpoch}',
        url: url,
        name: _name.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(S.t('添加订阅')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _url,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: S.t('规则列表地址'),
            hintText: 'https://…',
            errorText: _error,
          ),
        ),
        TextField(
          controller: _name,
          decoration: InputDecoration(labelText: S.t('名称（可选）')),
        ),
        const SizedBox(height: 8),
        Text(
          S.t('支持 JSON 规则列表或每行一条关键词（re: 开头为正则）'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(S.t('取消')),
      ),
      FilledButton(onPressed: _submit, child: Text(S.t('保存'))),
    ],
  );
}
