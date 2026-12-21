import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/news/rss_feed.dart';

/// Batch 326 (#15): dialogs/sheets for the news page —
/// add source, manage sources, read one item.
Future<({String name, String url})?> showAddNewsSourceDialog(
  BuildContext context,
) async {
  final nameController = TextEditingController();
  final urlController = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(S.t('添加资讯源')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: urlController,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: S.t('RSS / Atom 地址'),
              hintText: 'https://example.com/feed.xml',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: nameController,
            decoration: InputDecoration(labelText: S.t('名称（可选）')),
          ),
          const SizedBox(height: 8),
          Text(
            S.t('应用不内置任何资讯源，只拉取你自己添加的地址。'),
            style: Theme.of(dialogContext).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(S.t('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(S.t('添加')),
        ),
      ],
    ),
  );
  if (confirmed != true) return null;
  return (name: nameController.text, url: urlController.text);
}

Future<void> showManageNewsSourcesSheet(
  BuildContext context, {
  required List<NewsSource> sources,
  required Map<String, String> errors,
  required Future<void> Function(NewsSource source) onDelete,
}) async {
  var current = sources;
  await showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setSheetState) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(S.t('管理资讯源'))),
            for (final source in current)
              ListTile(
                title: Text(
                  source.name.isNotEmpty
                      ? source.name
                      : Uri.parse(source.url).host,
                ),
                subtitle: Text(
                  errors[source.url] ?? source.url,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  icon: const Icon(AnikumoIcons.delete_outline_rounded),
                  tooltip: S.t('删除'),
                  onPressed: () async {
                    current = [
                      for (final s in current)
                        if (s.url != source.url) s,
                    ];
                    setSheetState(() {});
                    await onDelete(source);
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

String newsMetaLine(NewsItem item) {
  final date = item.publishedAt;
  final dateText = date == null
      ? ''
      : '${date.year}-${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')} '
            '${date.hour.toString().padLeft(2, '0')}:'
            '${date.minute.toString().padLeft(2, '0')}';
  return [
    item.sourceName,
    dateText,
  ].where((part) => part.isNotEmpty).join(' · ');
}

Future<void> showNewsItemSheet(BuildContext context, NewsItem item) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.title,
              style: Theme.of(
                sheetContext,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              newsMetaLine(item),
              style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                color: Theme.of(sheetContext).colorScheme.outline,
              ),
            ),
            if (item.summary.isNotEmpty) ...[
              const SizedBox(height: 12),
              Flexible(child: SingleChildScrollView(child: Text(item.summary))),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                FilledButton.icon(
                  icon: const Icon(AnikumoIcons.open_in_new_rounded),
                  label: Text(S.t('在浏览器打开')),
                  onPressed: () async {
                    final uri = Uri.tryParse(item.link);
                    if (uri != null) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  icon: const Icon(AnikumoIcons.content_copy_rounded),
                  label: Text(S.t('复制链接')),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: item.link));
                    if (sheetContext.mounted) {
                      AnikumoDialog.showToast(
                        context: sheetContext,
                        message: S.t('链接已复制'),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
