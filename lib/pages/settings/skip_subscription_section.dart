import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/skip_subscription.dart';
import 'package:anikumo/utils/date_time.dart';

/// B386 (#35): skip-mark subscription controls inside
/// the skip library page. The address is user-supplied
/// only; refreshing merges by newest mark and a failure
/// keeps every existing mark.
class SkipSubscriptionSection extends StatefulWidget {
  const SkipSubscriptionSection({super.key, required this.onChanged});

  final VoidCallback onChanged;

  @override
  State<SkipSubscriptionSection> createState() =>
      _SkipSubscriptionSectionState();
}

class _SkipSubscriptionSectionState extends State<SkipSubscriptionSection> {
  bool _busy = false;

  Future<void> _editUrl() async {
    final controller = TextEditingController(
      text: SkipSubscription.urls.join('\n'),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('标记订阅地址')),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          minLines: 1,
          maxLines: 5,
          decoration: InputDecoration(
            hintText: 'https://example.com/skip-marks.json',
            helperText: S.t('每行一个地址，最多 8 个；地址由你自己填写，应用不内置任何标记源'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final lines = controller.text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (lines.any((e) => SkipSubscription.normalizeUrl(e) == null)) {
      AnikumoDialog.showToast(message: S.t('地址无效，需要 http 或 https 链接'));
      return;
    }
    await SkipSubscription.saveUrls(lines);
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() => _busy = true);
    // B395 (#33): all sources merge once; disagreements
    // are listed, never silently overwritten.
    final report = await SkipSubscription.refreshAll();
    if (!mounted) return;
    setState(() => _busy = false);
    if (report.sourcesOk == 0) {
      AnikumoDialog.showToast(message: S.t('订阅更新失败，已保留原有标记'));
      return;
    }
    widget.onChanged();
    AnikumoDialog.showToast(message: S.f('订阅已更新，共 {} 条标记', [report.marks]));
    if (report.conflicts.isNotEmpty && mounted) {
      await _showConflicts(report);
    }
  }

  Future<void> _showConflicts(SkipMergeReport report) {
    final theme = Theme.of(context);
    String mark(dynamic e) =>
        S.f('片头 {} 秒 · 片尾 {} 秒', [e.opSeconds, e.edSeconds]);
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: theme.colorScheme.surface,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            children: [
              Text(
                S.f('{} 处标记冲突，已按最新保留', [report.conflicts.length]),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              for (final conflict in report.conflicts.take(50))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    conflict.title.isEmpty
                        ? '#${conflict.bangumiId}'
                        : conflict.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${S.t('保留')}：${mark(conflict.kept)}\n'
                    '${S.t('舍弃')}：${conflict.dropped.map(mark).join(' / ')}',
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = SkipSubscription.url;
    final urlCount = SkipSubscription.urls.length;
    // B387 (low): dirty stamp shows as never synced.
    final lastSyncText = formatLastSyncMs(SkipSubscription.lastSyncMs);
    final subtitle = url.isEmpty
        ? S.t('填写你自己的标记文件地址后，可一键同步片头片尾标记')
        : lastSyncText == null
        ? (urlCount > 1 ? S.f('共 {} 个订阅地址', [urlCount]) : url)
        : S.f('上次同步 {}', [lastSyncText]);
    return ListTile(
      leading: const Icon(AnikumoIcons.add_link_rounded),
      title: Text(S.t('标记订阅')),
      subtitle: Text(
        subtitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: S.t('编辑地址'),
            icon: const Icon(AnikumoIcons.edit_outlined),
            onPressed: _busy ? null : _editUrl,
          ),
          IconButton(
            tooltip: S.t('更新订阅'),
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(AnikumoIcons.refresh_rounded),
            onPressed: _busy || url.isEmpty ? null : _refresh,
          ),
        ],
      ),
    );
  }
}
