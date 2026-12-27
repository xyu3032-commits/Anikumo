import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B371 (#21): 我的TOP榜 share image — ranked card (top 10)
/// captured through the same RepaintBoundary path as the
/// badge share card and saved via the system file picker.
Future<void> showTopListShareCard(
  BuildContext context, {
  required String listName,
  required List<BangumiItem> items,
}) async {
  final boundaryKey = GlobalKey();
  final shown = items.take(10).toList();
  Future<void> save() async {
    try {
      final boundary = boundaryKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('保存分享图'),
        fileName: 'anikumo-top-list.png',
        type: FileType.custom,
        allowedExtensions: const ['png'],
        bytes: bytes.buffer.asUint8List(),
      );
      if (context.mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: path == null ? S.t('已取消导出') : S.t('分享图已保存'),
        );
      }
    } catch (_) {
      if (context.mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.t('导出失败，请稍后重试'),
        );
      }
    }
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      content: SingleChildScrollView(
        child: RepaintBoundary(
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
                  listName,
                  style: const TextStyle(
                    color: ImmersivePalette.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  S.t('我的 TOP 榜'),
                  style: const TextStyle(
                    color: ImmersivePalette.accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                for (var i = 0; i < shown.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 30,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              color: i < 3
                                  ? ImmersivePalette.accent
                                  : ImmersivePalette.muted,
                              fontSize: i < 3 ? 20 : 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: CachedNetworkImage(
                            imageUrl: shown[i].images['large'] ?? '',
                            width: 36,
                            height: 48,
                            fit: BoxFit.cover,
                            errorWidget: (_, _, _) => Container(
                              width: 36,
                              height: 48,
                              color: ImmersivePalette.soft,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                shown[i].nameCn.isEmpty
                                    ? shown[i].name
                                    : shown[i].nameCn,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: ImmersivePalette.ink,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (shown[i].ratingScore > 0)
                                Text(
                                  '★ ${shown[i].ratingScore.toStringAsFixed(1)}',
                                  style: const TextStyle(
                                    color: ImmersivePalette.muted,
                                    fontSize: 11,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (items.length > shown.length)
                  Text(
                    S.f('等共 {} 部', [items.length]),
                    style: const TextStyle(
                      color: ImmersivePalette.muted,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(S.t('取消')),
        ),
        FilledButton(
          onPressed: save,
          child: Text(S.t('保存分享图')),
        ),
      ],
    ),
  );
}
