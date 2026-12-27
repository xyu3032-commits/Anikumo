import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/novel/novel_layout_presets.dart';

/// B364 (#62): layout preset picker for the novel
/// reader menu — built-ins + customs, one tap applies
/// the whole set; save-current and delete live here too.
class NovelLayoutPresetSheet extends StatefulWidget {
  const NovelLayoutPresetSheet({super.key, required this.onApplied});

  /// Reader reloads font + rebuilds after an apply.
  final VoidCallback onApplied;

  @override
  State<NovelLayoutPresetSheet> createState() => _NovelLayoutPresetSheetState();
}

class _NovelLayoutPresetSheetState extends State<NovelLayoutPresetSheet> {
  Future<void> _apply(NovelLayoutPreset preset) async {
    await NovelLayoutPresetStore.apply(preset);
    if (!mounted) return;
    widget.onApplied();
    setState(() {});
    AnikumoDialog.showToast(message: S.f('已应用排版预设「{}」', [preset.name]));
  }

  Future<void> _saveCurrent() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('保存当前排版为预设')),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          decoration: InputDecoration(hintText: S.t('预设名称')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(S.t('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    if (NovelLayoutPresetStore.customs().length >= 12) {
      AnikumoDialog.showToast(message: S.t('自定义预设已满（12 个），先删一个'));
      return;
    }
    await NovelLayoutPresetStore.saveCustom(
      NovelLayoutPresetStore.currentAsPreset(name),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeId = NovelLayoutPresetStore.activeId;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(S.t('排版预设'), style: theme.textTheme.titleMedium),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                S.t('一键切换字体、字号、行距、段距与背景整套排版'),
                style: theme.textTheme.bodySmall,
              ),
            ),
            for (final preset in NovelLayoutPresetStore.all())
              ListTile(
                leading: Icon(
                  preset.id == activeId
                      ? Icons.check_circle_rounded
                      : Icons.circle_outlined,
                ),
                title: Text(S.t(preset.name)),
                subtitle: Text(
                  S.f('字号 {} · 行距 {} · 段距 {}', [
                    preset.fontSize.toStringAsFixed(0),
                    preset.lineHeight.toStringAsFixed(2),
                    preset.paragraphSpacing.toStringAsFixed(0),
                  ]),
                ),
                trailing: preset.builtin
                    ? null
                    : IconButton(
                        tooltip: S.t('删除预设'),
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () async {
                          await NovelLayoutPresetStore.deleteCustom(preset.id);
                          if (mounted) setState(() {});
                        },
                      ),
                onTap: () => _apply(preset),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: OutlinedButton.icon(
                onPressed: _saveCurrent,
                icon: const Icon(Icons.add_rounded),
                label: Text(S.t('保存当前排版为预设')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
