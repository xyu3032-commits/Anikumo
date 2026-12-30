import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/pages/discover/share_image_save.dart';
import 'package:anikumo/services/ai/ai_playlist.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/device.dart';

/// B385 (#29): AI playlist share poster — cover grid
/// (first 12 works, 3 columns) + playlist title/note,
/// captured through the shared RepaintBoundary path
/// (share_image_save.dart) and saved to the album or
/// a file. Covers that fail to load keep the themed
/// placeholder in the poster instead of vanishing;
/// the dialog says to wait for covers before saving.
Future<void> showPlaylistPoster(
  BuildContext context, {
  required AiPlaylist playlist,
}) async {
  if (playlist.cards.isEmpty) {
    AnikumoDialog.showToast(context: context, message: S.t('片单为空，无法生成海报'));
    return;
  }
  final boundaryKey = GlobalKey();
  final shown = playlist.cards.take(12).toList();
  var busy = false;

  Future<void> save({required bool toAlbum}) async {
    if (busy) return;
    busy = true;
    try {
      final bytes = await captureBoundaryPng(boundaryKey);
      if (bytes == null) {
        if (context.mounted) {
          AnikumoDialog.showToast(
            context: context,
            message: S.t('海报生成失败，请稍后重试'),
          );
        }
        return;
      }
      final fileName =
          'anikumo-playlist-${DateTime.now().millisecondsSinceEpoch}.png';
      if (!context.mounted) return;
      if (toAlbum) {
        await saveImageToAlbum(context, bytes, fileName: fileName);
      } else {
        await saveBytesToFile(
          context,
          bytes,
          fileName: fileName,
          extension: 'png',
          dialogTitle: S.t('保存分享图'),
          successMessage: S.t('分享图已保存'),
        );
      }
    } finally {
      busy = false;
    }
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              key: boundaryKey,
              child: Container(
                width: 320,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: ImmersivePalette.background,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: ImmersivePalette.accent.withValues(alpha: 0.5),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      playlist.name,
                      style: const TextStyle(
                        color: ImmersivePalette.ink,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      S.f('智能片单 · 共 {} 部', [playlist.cards.length]),
                      style: const TextStyle(
                        color: ImmersivePalette.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (playlist.note.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        playlist.note,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: ImmersivePalette.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: shown.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 0.58,
                          ),
                      itemBuilder: (_, i) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: shown[i].coverUrl.isEmpty
                                  ? _coverPlaceholder(shown[i].title)
                                  : CachedNetworkImage(
                                      imageUrl: shown[i].coverUrl,
                                      width: double.infinity,
                                      fit: BoxFit.cover,
                                      placeholder: (_, _) =>
                                          _coverPlaceholder(shown[i].title),
                                      errorWidget: (_, _, _) =>
                                          _coverPlaceholder(shown[i].title),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            shown[i].title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: ImmersivePalette.ink,
                              fontSize: 10,
                              height: 1.2,
                            ),
                          ),
                          Text(
                            [
                              S.t(shown[i].zone.label),
                              if ((shown[i].score ?? 0) > 0)
                                '★ ${shown[i].score!.toStringAsFixed(1)}',
                            ].join(' · '),
                            maxLines: 1,
                            style: const TextStyle(
                              color: ImmersivePalette.muted,
                              fontSize: 9,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (playlist.cards.length > shown.length)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          S.f('等共 {} 部', [playlist.cards.length]),
                          style: const TextStyle(
                            color: ImmersivePalette.muted,
                            fontSize: 11,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              S.t('等封面加载完成再保存；加载失败的封面会显示占位。保存后可从相册分享。'),
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(S.t('取消')),
        ),
        TextButton(
          onPressed: () => save(toAlbum: false),
          child: Text(S.t('保存图片')),
        ),
        if (!isDesktop())
          FilledButton(
            onPressed: () => save(toAlbum: true),
            child: Text(S.t('保存到相册')),
          ),
      ],
    ),
  );
}

Widget _coverPlaceholder(String title) => Container(
  width: double.infinity,
  color: ImmersivePalette.soft,
  alignment: Alignment.center,
  padding: const EdgeInsets.all(4),
  child: Text(
    title,
    maxLines: 3,
    overflow: TextOverflow.ellipsis,
    textAlign: TextAlign.center,
    style: const TextStyle(color: ImmersivePalette.muted, fontSize: 10),
  ),
);
