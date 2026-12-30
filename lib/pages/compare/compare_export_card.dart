import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/pages/discover/share_image_save.dart';
import 'package:anikumo/services/compare/work_compare.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/hidden_titles.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B395 (#36): export the comparison as one image via
/// the shared RepaintBoundary save path. No system
/// share panel is bundled, so this saves to the album
/// or a file and says so. Guest mode and locked-hidden
/// works are excluded from the card.
Future<void> showCompareExport(
  BuildContext context,
  List<CompareEntry> entries,
) async {
  if (PrivacyGate.guestMode) {
    AnikumoDialog.showToast(context: context, message: S.t('访客模式不能导出对比图'));
    return;
  }
  final shown = exportableCompareEntries(
    entries,
    isHidden: PrivacySpace.hiddenChecker(),
    hiddenTitles: hiddenWorkTitles(),
  );
  if (shown.isEmpty) {
    AnikumoDialog.showToast(context: context, message: S.t('没有可导出的对比条目'));
    return;
  }
  final boundaryKey = GlobalKey();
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
            message: S.t('对比图生成失败，请稍后重试'),
          );
        }
        return;
      }
      final fileName =
          'anikumo-compare-${DateTime.now().millisecondsSinceEpoch}.png';
      if (!context.mounted) return;
      if (toAlbum) {
        await saveImageToAlbum(context, bytes, fileName: fileName);
      } else {
        await saveBytesToFile(
          context,
          bytes,
          fileName: fileName,
          extension: 'png',
          dialogTitle: S.t('保存对比图'),
          successMessage: S.t('对比图已保存'),
        );
      }
    } finally {
      busy = false;
    }
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: ImmersivePalette.soft,
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      content: SingleChildScrollView(
        child: RepaintBoundary(
          key: boundaryKey,
          child: Container(
            width: 340,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: ImmersivePalette.background,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  S.t('条目对比'),
                  style: const TextStyle(
                    color: ImmersivePalette.ink,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < shown.length; i++) ...[
                  _entryBlock(shown, i),
                  if (i < shown.length - 1)
                    const Divider(color: ImmersivePalette.soft, height: 24),
                ],
                const SizedBox(height: 8),
                const Text(
                  'Anikumo',
                  style: TextStyle(color: ImmersivePalette.muted, fontSize: 11),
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
        TextButton(
          onPressed: () => save(toAlbum: false),
          child: Text(S.t('保存为文件')),
        ),
        FilledButton(
          onPressed: () => save(toAlbum: true),
          child: Text(S.t('保存到相册')),
        ),
      ],
    ),
  );
}

Widget _entryBlock(List<CompareEntry> shown, int index) {
  final e = shown[index];
  final facts = <String>[
    S.t(e.zone),
    if (e.score != null) '${S.t('评分')} ${e.score!.toStringAsFixed(1)}',
    if (e.count != null) '${e.count} ${S.t(e.countUnit)}',
    if (e.date.isNotEmpty) e.date,
  ];
  final reasons = index == 0
      ? const <CompareReason>[]
      : compareReasons(shown.first, e);
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: e.coverUrl.isEmpty
            ? Container(width: 56, height: 76, color: ImmersivePalette.soft)
            : CachedNetworkImage(
                imageUrl: e.coverUrl,
                width: 56,
                height: 76,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => Container(
                  width: 56,
                  height: 76,
                  color: ImmersivePalette.soft,
                ),
              ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              e.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: ImmersivePalette.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              facts.join(' · '),
              style: const TextStyle(
                color: ImmersivePalette.accent,
                fontSize: 12,
              ),
            ),
            if (e.tags.isNotEmpty)
              Text(
                e.tags.take(5).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: ImmersivePalette.muted,
                  fontSize: 12,
                ),
              ),
            for (final r in reasons)
              Text(
                r.args.isEmpty
                    ? S.t(r.template)
                    : S.f(r.template, [
                        for (final a in r.args) a is String ? S.t(a) : a,
                      ]),
                style: const TextStyle(
                  color: ImmersivePalette.muted,
                  fontSize: 12,
                ),
              ),
          ],
        ),
      ),
    ],
  );
}
