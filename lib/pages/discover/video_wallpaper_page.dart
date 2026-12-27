import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/pages/discover/video_wallpaper_background.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/video_wallpaper.dart';
import 'package:anikumo/utils/constants.dart';

/// B337 (#37): video wallpaper settings — pick a local video
/// or a downloaded episode, toggle, power-save, dim level.
/// In-app background only; the limits are stated on the page.
class VideoWallpaperPage extends StatefulWidget {
  const VideoWallpaperPage({super.key});

  @override
  State<VideoWallpaperPage> createState() => _VideoWallpaperPageState();
}

class _VideoWallpaperPageState extends State<VideoWallpaperPage> {
  late VideoWallpaperConfig _config = VideoWallpaperConfig.load();

  Future<void> _update(VideoWallpaperConfig next) async {
    setState(() => _config = next);
    await next.save();
  }

  Future<void> _pickFile() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: videoWallpaperExtensions,
      );
      final path = picked?.files.firstOrNull?.path;
      if (path == null) return;
      await _update(_config.copyWith(path: path, enabled: true));
    } catch (_) {
      AnikumoDialog.showToast(message: S.t('导入失败，请重试'));
    }
  }

  /// Completed downloads that still exist on disk.
  List<({String label, String path})> _downloadedEpisodes() {
    final result = <({String label, String path})>[];
    try {
      for (final record in GStorage.downloads.values) {
        for (final episode in record.episodes.values) {
          if (episode.status != 3 || episode.localM3u8Path.isEmpty) continue;
          if (!File(episode.localM3u8Path).existsSync()) continue;
          result.add((
            label: '${record.bangumiName} ${episode.episodeName}',
            path: episode.localM3u8Path,
          ));
        }
      }
    } catch (_) {
      // Downloads box unavailable (bootstrap/tests): no choices.
    }
    return result;
  }

  Future<void> _pickDownload() async {
    final episodes = _downloadedEpisodes();
    if (episodes.isEmpty) {
      AnikumoDialog.showToast(message: S.t('暂无已下载的剧集'));
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(S.t('从已下载剧集选择'))),
            for (final episode in episodes.take(50))
              ListTile(
                leading: const Icon(Icons.movie_outlined),
                title: Text(episode.label, maxLines: 1),
                onTap: () => Navigator.of(sheetContext).pop(episode.path),
              ),
          ],
        ),
      ),
    );
    if (picked != null) {
      await _update(_config.copyWith(path: picked, enabled: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = _config.state(
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      foreground: true,
    );
    return Scaffold(
      appBar: AppBar(title: Text(S.t('视频壁纸'))),
      body: ListView(
        padding: const EdgeInsets.all(StyleString.pagePadding),
        children: [
          ClipRRect(
            borderRadius: StyleString.xlRadius,
            child: SizedBox(
              height: 180,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: theme.colorScheme.surfaceContainerHighest),
                  VideoWallpaperBackground(
                    key: ValueKey(
                      '${_config.path}-${_config.enabled}-${_config.powerSave}',
                    ),
                    config: _config,
                  ),
                  Center(
                    child: Text(
                      switch (state) {
                        VideoWallpaperState.playing => S.t('壁纸播放中（静音循环）'),
                        VideoWallpaperState.off => S.t('壁纸未开启'),
                        VideoWallpaperState.missing => S.t('壁纸文件已不存在'),
                        VideoWallpaperState.powerSave => S.t('省电模式已暂停壁纸'),
                        VideoWallpaperState.reducedMotion => S.t(
                          '系统减少动态效果已暂停壁纸',
                        ),
                        VideoWallpaperState.backgrounded => S.t('壁纸已暂停'),
                      },
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: StyleString.sectionSpace),
          SwitchListTile(
            title: Text(S.t('启用视频壁纸')),
            subtitle: Text(
              _config.path.isEmpty
                  ? S.t('尚未选择视频')
                  : _config.path.split(Platform.pathSeparator).last,
            ),
            value: _config.enabled,
            onChanged: (value) => _update(_config.copyWith(enabled: value)),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(S.t('选择本地视频')),
            onTap: _pickFile,
          ),
          ListTile(
            leading: const Icon(Icons.download_done_outlined),
            title: Text(S.t('从已下载剧集选择')),
            onTap: _pickDownload,
          ),
          SwitchListTile(
            title: Text(S.t('省电模式')),
            subtitle: Text(S.t('暂停壁纸解码，只保留静态背景')),
            value: _config.powerSave,
            onChanged: (value) => _update(_config.copyWith(powerSave: value)),
          ),
          ListTile(
            title: Text(S.t('背景压暗程度')),
            subtitle: Slider(
              value: _config.dim,
              min: 0.25,
              max: 0.85,
              onChanged: (value) =>
                  setState(() => _config = _config.copyWith(dim: value)),
              onChangeEnd: (value) => _update(_config.copyWith(dim: value)),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            S.t(
              '视频壁纸只作用于应用内精选首页与发现页背景，不能设置为系统桌面动态壁纸。'
              '播放为静音循环；切到后台、开启省电模式或系统减少动态效果时自动暂停解码。'
              '高分辨率或高帧率视频会增加耗电与发热，低端设备建议选短小片段或关闭。',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
