import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:saver_gallery/saver_gallery.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/utils/device.dart';

/// B385 (#29/#30): shared capture/save path for the
/// playlist poster and the annual-report export, the
/// same RepaintBoundary + SaverGallery/FilePicker route
/// as the badge/TOP-list share cards and the work QR.
/// There is no share_plus in pubspec, so "share" here is
/// save-to-album (mobile) or save-to-file (desktop and
/// as an explicit second action); failures toast
/// instead of failing silently.

/// PNG bytes of the [boundaryKey] subtree at 3x, or
/// null when it is not laid out / cannot be encoded.
Future<Uint8List?> captureBoundaryPng(GlobalKey boundaryKey) async {
  try {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

void _toast(BuildContext context, String message) {
  if (context.mounted) {
    AnikumoDialog.showToast(context: context, message: message);
  }
}

/// Saves [bytes] to the photo album. On desktop there
/// is no album, so this degrades to the file picker
/// and says so in the toast.
Future<void> saveImageToAlbum(
  BuildContext context,
  Uint8List bytes, {
  required String fileName,
}) async {
  if (isDesktop()) {
    await saveBytesToFile(
      context,
      bytes,
      fileName: fileName,
      extension: 'png',
      dialogTitle: S.t('保存分享图'),
      successMessage: S.t('桌面端没有相册，已保存为图片文件'),
    );
    return;
  }
  try {
    final result = await SaverGallery.saveImage(
      bytes,
      fileName: fileName,
      skipIfExists: false,
    );
    if (context.mounted) {
      _toast(
        context,
        result.isSuccess ? S.t('已保存到相册') : S.t('保存失败，请检查相册权限'),
      );
    }
  } catch (_) {
    if (context.mounted) _toast(context, S.t('保存失败，请检查相册权限'));
  }
}

/// Saves [bytes] through the system file picker (the
/// existing share-card route). Cancellation and
/// failure are both reported, never silent.
Future<void> saveBytesToFile(
  BuildContext context,
  Uint8List bytes, {
  required String fileName,
  required String extension,
  required String dialogTitle,
  required String successMessage,
}) async {
  try {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: [extension],
      bytes: bytes,
    );
    if (context.mounted) {
      _toast(context, path == null ? S.t('已取消导出') : successMessage);
    }
  } catch (_) {
    if (context.mounted) _toast(context, S.t('导出失败，请稍后重试'));
  }
}
