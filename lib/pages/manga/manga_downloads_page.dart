import 'package:anikumo/services/i18n/app_strings.dart';
import 'dart:io';
import 'package:anikumo/utils/tap_debouncer.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/motion_kit.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/pages/manga/manga_widgets.dart';
import 'package:anikumo/services/manga/manga_api.dart';
import 'package:anikumo/services/manga/manga_cbz_export.dart';
import 'package:anikumo/services/manga/manga_chapter_export.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/manga/manga_read_cleanup.dart';
import 'package:anikumo/services/manga/manga_features.dart';
import 'package:anikumo/services/download/download_gate.dart';
import 'package:anikumo/services/manga/manga_download_queue.dart';
import 'package:anikumo/services/network/metered_network_service.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/pages/manga/manga_offline_pack_actions.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import '../../utils/error_message.dart';

/// Downloaded chapters (batch 15, M1): list, open, delete.
class MangaDownloadsPage extends StatefulWidget {
  const MangaDownloadsPage({super.key});

  @override
  State<MangaDownloadsPage> createState() => _MangaDownloadsPageState();
}

class _MangaDownloadsPageState extends State<MangaDownloadsPage> {
  List<MangaDownloadEntry> _entries = const [];
  int _sizeBytes = 0;
  bool _loading = true;

  /// B367: one export/import at a time — double taps
  /// used to stack save dialogs and run two pack
  /// imports over the same chapter directories.
  bool _fileActionBusy = false;

  Future<void> _runFileAction(Future<void> Function() action) async {
    if (_fileActionBusy) return;
    setState(() => _fileActionBusy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _fileActionBusy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await MangaDownloadStore.loadIndex();
    final size = await MangaDownloadStore.totalSizeBytes();
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _sizeBytes = size;
      _loading = false;
    });
  }

  String get _sizeLabel {
    final mb = _sizeBytes / (1024 * 1024);
    return mb >= 100
        ? '${mb.toStringAsFixed(0)} MB'
        : '${mb.toStringAsFixed(1)} MB';
  }

  /// Batch 234 （章节导出 pack): pack one downloaded
  /// chapter into a CBZ and let the user save it.
  Future<void> _exportEntry(MangaDownloadEntry entry) =>
      _runFileAction(() => _exportEntryInner(entry));

  Future<void> _exportEntryInner(MangaDownloadEntry entry) async {
    final pages = await MangaDownloadStore.localPages(
      entry.source,
      entry.mangaId,
      entry.chapterId,
    );
    if (pages == null || pages.isEmpty) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('这一话的本地文件不完整，无法导出'));
      }
      return;
    }
    final bytesList = <Uint8List>[];
    for (final page in pages) {
      final path = Uri.parse(page.url).toFilePath();
      bytesList.add(await File(path).readAsBytes());
    }
    final cbz = buildCbzBytes(bytesList);
    final saved = await FilePicker.platform.saveFile(
      dialogTitle: S.t('保存 CBZ'),
      fileName: cbzFileName(entry.mangaTitle, entry.chapterLabel),
      bytes: cbz,
    );
    if (mounted && saved != null) {
      AnikumoDialog.showToast(message: S.f('已导出 {} 页', [bytesList.length]));
    }
  }

  /// Batch 279 (#10): the local page bytes of one entry,
  /// or null (with a toast) when the files are unusable.
  /// B375: also reports how many page files were
  /// missing/unreadable, so exports can state the
  /// missing-page count instead of failing whole or
  /// silently shipping a chapter with holes.
  Future<({List<Uint8List> bytes, int missingPages})?> _entryPageBytes(
    MangaDownloadEntry entry,
  ) async {
    final pages = await MangaDownloadStore.localPages(
      entry.source,
      entry.mangaId,
      entry.chapterId,
    );
    if (pages == null || pages.isEmpty) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('这一话的本地文件不完整，无法导出'));
      }
      return null;
    }
    final bytesList = <Uint8List>[];
    var missing = 0;
    for (final page in pages) {
      try {
        final path = Uri.parse(page.url).toFilePath();
        bytesList.add(await File(path).readAsBytes());
      } catch (_) {
        missing++;
      }
    }
    if (bytesList.isEmpty) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('这一话的本地文件不完整，无法导出'));
      }
      return null;
    }
    return (bytes: bytesList, missingPages: missing);
  }

  void _toastMissingPages(int missingPages) {
    if (missingPages <= 0 || !mounted) return;
    AnikumoDialog.showToast(
      message: S.f('有 {} 页本地文件缺失或损坏，导出中已跳过', [missingPages]),
    );
  }

  /// Batch 279 (#10): save [bytes] through the same
  /// save-file flow as the film favorites export (the
  /// picker writes on mobile; desktop gets the bytes
  /// written to the picked path explicitly).
  /// B374 (#40): returns whether the file was saved —
  /// false when the user cancels the picker (or saving
  /// fails), so segmented exports can stop. Callers that
  /// save a single file ignore the result.
  Future<bool> _saveExport(
    MangaDownloadEntry entry, {
    required String dialogTitle,
    required String fileName,
    required String extension,
    required Uint8List bytes,
    required int pageCount,
  }) async {
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: dialogTitle,
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [extension],
        bytes: bytes,
      );
      if (path != null && !Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsBytes(bytes);
      }
      if (mounted && path != null) {
        AnikumoDialog.showToast(message: S.f('已导出 {} 页', [pageCount]));
      }
      return path != null;
    } catch (e) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.f('导出失败：{}', [friendlyError(e)]));
      }
      return false;
    }
  }

  Future<void> _exportEntryPdf(MangaDownloadEntry entry) =>
      _runFileAction(() => _exportEntryPdfInner(entry));

  Future<void> _exportEntryPdfInner(MangaDownloadEntry entry) async {
    final loaded = await _entryPageBytes(entry);
    if (loaded == null) return;
    final bytesList = loaded.bytes;
    _toastMissingPages(loaded.missingPages);
    final pdf = await buildChapterPdfBytes(bytesList);
    await _saveExport(
      entry,
      dialogTitle: S.t('保存 PDF'),
      fileName: chapterExportFileName(
        entry.mangaTitle,
        entry.chapterLabel,
        'pdf',
      ),
      extension: 'pdf',
      bytes: pdf,
      pageCount: bytesList.length,
    );
  }

  Future<void> _exportEntryLongImage(MangaDownloadEntry entry) =>
      _runFileAction(() => _exportEntryLongImageInner(entry));

  Future<void> _exportEntryLongImageInner(MangaDownloadEntry entry) async {
    final loaded = await _entryPageBytes(entry);
    if (loaded == null) return;
    final bytesList = loaded.bytes;
    // B374 (#40): segmented stitch — a long chapter
    // becomes several near-full-resolution strips
    // instead of one shrunken image. B375: the report
    // variant counts undecodable pages so missing
    // pages are stated, not silently dropped.
    final report = await compute(buildLongImageSegmentsReport, bytesList);
    final segments = report.segments;
    _toastMissingPages(loaded.missingPages + report.skippedPages);
    if (segments.isEmpty) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('这一话的本地文件不完整，无法导出'));
      }
      return;
    }
    final baseName = chapterExportFileName(
      entry.mangaTitle,
      entry.chapterLabel,
      'jpg',
    );
    if (segments.length == 1) {
      await _saveExport(
        entry,
        dialogTitle: S.t('保存长图'),
        fileName: baseName,
        extension: 'jpg',
        bytes: segments.single,
        pageCount: report.decodedPages,
      );
      return;
    }
    final dot = baseName.lastIndexOf('.');
    for (var i = 0; i < segments.length; i++) {
      if (!mounted) return;
      AnikumoDialog.showToast(
        message: S.f('长图共 {} 段，正在保存第 {} 段', [segments.length, i + 1]),
      );
      final saved = await _saveExport(
        entry,
        dialogTitle: S.t('保存长图'),
        // Segment number before the extension: -1/-2…
        fileName:
            '${baseName.substring(0, dot)}-${i + 1}${baseName.substring(dot)}',
        extension: 'jpg',
        bytes: segments[i],
        pageCount: report.decodedPages,
      );
      if (!saved) {
        // Cancelled (or failed): stop, keep the segments
        // already saved, skip the rest.
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('已取消保存剩余分段'));
        }
        return;
      }
    }
  }

  bool _cleaning = false;

  /// B376: destructive download deletion always asks
  /// first, and the copy says the local files go too —
  /// a misclick used to delete a chapter (or everything)
  /// with no way back.
  Future<bool> _confirmDelete(String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t(title)),
        content: Text(message),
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
    return ok == true;
  }

  Future<void> _deleteEntry(MangaDownloadEntry entry) async {
    final ok = await _confirmDelete(
      '删除这一话下载？',
      S.f('将删除《{}》{} 的已下载文件，释放的空间不可恢复；需要时可重新下载。', [
        entry.mangaTitle,
        entry.chapterLabel,
      ]),
    );
    if (!ok) return;
    await MangaDownloadStore.deleteEntry(entry);
    await _load();
  }

  Future<void> _clearAllDownloads() async {
    final ok = await _confirmDelete(
      '清空全部下载？',
      S.f('将删除全部 {} 话已下载漫画的文件（共 {}），不可恢复；需要时可重新下载。', [
        _entries.length,
        _sizeLabel,
      ]),
    );
    if (!ok) return;
    await MangaDownloadStore.clearAll();
    await _load();
    if (mounted) {
      AnikumoDialog.showToast(message: S.t('已清空全部下载'));
    }
  }

  static String _formatSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    return mb >= 100
        ? '${mb.toStringAsFixed(0)} MB'
        : '${mb.toStringAsFixed(1)} MB';
  }

  /// Batch 279 (#9): delete every downloaded chapter the
  /// reading progress says is finished. The chapter
  /// order comes from the source when reachable; without
  /// it only the currently-open chapter's own completion
  /// counts (see manga_read_cleanup.dart).
  Future<void> _cleanupReadChapters() async {
    if (_cleaning) return;
    setState(() => _cleaning = true);
    try {
      final entries = await MangaDownloadStore.loadIndex();
      final progress = MangaLibraryStore.loadProgressMap();
      final orders = <String, List<String>>{};
      final seen = <String>{};
      for (final entry in entries) {
        final key = '${entry.source}:${entry.mangaId}';
        if (!seen.add(key) || !progress.containsKey(key)) continue;
        try {
          final chapters = await MangaApi.fetchChapters(
            MangaItem(
              id: entry.mangaId,
              title: entry.mangaTitle,
              description: '',
              coverUrl: entry.coverUrl,
              author: '',
              status: '',
              year: null,
              tags: const [],
              source: entry.source,
            ),
          );
          orders[key] = [for (final c in chapters) c.id];
        } catch (_) {
          orders[key] = const [];
        }
      }
      final read = readDownloadedChapters(
        entries: entries,
        progressByKey: progress,
        chapterOrderByMangaKey: orders,
      );
      if (read.isEmpty) {
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('没有已读完的下载章节'));
        }
        return;
      }
      var bytes = 0;
      for (final entry in read) {
        bytes += await MangaDownloadStore.entrySizeBytes(entry);
      }
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(S.t('清理已读章节')),
          content: Text(
            S.f('将删除 {} 话已读章节的已下载文件，可释放约 {}，不可恢复。', [
              read.length,
              _formatSize(bytes),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(S.t('取消')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(S.t('删除')),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      for (final entry in read) {
        await MangaDownloadStore.deleteEntry(entry);
      }
      await _load();
      if (mounted) {
        AnikumoDialog.showToast(
          message: S.f('已清理 {} 话，释放约 {}', [read.length, _formatSize(bytes)]),
        );
      }
    } finally {
      if (mounted) setState(() => _cleaning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('下载管理')),
        actions: [
          // B356 (#30): whole-manga offline pack.
          IconButton(
            icon: const Icon(AnikumoIcons.upload_file_outlined),
            tooltip: S.t('导入整本离线包'),
            onPressed: _fileActionBusy
                ? null
                : () => _runFileAction(() async {
                    if (await importMangaPack(context)) await _load();
                  }),
          ),
          if (_entries.isNotEmpty)
            IconButton(
              icon: const Icon(AnikumoIcons.folder_zip_outlined),
              tooltip: S.t('导出整本离线包'),
              onPressed: _fileActionBusy
                  ? null
                  : () => _runFileAction(
                      () => exportMangaPack(context, _entries),
                    ),
            ),
          // Batch 279 (#9): one-tap cleanup of read chapters.
          if (_entries.isNotEmpty)
            IconButton(
              icon: const Icon(AnikumoIcons.cleaning_services_outlined),
              tooltip: S.t('清理已读章节'),
              onPressed: _cleaning ? null : _cleanupReadChapters,
            ),
          if (_entries.isNotEmpty)
            IconButton(
              icon: const Icon(AnikumoIcons.delete_sweep_outlined),
              tooltip: S.t('清空全部下载'),
              onPressed: _clearAllDownloads,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                _buildQueueSection(context),
                if (_entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 48, 16, 16),
                    child: Column(
                      children: [
                        Text(
                          S.t('还没有下载的章节\n在漫画详情页点章节旁的下载按钮'),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () => context.pushNamed('/manga/'),
                          child: Text(S.t('去漫画专区')),
                        ),
                      ],
                    ),
                  )
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      S.f('共 {} 话 · 占用 {}', [_entries.length, _sizeLabel]),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  for (var i = 0; i < _entries.length; i++)
                    SlideInX(
                      delay: Duration(milliseconds: i * 40),
                      child: ListTile(
                        leading: MangaCover(
                          sourceId: _entries[i].source,
                          url: _entries[i].coverUrl,
                          width: 40,
                          height: 56,
                          repairKey:
                              'manga:${_entries[i].source}:${_entries[i].mangaId}',
                        ),
                        title: Text(
                          '${_entries[i].mangaTitle} · ${_entries[i].chapterLabel}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          S.f('{} 页 · {}', [
                            _entries[i].pageCount,
                            _entries[i].source,
                          ]),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Batch 234 （章节导出 pack).
                            if (MangaFeatures.isInstalled(
                              MangaFeatures.cbzExportId,
                            ))
                              IconButton(
                                icon: const Icon(
                                  AnikumoIcons.folder_zip_outlined,
                                ),
                                tooltip: S.t('导出 CBZ'),
                                onPressed: _fileActionBusy
                                    ? null
                                    : () => _exportEntry(_entries[i]),
                              ),
                            // Batch 279 (#10): PDF / long-image export.
                            PopupMenuButton<String>(
                              icon: const Icon(AnikumoIcons.ios_share_rounded),
                              tooltip: S.t('导出'),
                              onSelected: (value) {
                                if (value == 'pdf') {
                                  _exportEntryPdf(_entries[i]);
                                } else if (value == 'long') {
                                  _exportEntryLongImage(_entries[i]);
                                }
                              },
                              itemBuilder: (context) => [
                                PopupMenuItem(
                                  value: 'pdf',
                                  child: Text(S.t('导出 PDF')),
                                ),
                                PopupMenuItem(
                                  value: 'long',
                                  child: Text(S.t('导出长图')),
                                ),
                              ],
                            ),
                            IconButton(
                              icon: const Icon(AnikumoIcons.delete_outline),
                              tooltip: S.t('删除这一话'),
                              onPressed: () => _deleteEntry(_entries[i]),
                            ),
                          ],
                        ),
                        onTap: () {
                          if (TapDebouncer.accept(
                            'manga:${_entries[i].source}:${_entries[i].mangaId}',
                          )) {
                            context.pushNamed(
                              '/manga/detail',
                              arguments: MangaItem(
                                id: _entries[i].mangaId,
                                title: _entries[i].mangaTitle,
                                description: '',
                                coverUrl: _entries[i].coverUrl,
                                author: '',
                                status: '',
                                year: null,
                                tags: const [],
                                source: _entries[i].source,
                              ),
                            );
                          }
                        },
                      ),
                    ),
                ],
              ],
            ),
    );
  }

  /// Batch 271: the live download queue — progress for
  /// running chapters, cancel for waiting ones, and a
  /// pause switch that stops new chapters from starting
  /// (a chapter already downloading finishes; its pages
  /// resume cheaply if retried).
  Widget _buildQueueSection(BuildContext context) {
    final queue = MangaDownloadQueue.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([queue, MeteredNetworkService.listenable]),
      builder: (context, _) {
        final jobs = queue.jobs;
        if (jobs.isEmpty) return const SizedBox.shrink();
        final theme = Theme.of(context);
        // Batch 282 (#25): the Wi-Fi-only gate is
        // holding queued chapters on a metered network.
        final wifiHeld =
            DownloadGate.blockedNow() &&
            jobs.any((job) => job.status == MangaDownloadJobStatus.queued);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (wifiHeld)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  S.t('仅 Wi-Fi 下载已开启：当前是移动网络，排队任务将在 Wi-Fi 下继续'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(S.t('下载队列'), style: theme.textTheme.titleSmall),
                  ),
                  TextButton.icon(
                    onPressed: () => queue.setPaused(!queue.paused),
                    icon: Icon(
                      queue.paused
                          ? AnikumoIcons.play_arrow_rounded
                          : AnikumoIcons.pause_rounded,
                      size: 18,
                    ),
                    label: Text(queue.paused ? S.t('继续') : S.t('暂停队列')),
                  ),
                  if (jobs.any((job) => job.isFinished))
                    TextButton(
                      onPressed: () {
                        queue.clearFinished();
                        _load();
                      },
                      child: Text(S.t('清除已完成')),
                    ),
                ],
              ),
            ),
            for (final job in jobs)
              if (job.status != MangaDownloadJobStatus.queued)
                ListTile(
                  dense: true,
                  title: Text(
                    '${job.manga.title} · ${job.chapter.displayLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: job.status == MangaDownloadJobStatus.downloading
                      ? LinearProgressIndicator(value: job.progress)
                      : Text(_jobStatusLabel(job.status)),
                ),
            // Batch 300 (#21): queued chapters drag-reorder
            // and pin-to-front; running ones are untouched.
            if (queue.queuedJobs.isNotEmpty)
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: queue.queuedJobs.length,
                onReorderItem: queue.reorderQueued,
                itemBuilder: (context, index) {
                  final job = queue.queuedJobs[index];
                  return ListTile(
                    key: ValueKey(job.key),
                    dense: true,
                    title: Text(
                      '${job.manga.title} · ${job.chapter.displayLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(_jobStatusLabel(job.status)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(
                            AnikumoIcons.vertical_align_top_rounded,
                          ),
                          tooltip: S.t('优先下载'),
                          onPressed: index == 0
                              ? null
                              : () => queue.prioritize(job),
                        ),
                        IconButton(
                          icon: const Icon(AnikumoIcons.close_rounded),
                          tooltip: S.t('取消'),
                          onPressed: () => queue.cancelQueued(job),
                        ),
                        const Icon(AnikumoIcons.drag_indicator_rounded),
                      ],
                    ),
                  );
                },
              ),
            const Divider(height: 1),
          ],
        );
      },
    );
  }

  String _jobStatusLabel(MangaDownloadJobStatus status) {
    return switch (status) {
      MangaDownloadJobStatus.queued => S.t('排队中'),
      MangaDownloadJobStatus.downloading => S.t('下载中'),
      MangaDownloadJobStatus.done => S.t('已完成'),
      MangaDownloadJobStatus.failed => S.t('下载失败'),
      MangaDownloadJobStatus.cancelled => S.t('已取消'),
    };
  }
}

/// Reading statistics (batch 15, M6).
class MangaStatsPage extends StatelessWidget {
  const MangaStatsPage({super.key});

  String _duration(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    if (hours > 0) return S.f('{} 小时 {} 分', [hours, minutes]);
    if (minutes > 0) return S.f('{} 分钟', [minutes]);
    return S.f('{} 秒', [seconds]);
  }

  @override
  Widget build(BuildContext context) {
    final stats = MangaStatsStore.load();
    final now = DateTime.now();
    final numberStyle = Theme.of(
      context,
    ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700);
    Widget textRow(String label, String value) => ListTile(
      title: Text(label),
      trailing: Text(value, style: numberStyle),
    );
    Widget countRow(String label, int value, String unit) => ListTile(
      title: Text(label),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CountUpNumber(value: value, style: numberStyle),
          Text(unit, style: numberStyle),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(S.t('阅读数据'))),
      body: ListView(
        children: [
          textRow(S.t('累计阅读时长'), _duration(stats.secondsRead)),
          textRow(S.t('今日阅读'), _duration(stats.secondsOn(now))),
          textRow(S.t('近 7 天阅读'), _duration(stats.secondsInLastWeek(now))),
          countRow(S.t('读完话数'), stats.chaptersFinished, S.t(' 话')),
          countRow(S.t('翻页总数'), stats.pagesRead, S.t(' 页')),
        ],
      ),
    );
  }
}
