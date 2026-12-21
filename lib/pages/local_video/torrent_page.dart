import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/torrent/torrent_engine.dart';
import 'package:anikumo/services/torrent/torrent_metadata.dart';
import 'package:anikumo/services/torrent/torrent_playback.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/format.dart';

/// Batch 306 (#4): magnet / BT stream-while-downloading.
///
/// Paste a magnet link or open a .torrent file, pick a
/// video file, and play it while pieces arrive
/// sequentially from that file's start. Progress, speed
/// and peer count are the engine's real numbers; pause
/// keeps data + bitfield on disk for resume, and a
/// completed file is materialized under
/// `<documents>/torrents/<name>/` as a plain local
/// video. Peer discovery is tracker-based (no DHT):
/// magnets without trackers use public fallback
/// trackers, and the external-downloader hand-off stays
/// available when a swarm cannot be reached.
class TorrentPage extends StatefulWidget {
  const TorrentPage({super.key});

  @override
  State<TorrentPage> createState() => _TorrentPageState();
}

class _TorrentPageState extends State<TorrentPage> {
  final List<TorrentTask> _tasks = [];
  Directory? _saveDirectory;
  bool _loading = true;
  // B347: clipboard/file-picker awaits left the add buttons
  // live, stacking dialogs and duplicate tasks for one hash.
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void dispose() {
    for (final task in _tasks) {
      unawaited(task.dispose());
    }
    super.dispose();
  }

  Future<Directory> _directory() async {
    if (_saveDirectory != null) return _saveDirectory!;
    final documents = await getApplicationDocumentsDirectory();
    final dir = Directory('${documents.path}/torrents');
    await dir.create(recursive: true);
    return _saveDirectory = dir;
  }

  Future<void> _restore() async {
    try {
      final dir = await _directory();
      await for (final entity in dir.list()) {
        if (entity is! Directory) continue;
        final task = await TorrentTask.restore(entity);
        if (task != null) _tasks.add(task);
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _addMagnet() async {
    if (_adding) return;
    _adding = true;
    try {
      await _addMagnetOnce();
    } finally {
      _adding = false;
    }
  }

  Future<void> _addMagnetOnce() async {
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final controller = TextEditingController(
      text: (clipboard?.text ?? '').trim().startsWith('magnet:')
          ? clipboard!.text!.trim()
          : '',
    );
    final link = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('添加磁力链接')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'magnet:?xt=urn:btih:...',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              S.t(
                '请确认你对下载内容拥有合法使用权。边下边播走 tracker 找 peer，无 tracker 的磁力会用公共 tracker。',
              ),
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text(S.t('开始')),
          ),
        ],
      ),
    );
    if (link == null || link.isEmpty) return;
    final magnet = MagnetLink.parse(link);
    if (magnet == null) {
      AnikumoDialog.showToast(message: S.t('不是可识别的磁力链接'));
      return;
    }
    final task = TorrentTask.fromMagnet(
      magnet,
      saveDirectory: await _directory(),
    );
    if (_tasks.any((t) => t.taskDirectory.path == task.taskDirectory.path)) {
      AnikumoDialog.showToast(message: S.t('这个任务已经在列表里了'));
      return;
    }
    setState(() => _tasks.insert(0, task));
    await task.start();
  }

  Future<void> _addTorrentFile() async {
    if (_adding) return;
    _adding = true;
    try {
      await _addTorrentFileOnce();
    } finally {
      _adding = false;
    }
  }

  Future<void> _addTorrentFileOnce() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['torrent'],
      withData: true,
    );
    final bytes = picked?.files.singleOrNull?.bytes;
    if (bytes == null) return;
    try {
      final task = TorrentTask.fromTorrentFile(
        bytes,
        saveDirectory: await _directory(),
      );
      if (_tasks.any((t) => t.taskDirectory.path == task.taskDirectory.path)) {
        AnikumoDialog.showToast(message: S.t('这个任务已经在列表里了'));
        return;
      }
      setState(() => _tasks.insert(0, task));
      await task.start();
    } on FormatException catch (e) {
      AnikumoDialog.showToast(message: S.f('种子文件无法解析：{}', [e.message]));
    }
  }

  Future<void> _play(TorrentTask task, TorrentProgress progress) async {
    final metadata = progress.metadata;
    final file = progress.selectedFile;
    if (metadata == null || file == null) return;
    final url = await task.streamUrlFor(file);
    if (!mounted) return;
    await context.pushNamed(
      '/video/',
      arguments: buildTorrentArgs(
        task: task,
        metadata: metadata,
        file: file,
        streamUrl: url,
      ),
    );
  }

  Future<void> _delete(TorrentTask task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('删除这个任务？')),
        content: Text(S.t('已下载的数据会一并删除。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _tasks.remove(task));
    await task.dispose(deleteFiles: true);
  }

  String _stateLabel(TorrentProgress progress) => switch (progress.state) {
    TorrentTaskState.fetchingMetadata => S.t('正在获取种子信息…'),
    TorrentTaskState.downloading => S.t('下载中'),
    TorrentTaskState.seeding => S.t('已完成 · 做种中'),
    TorrentTaskState.paused => S.t('已暂停'),
    TorrentTaskState.error => S.f('出错：{}', [progress.errorMessage ?? '']),
  };

  Widget _taskCard(TorrentTask task) {
    return ValueListenableBuilder<TorrentProgress>(
      valueListenable: task.progress,
      builder: (context, progress, _) {
        final metadata = progress.metadata;
        final theme = Theme.of(context);
        return Card(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  metadata?.name ?? S.t('磁力链接'),
                  style: theme.textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    _stateLabel(progress),
                    if (metadata != null)
                      '${formatBytes(progress.downloadedBytes)} / '
                          '${formatBytes(metadata.totalLength)}',
                    if (progress.state == TorrentTaskState.downloading)
                      formatSpeed(progress.downloadSpeedBps),
                    if (progress.connectedPeers > 0)
                      S.f('{} 个 peer', [progress.connectedPeers]),
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: metadata == null ? null : progress.fraction,
                ),
                if (metadata != null && metadata.files.length > 1) ...[
                  const SizedBox(height: 8),
                  DropdownButton<TorrentFileEntry>(
                    isExpanded: true,
                    value: progress.selectedFile,
                    items: [
                      for (final file in metadata.files)
                        DropdownMenuItem(
                          value: file,
                          child: Text(
                            '${file.path} (${formatBytes(file.length)})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (file) {
                      if (file != null) task.selectFile(file);
                    },
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: metadata == null
                          ? null
                          : () => unawaited(_play(task, progress)),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(S.t('边下边播')),
                    ),
                    if (progress.state == TorrentTaskState.paused)
                      OutlinedButton(
                        onPressed: () => unawaited(task.resume()),
                        child: Text(S.t('继续')),
                      )
                    else
                      OutlinedButton(
                        onPressed: () => unawaited(task.pause()),
                        child: Text(S.t('暂停')),
                      ),
                    OutlinedButton(
                      onPressed: () => unawaited(_delete(task)),
                      child: Text(S.t('删除')),
                    ),
                    if (metadata == null)
                      OutlinedButton(
                        onPressed: () async {
                          final uri = Uri.parse(
                            'magnet:?xt=urn:btih:'
                            '${task.taskDirectory.path.split('/').last}',
                          );
                          final opened = await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                          if (!opened) {
                            AnikumoDialog.showToast(message: S.t('没有可用的外部下载器'));
                          }
                        },
                        child: Text(S.t('用外部下载器打开')),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: SysAppBar(
          title: Text(S.t('磁力边下边播')),
          backgroundColor: ImmersivePalette.background,
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => unawaited(_addMagnet()),
                            icon: const Icon(Icons.link_rounded),
                            label: Text(S.t('粘贴磁力链接')),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => unawaited(_addTorrentFile()),
                            icon: const Icon(Icons.file_open_outlined),
                            label: Text(S.t('打开种子文件')),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _tasks.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                S.t('还没有任务。粘贴磁力链接或打开 .torrent 文件，选好视频就能边下边播。'),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : ListView(
                            children: [
                              for (final task in _tasks) _taskCard(task),
                            ],
                          ),
                  ),
                ],
              ),
      ),
    );
  }
}
