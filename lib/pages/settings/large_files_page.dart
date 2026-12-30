import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/large_files.dart';
import 'package:anikumo/services/storage/library_housekeeping.dart';

/// B359 (#42): largest-files ranking. Deletion is per item
/// with confirmation; favorites/progress are never in scope
/// (see LargeFiles root guard).
class LargeFilesPage extends StatefulWidget {
  const LargeFilesPage({super.key});

  @override
  State<LargeFilesPage> createState() => _LargeFilesPageState();
}

class _LargeFilesPageState extends State<LargeFilesPage> {
  late Future<List<LargeFileEntry>> _future = LargeFiles.scan();

  static String _categoryLabel(String id) => switch (id) {
    'animeDownloads' => '动漫下载',
    'mangaDownloads' => '漫画下载',
    'filmDownloads' => '影视下载',
    'imageCache' => '图片缓存',
    'playbackScratch' => '播放与临时缓存',
    'subtitleCache' => '字幕译文缓存',
    'backups' => '自动备份',
    'logs' => '日志',
    _ => id,
  };

  Future<void> _delete(LargeFileEntry entry) async {
    final confirmed = await AnikumoDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(AnikumoIcons.delete_outline_rounded),
        title: Text(S.t('删除这个文件？')),
        content: Text(
          '${entry.name}\n${formatBytes(entry.bytes)} · '
          '${S.t(_categoryLabel(entry.categoryId))}\n\n'
          '${S.t('只删除这一个文件，收藏与观看进度不会受影响。下载类文件删除后需重新下载。')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await LargeFiles.deleteEntry(entry);
    if (!mounted) return;
    AnikumoDialog.showToast(
      context: context,
      message: ok ? S.t('已删除') : S.t('删除失败，文件可能已被移除'),
    );
    if (ok) setState(() => _future = LargeFiles.scan());
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('大文件排行')),
      body: FutureBuilder<List<LargeFileEntry>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          // B379: a failed scan used to fall through to the
          // empty state ("没有找到…"), hiding the error.
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(AnikumoIcons.error_outline_rounded, size: 40),
                    const SizedBox(height: 12),
                    Text(
                      S.t('扫描大文件失败'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${snapshot.error}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () =>
                          setState(() => _future = LargeFiles.scan()),
                      icon: const Icon(AnikumoIcons.refresh_rounded),
                      label: Text(S.t('重试')),
                    ),
                  ],
                ),
              ),
            );
          }
          final entries = snapshot.data ?? const <LargeFileEntry>[];
          if (entries.isEmpty) {
            return Center(child: Text(S.t('没有找到可统计的大文件')));
          }
          return ListView.builder(
            itemCount: entries.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    S.t('按大小排列应用内的下载、缓存与备份文件；逐项确认后删除，收藏与进度不动。'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                );
              }
              final entry = entries[index - 1];
              return ListTile(
                leading: CircleAvatar(child: Text('$index')),
                title: Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${formatBytes(entry.bytes)} · ${S.t(_categoryLabel(entry.categoryId))}',
                ),
                trailing: IconButton(
                  tooltip: S.t('删除'),
                  icon: const Icon(AnikumoIcons.delete_outline_rounded),
                  onPressed: () => _delete(entry),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
