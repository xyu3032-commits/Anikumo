import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:path/path.dart' as p;

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/pages/local_video/local_poster_wall.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/local_media/custom_poster_source.dart';
import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/local_media/local_video_posters.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/format.dart';

/// Batch 294 (#1): the local video library — files the
/// user picked individually plus remembered folders that
/// rescan on every open. Tapping a row plays it through
/// the shared player page (the whole playable list is the
/// playlist); progress is remembered per file path.
class LocalVideoPage extends StatefulWidget {
  const LocalVideoPage({super.key, this.store});

  /// Injectable for tests; production uses the settings
  /// box backed store.
  final LocalVideoLibraryStore? store;

  @override
  State<LocalVideoPage> createState() => _LocalVideoPageState();
}

class _LocalVideoPageState extends State<LocalVideoPage> {
  late final LocalVideoLibraryStore _store =
      widget.store ?? LocalVideoLibraryStore();

  List<LocalVideoEntry> _entries = const [];
  List<String> _folders = const [];
  bool _loading = true;
  bool _posterWall = false;
  late final _scraper = LocalPosterScraper(LocalPosterCache());
  List<LocalPosterGroup> _groups = const [];

  Future<void> _openGroup(LocalPosterGroup group) async {
    await context.pushNamed(
      '/local-video/posters',
      arguments: (group, _scraper, _store),
    );
    if (mounted) setState(() {});
  }

  Future<void> _toggleWall() async {
    setState(() => _posterWall = !_posterWall);
    try {
      await GStorage.putSetting(
        SettingsKeys.localPosterWallEnabled,
        _posterWall,
      );
    } catch (_) {
      /* Keep the in-session selection. */
    }
  }

  Future<void> _clearPosters() async {
    try {
      await _scraper.clear(_groups);
    } catch (_) {
      if (mounted) AnikumoDialog.showToast(message: S.t('无法保存海报设置'));
    }
    if (mounted) setState(() {});
  }

  /// B391 (#11): fill/clear the custom scrape source.
  Future<void> _editScrapeSource() async {
    final controller = TextEditingController(text: CustomPosterSource.url);
    final result = await showDialog<String>(
      context: context,
      // B396 (#5): surface pinned dark below, so wrap the
      // content in the immersive theme too — the captured
      // app theme can be light (dark ink on dark surface).
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: Builder(
          builder: (dialogContext) => AlertDialog(
            backgroundColor: ImmersivePalette.background,
            title: Text(S.t('自填刮削源')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  decoration: InputDecoration(
                    hintText: 'https://example.com/search?q={query}',
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  S.t(
                    '地址返回 JSON 列表（title/poster/year/summary），{query} 会替换为作品名；不接受带账号密码的地址，留空清除。',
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
                    Navigator.of(dialogContext).pop(controller.text),
                child: Text(S.t('保存')),
              ),
            ],
          ),
        ),
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    final ok = await CustomPosterSource.saveUrl(result);
    if (!mounted) return;
    AnikumoDialog.showToast(message: ok ? S.t('刮削源已保存') : S.t('地址无效，未保存'));
    if (ok) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    try {
      _posterWall = GStorage.getSetting(SettingsKeys.localPosterWallEnabled);
    } catch (_) {
      /* Default to the original file list. */
    }
    unawaited(_reload());
  }

  Future<void> _reload() async {
    if (mounted) setState(() => _loading = true);
    try {
      final entries = await _store.loadEntries();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _groups = groupLocalPosters(entries);
        _folders = _store.load().folders;
        _loading = false;
      });
    } catch (e) {
      AnikumoLogger().w('LocalVideo: load failed', error: e);
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _batchMatching = false;

  /// B382 (#12): batch metadata matching — scan every
  /// unmatched group, preview the chosen candidate per
  /// group, apply only the confirmed ones.
  Future<void> _batchMatch() async {
    if (_batchMatching) return;
    final unmatched = [
      for (final g in _groups)
        if (_scraper.cache.get(g.key) == null) g,
    ];
    if (unmatched.isEmpty) {
      AnikumoDialog.showToast(message: S.t('全部本地作品都已匹配'));
      return;
    }
    setState(() => _batchMatching = true);
    final proposals = <(LocalPosterGroup, LocalPosterMatch)>[];
    var failed = 0;
    try {
      for (final group in unmatched) {
        try {
          final candidates = await _scraper.search(group.title);
          final match = chooseLocalPoster(
            group.title,
            candidates,
            episodic: group.episodes.any((e) => e.name.episode != null),
            year: group.episodes
                .map((e) => e.name.year)
                .whereType<int>()
                .firstOrNull,
          );
          if (match != null) {
            proposals.add((group, match));
          } else {
            failed++;
          }
        } catch (_) {
          failed++;
        }
      }
    } finally {
      if (mounted) setState(() => _batchMatching = false);
    }
    if (!mounted) return;
    if (proposals.isEmpty) {
      AnikumoDialog.showToast(message: S.f('未找到可确认的匹配（{} 组未匹配）', [failed]));
      return;
    }
    final selected = {for (final p in proposals) p.$1.key};
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(S.t('批量匹配元数据')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    S.f('扫描 {} 组，{} 组有候选，{} 组未匹配。勾选后确认应用：', [
                      unmatched.length,
                      proposals.length,
                      failed,
                    ]),
                  ),
                  for (final (group, match) in proposals)
                    CheckboxListTile(
                      value: selected.contains(group.key),
                      onChanged: (v) => setLocal(() {
                        if (v ?? false) {
                          selected.add(group.key);
                        } else {
                          selected.remove(group.key);
                        }
                      }),
                      title: Text(group.title),
                      subtitle: Text(
                        '${match.title}${match.year != null ? ' (${match.year})' : ''}',
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(S.t('确认应用')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    var applied = 0;
    var applyFailed = 0;
    for (final (group, match) in proposals) {
      if (!selected.contains(group.key)) continue;
      // B387 (low): one group's save failure must not
      // abort the rest of the batch.
      try {
        await _scraper.setManually(group, match);
        applied++;
      } catch (_) {
        applyFailed++;
      }
    }
    if (mounted) {
      setState(() {});
      AnikumoDialog.showToast(
        message: applyFailed == 0
            ? S.f('已应用 {} 组元数据匹配', [applied])
            : S.f('已应用 {} 组元数据匹配，{} 组失败', [applied, applyFailed]),
      );
    }
  }

  Future<void> _importFiles() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: localVideoExtensions.toList(),
        allowMultiple: true,
      );
      if (picked == null) return;
      final paths = [
        for (final file in picked.files)
          if (file.path != null) file.path!,
      ];
      if (paths.isEmpty) {
        // Some platforms hand back content URIs without a
        // real path; there is nothing playable to register.
        AnikumoDialog.showToast(message: S.t('未能获取文件路径，无法导入'));
        return;
      }
      final added = _store.addImported(paths);
      await _reload();
      // B425: silent no-op imports (duplicate / non-video)
      // and picker cache copies are called out, not hidden.
      if (added == 0) {
        AnikumoDialog.showToast(message: S.t('没有新增视频，可能已导入或格式不支持'));
      } else if (paths.any((e) => e.contains('/cache/file_picker/'))) {
        AnikumoDialog.showToast(
          message: S.f('已导入 {} 个视频（系统副本，清理缓存后可能失效）', [added]),
        );
      } else {
        AnikumoDialog.showToast(message: S.f('已导入 {} 个视频', [added]));
      }
    } catch (e) {
      AnikumoLogger().w('LocalVideo: import failed', error: e);
      AnikumoDialog.showToast(message: S.t('导入失败，请重试'));
    }
  }

  Future<void> _addFolder() async {
    try {
      final folder = await FilePicker.platform.getDirectoryPath();
      if (folder == null) return;
      _store.addFolder(folder);
      await _reload();
      // B425: a folder that scans to zero is usually a
      // permission problem, not an empty folder — say so.
      final fromFolder = _entries
          .where((e) => e.path.startsWith(folder))
          .length;
      if (fromFolder == 0) {
        AnikumoDialog.showToast(message: S.t('该文件夹未扫到视频，可能无读取权限或没有支持的格式'));
      }
    } catch (e) {
      AnikumoLogger().w('LocalVideo: add folder failed', error: e);
      AnikumoDialog.showToast(message: S.t('添加文件夹失败，请重试'));
    }
  }

  Future<void> _removeFolder(String folder) async {
    _store.removeFolder(folder);
    await _reload();
  }

  Future<void> _removeEntry(LocalVideoEntry entry) async {
    _store.removeImported(entry.path);
    await _reload();
  }

  Future<void> _play(LocalVideoEntry entry) async {
    if (entry.missing) {
      AnikumoDialog.showToast(message: S.t('文件已失效，可能已被删除或移动'));
      return;
    }
    final playable = _entries.where((e) => !e.missing).toList();
    final startIndex = playable.indexWhere((e) => e.path == entry.path);
    if (startIndex < 0) return;
    await context.pushNamed(
      '/video/',
      arguments: buildLocalVideoArgs(
        entries: playable,
        startIndex: startIndex,
        store: _store,
        libraryTitle: S.t('本地视频'),
      ),
    );
    // B425: progress/duration snapshot refresh on return.
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: SysAppBar(
          title: Text(S.t('本地视频')),
          backgroundColor: ImmersivePalette.background,
          actions: [
            IconButton(
              tooltip: S.t('磁力边下边播'),
              icon: const Icon(Icons.downloading_rounded),
              onPressed: () => context.pushNamed('/local-video/torrent'),
            ),
            IconButton(
              tooltip: S.t('局域网媒体库'),
              icon: const Icon(Icons.storage),
              onPressed: () => context.pushNamed('/local-video/nas'),
            ),
            IconButton(
              tooltip: _posterWall ? S.t('文件列表') : S.t('海报墙'),
              icon: Icon(_posterWall ? Icons.view_list : Icons.grid_view),
              onPressed: _toggleWall,
            ),
            if (_posterWall && !PrivacyGate.guestMode)
              IconButton(
                tooltip: S.t('自填刮削源'),
                icon: const Icon(Icons.travel_explore_rounded),
                onPressed: _editScrapeSource,
              ),
            if (_posterWall)
              IconButton(
                tooltip: S.t('清空海报缓存'),
                icon: const Icon(Icons.layers_clear_outlined),
                onPressed: _clearPosters,
              ),
            IconButton(
              tooltip: S.t('重新扫描'),
              icon: const Icon(AnikumoIcons.refresh_rounded),
              onPressed: _loading ? null : _reload,
            ),
          ],
        ),
        body: Column(
          children: [
            _actionBar(),
            if (_folders.isNotEmpty) _folderChips(),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _actionBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: _importFiles,
              icon: const Icon(AnikumoIcons.add_rounded, size: 18),
              label: Text(S.t('导入文件')),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _batchMatching ? null : _batchMatch,
              icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
              label: Text(_batchMatching ? S.t('匹配中…') : S.t('批量匹配')),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _addFolder,
              icon: const Icon(AnikumoIcons.folder_open_outlined, size: 18),
              label: Text(S.t('添加文件夹')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _folderChips() {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        itemCount: _folders.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final folder = _folders[index];
          return InputChip(
            avatar: const Icon(AnikumoIcons.folder_rounded, size: 16),
            label: Text(p.basename(folder)),
            onDeleted: () => _removeFolder(folder),
            deleteButtonTooltipMessage: S.t('删除'),
            deleteIconColor: ImmersivePalette.muted,
          );
        },
      ),
    );
  }

  Widget _body() {
    if (_loading && _entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_entries.isEmpty) {
      return GeneralEmptyState(
        icon: AnikumoIcons.movie_outlined,
        title: S.t('还没有本地视频'),
        actions: [
          Text(
            S.t('导入文件，或添加一个文件夹自动扫描其中的视频'),
            style: const TextStyle(color: ImmersivePalette.muted),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }
    if (_posterWall)
      return LocalPosterWall(
        groups: _groups,
        scraper: _scraper,
        onOpen: _openGroup,
      );
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: _entries.length,
      itemBuilder: (context, index) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: _entryCard(_entries[index]),
        ),
      ),
    );
  }

  Widget _entryCard(LocalVideoEntry entry) {
    final meta = <String>[
      if (entry.missing)
        S.t('已失效')
      else if (entry.sizeBytes > 0)
        formatBytes(entry.sizeBytes),
      if (entry.durationSeconds > 0)
        durationToString(Duration(seconds: entry.durationSeconds)),
      if (!entry.missing && entry.positionSeconds > 0)
        S.f('上次看到 {}', [
          durationToString(Duration(seconds: entry.positionSeconds)),
        ]),
    ];
    final fraction = entry.durationSeconds > 0
        ? (entry.positionSeconds / entry.durationSeconds).clamp(0.0, 1.0)
        : 0.0;
    return Card(
      color: ImmersivePalette.soft,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _play(entry),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    entry.missing
                        ? AnikumoIcons.movie_outlined
                        : AnikumoIcons.play_circle_rounded,
                    color: entry.missing
                        ? ImmersivePalette.muted
                        : ImmersivePalette.accent,
                    size: 28,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: entry.missing
                                ? ImmersivePalette.muted
                                : ImmersivePalette.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          meta.join(' · '),
                          style: const TextStyle(
                            color: ImmersivePalette.muted,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!entry.fromFolder)
                    PopupMenuButton<String>(
                      icon: const Icon(
                        AnikumoIcons.more_vert_rounded,
                        color: ImmersivePalette.muted,
                      ),
                      onSelected: (value) {
                        if (value == 'remove') unawaited(_removeEntry(entry));
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'remove',
                          child: Text(S.t('从列表移除')),
                        ),
                      ],
                    ),
                ],
              ),
              if (fraction > 0) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 4,
                    backgroundColor: ImmersivePalette.capsule,
                    valueColor: const AlwaysStoppedAnimation(
                      ImmersivePalette.accent,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
