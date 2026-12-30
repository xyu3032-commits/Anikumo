import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/pages/settings/skip_subscription_section.dart';
import 'package:anikumo/services/player/skip_library.dart';

/// B330 #23: the user's own OP/ED skip marks, browsable and
/// editable. Marks are made in the player (per-work sheet) or
/// edited here; playback of the same work applies them
/// automatically. Export/import is plain JSON via the clipboard —
/// no built-in data, no marketplace.
class SkipLibraryPage extends StatefulWidget {
  const SkipLibraryPage({super.key});

  @override
  State<SkipLibraryPage> createState() => _SkipLibraryPageState();
}

class _SkipLibraryPageState extends State<SkipLibraryPage> {
  List<SkipLibraryEntry> _entries = const [];

  @override
  void initState() {
    super.initState();
    _entries = SkipLibrary.entries();
  }

  void _reload() => setState(() => _entries = SkipLibrary.entries());

  Future<void> _export() async {
    await Clipboard.setData(ClipboardData(text: SkipLibrary.exportJson()));
    AnikumoDialog.showToast(message: S.t('已复制时间点库 JSON'));
  }

  Future<void> _import() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('导入时间点库')),
        content: TextField(
          controller: controller,
          maxLines: 8,
          decoration: InputDecoration(hintText: S.t('粘贴导出的 JSON（同作品保留较新的标记）')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('导入')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final count = await SkipLibrary.importJson(controller.text);
    if (!mounted) return;
    if (count == 0) {
      AnikumoDialog.showToast(message: S.t('导入失败：JSON 无有效条目'));
    } else {
      _reload();
      AnikumoDialog.showToast(message: S.f('已导入 {} 条标记', [count]));
    }
  }

  Future<void> _edit(SkipLibraryEntry entry) async {
    var op = entry.opSeconds;
    var ed = entry.edSeconds;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          Widget stepper(String label, int value, ValueChanged<int> onChanged) {
            return ListTile(
              title: Text(S.t(label)),
              subtitle: Text(value <= 0 ? S.t('关闭') : S.f('{} 秒', [value])),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: S.t('减少'),
                    icon: const Icon(AnikumoIcons.remove_circle_outline),
                    onPressed: value <= 0
                        ? null
                        : () => onChanged(value - 5 < 0 ? 0 : value - 5),
                  ),
                  IconButton(
                    tooltip: S.t('增加'),
                    icon: const Icon(AnikumoIcons.add_circle_outline),
                    onPressed: () =>
                        onChanged(value + 5 > 600 ? 600 : value + 5),
                  ),
                ],
              ),
            );
          }

          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    entry.title.isEmpty
                        ? S.f('作品 #{}', [entry.bangumiId])
                        : entry.title,
                  ),
                  subtitle: Text(S.t('播放这部作品时自动套用')),
                ),
                stepper('片头', op, (v) => setSheetState(() => op = v)),
                stepper('片尾', ed, (v) => setSheetState(() => ed = v)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () =>
                              Navigator.of(sheetContext).pop(false),
                          child: Text(S.t('取消')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.of(sheetContext).pop(true),
                          child: Text(S.t('保存')),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (saved != true) return;
    await SkipLibrary.upsert(
      bangumiId: entry.bangumiId,
      title: entry.title,
      opSeconds: op,
      edSeconds: ed,
    );
    if (mounted) _reload();
  }

  Future<void> _delete(SkipLibraryEntry entry) async {
    await SkipLibrary.remove(entry.bangumiId);
    if (!mounted) return;
    _reload();
    AnikumoDialog.showToast(message: S.t('已删除标记'));
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('片头片尾时间点库')),
      actions: [
        IconButton(
          tooltip: S.t('导出'),
          icon: const Icon(AnikumoIcons.ios_share_rounded),
          onPressed: _entries.isEmpty ? null : _export,
        ),
        IconButton(
          tooltip: S.t('导入'),
          icon: const Icon(AnikumoIcons.download_rounded),
          onPressed: _import,
        ),
      ],
      body: Column(
        children: [
          SkipSubscriptionSection(onChanged: _reload),
          const Divider(height: 1),
          Expanded(
            child: _entries.isEmpty
                ? GeneralEmptyState(
                    icon: AnikumoIcons.skip_next_rounded,
                    title: S.t('还没有标记。在播放器里打开「跳过片头片尾」为作品设置后，会出现在这里。'),
                  )
                : ListView.separated(
                    itemCount: _entries.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final entry = _entries[index];
                      return ListTile(
                        leading: const Icon(AnikumoIcons.skip_next_rounded),
                        title: Text(
                          entry.title.isEmpty
                              ? S.f('作品 #{}', [entry.bangumiId])
                              : entry.title,
                        ),
                        subtitle: Text(
                          S.f('片头 {} 秒 · 片尾 {} 秒', [
                            entry.opSeconds,
                            entry.edSeconds,
                          ]),
                        ),
                        trailing: IconButton(
                          tooltip: S.t('删除'),
                          icon: const Icon(AnikumoIcons.delete_outline_rounded),
                          onPressed: () => _delete(entry),
                        ),
                        onTap: () => _edit(entry),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
