import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/pages/discover/annual_report_export_card.dart';
import 'package:anikumo/pages/discover/share_image_save.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/stats/annual_report.dart';
import 'package:anikumo/utils/device.dart';

/// B385 (#30): annual-report export — the year's
/// headline numbers, top title/tags and monthly bars
/// as one captured card, saved as PNG (album/file) or
/// as PDF. pubspec already carries pdf 3.11.3 (manga
/// chapter export), but its built-in fonts have no
/// CJK glyphs, so the PDF embeds the captured PNG as
/// a full A4 page — the text renders exactly as on
/// screen, at the cost of not being selectable; the
/// dialog states that degradation up front.

/// Builds a one-page A4 PDF holding [pngBytes] fitted
/// to the page. Pure bytes in/out (same pw.Document
/// route as buildChapterPdfBytes); null on bad input.
Future<Uint8List?> buildAnnualReportPdfBytes(Uint8List pngBytes) async {
  try {
    final image = pw.MemoryImage(pngBytes);
    if ((image.width ?? 0) <= 0 || (image.height ?? 0) <= 0) return null;
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
      ),
    );
    return await doc.save();
  } catch (_) {
    return null;
  }
}

Future<void> showAnnualReportExport(
  BuildContext context, {
  required AnnualReport report,
  String? periodLabel,
}) async {
  if (report.isEmpty) {
    AnikumoDialog.showToast(context: context, message: S.t('这一期还没有观看或阅读记录'));
    return;
  }
  final boundaryKey = GlobalKey();
  var busy = false;

  Future<void> save({required String kind}) async {
    if (busy) return;
    busy = true;
    try {
      final png = await captureBoundaryPng(boundaryKey);
      if (png == null) {
        if (context.mounted) {
          AnikumoDialog.showToast(
            context: context,
            message: S.t('年报图片生成失败，请稍后重试'),
          );
        }
        return;
      }
      if (!context.mounted) return;
      final stamp = DateTime.now().millisecondsSinceEpoch;
      switch (kind) {
        case 'album':
          await saveImageToAlbum(
            context,
            png,
            fileName: 'anikumo-annual-${report.year}-$stamp.png',
          );
        case 'pdf':
          final pdf = await buildAnnualReportPdfBytes(png);
          if (pdf == null) {
            if (context.mounted) {
              AnikumoDialog.showToast(
                context: context,
                message: S.t('PDF 生成失败，可先导出图片'),
              );
            }
            return;
          }
          if (!context.mounted) return;
          await saveBytesToFile(
            context,
            pdf,
            fileName: 'anikumo-annual-${report.year}.pdf',
            extension: 'pdf',
            dialogTitle: S.t('导出年报 PDF'),
            successMessage: S.t('年报 PDF 已保存'),
          );
        default:
          await saveBytesToFile(
            context,
            png,
            fileName: 'anikumo-annual-${report.year}-$stamp.png',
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
              child: AnnualReportExportCard(report: report, periodLabel: periodLabel),
            ),
            const SizedBox(height: 10),
            Text(
              S.t('PDF 为整页图片，文字不可选中复制；图片保存后可从相册分享。'),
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
          onPressed: () => save(kind: 'pdf'),
          child: Text(S.t('导出 PDF')),
        ),
        TextButton(
          onPressed: () => save(kind: 'file'),
          child: Text(S.t('保存图片')),
        ),
        if (!isDesktop())
          FilledButton(
            onPressed: () => save(kind: 'album'),
            child: Text(S.t('保存到相册')),
          ),
      ],
    ),
  );
}
