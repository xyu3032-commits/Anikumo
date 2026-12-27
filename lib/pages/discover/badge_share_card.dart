import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/share/badge_share.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 326 (#14): 成就/周报分享图 — badges + this week's
/// report as one image, saved through the system file
/// picker (same capture path as report_share_card).
Future<void> showBadgeShareCard(
  BuildContext context,
  BadgeShareData data,
) async {
  final boundaryKey = GlobalKey();
  Future<void> save() async {
    try {
      final boundary =
          boundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('保存分享图'),
        fileName: 'anikumo-badges.png',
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
        AnikumoDialog.showToast(context: context, message: S.t('导出失败，请稍后重试'));
      }
    }
  }

  String duration(int minutes) => minutes >= 60
      ? S.f('{} 小时', [(minutes / 60).toStringAsFixed(1)])
      : S.f('{} 分钟', [minutes]);

  var template = badgeShareTemplateFromStorage(
    readSettingOrDefault(SettingsKeys.badgeShareTemplate),
  );
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setState) {
        final (gradStart, gradEnd, accent) = template.colors;
        return AlertDialog(
          contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // B360 (#46): template picker (outside the
                // captured boundary, so it never enters the image).
                Wrap(
                  spacing: 6,
                  children: [
                    for (final t in BadgeShareTemplate.values)
                      ChoiceChip(
                        label: Text(S.t(t.labelKey)),
                        selected: template == t,
                        onSelected: (_) {
                          setState(() => template = t);
                          GStorage.putSetting(
                            SettingsKeys.badgeShareTemplate,
                            t.storageValue,
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                RepaintBoundary(
                  key: boundaryKey,
                  child: Container(
                    width: 300,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(gradStart), Color(gradEnd)],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'ANIKUMO',
                          style: TextStyle(
                            color: Color(accent),
                            fontSize: 12,
                            letterSpacing: 4,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          S.t('成就与周报'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          S.f('已解锁 {} / {} 个成就', [
                            data.unlockedCount,
                            data.totalCount,
                          ]),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: data.unlockRatio,
                            minHeight: 6,
                            backgroundColor: Colors.white24,
                            color: const Color(0xFFD8B45A),
                          ),
                        ),
                        if (data.hasBadges) ...[
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final title in data.badgeTitles)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    S.t(title),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (data.hasNext) ...[
                          const SizedBox(height: 10),
                          Text(
                            S.f('下一个成就：{}（{} / {}）', [
                              S.t(data.nextBadgeTitle),
                              data.nextBadgeCurrent,
                              data.nextBadgeThreshold,
                            ]),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Text(
                          S.f('本周（{} 月 {} 日起）', [
                            data.weekStart.month,
                            data.weekStart.day,
                          ]),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (data.weekIsEmpty)
                          Text(
                            S.t('本周还没有观看或阅读记录'),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          )
                        else ...[
                          Text(
                            S.f('动漫 {} 集 · {} · 活跃 {} 天', [
                              data.weekEpisodes,
                              duration(data.weekMinutes),
                              data.weekActiveDays,
                            ]),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                          if (data.weekTopTitle.isNotEmpty)
                            Text(
                              S.f('看得最多：《{}》', [data.weekTopTitle]),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          if (data.weekMangaMinutes > 0 ||
                              data.weekNovelMinutes > 0)
                            Text(
                              [
                                if (data.weekMangaMinutes > 0)
                                  S.f('漫画阅读 {}', [
                                    duration(data.weekMangaMinutes),
                                  ]),
                                if (data.weekNovelMinutes > 0)
                                  S.f('小说阅读 {}', [
                                    duration(data.weekNovelMinutes),
                                  ]),
                              ].join(' · '),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(S.t('关闭')),
            ),
            FilledButton(onPressed: save, child: Text(S.t('保存图片'))),
          ],
        );
      },
    ),
  );
}
