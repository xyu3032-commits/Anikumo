import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../i18n/app_strings.dart';
import '../ui/immersive_home.dart';
import 'guest_temp_favorites.dart';

/// B387 (#12): leaving guest mode with a non-empty
/// temporary list first offers to export it — the list
/// is the guest's, and once the owner is back it is
/// easy to forget (the owner can still reach it from
/// the My page to export or clear). Returns true when
/// exit may proceed; cancelling the export picker keeps
/// guest mode so the list is not stranded by accident.
Future<bool> promptGuestTempExportBeforeExit(BuildContext context) async {
  final items = GuestTempFavorites.items();
  if (items.isEmpty) return true;
  final choice = await showDialog<String>(
    context: context,
    builder: (dialogContext) => Theme(
      data: immersiveHomeTheme(Theme.of(dialogContext)),
      child: AlertDialog(
        title: Text(S.t('访客临时收藏')),
        content: Text(
          S.f('访客临时收藏里有 {} 条，退出前要导出带走吗？退出后机主仍可在「我的」页查看、导出或清空。', [
            items.length,
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'stay'),
            child: Text(S.t('继续访客模式')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'exit'),
            child: Text(S.t('直接退出')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'export'),
            child: Text(S.t('导出并退出')),
          ),
        ],
      ),
    ),
  );
  if (choice == 'exit') return true;
  if (choice != 'export' || !context.mounted) return false;
  final path = await FilePicker.platform.saveFile(
    dialogTitle: S.t('导出访客临时收藏'),
    fileName: 'anikumo-guest-favorites.txt',
    type: FileType.custom,
    allowedExtensions: const ['txt'],
    bytes: utf8.encode(GuestTempFavorites.exportTxt(items)),
  );
  return path != null;
}
