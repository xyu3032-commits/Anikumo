import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/manga/manga_offline_pack.dart';
import '../../utils/error_message.dart';

/// B356 (#30): whole-manga offline pack export/import,
/// surfaced from the downloads page app bar.

/// Distinct downloaded manga in [entries], first-seen order.
List<MangaDownloadEntry> packableManga(List<MangaDownloadEntry> entries) {
  final seen = <String>{};
  return [
    for (final entry in entries)
      if (seen.add('${entry.source}:${entry.mangaId}')) entry,
  ];
}

Future<void> exportMangaPack(
  BuildContext context,
  List<MangaDownloadEntry> entries,
) async {
  final manga = packableManga(entries);
  if (manga.isEmpty) {
    AnikumoDialog.showToast(message: S.t('还没有下载的章节'));
    return;
  }
  var picked = manga.first;
  if (manga.length > 1) {
    final choice = await showModalBottomSheet<MangaDownloadEntry>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(title: Text(S.t('选择要导出的漫画'))),
                for (final entry in manga)
              ListTile(
                title: Text(
                  entry.mangaTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  S.f('已下载 {} 话', [
                    entries
                        .where(
                          (e) =>
                              e.source == entry.source &&
                              e.mangaId == entry.mangaId,
                        )
                        .length,
                  ]),
                ),
                onTap: () => Navigator.pop(sheetContext, entry),
              ),
              ],
            ),
          ),
        ),
      ),
    );
    if (choice == null) return;
    picked = choice;
  }
  try {
    final chapters = <MangaPackChapter>[];
    final mine = [
      for (final entry in entries)
        if (entry.source == picked.source && entry.mangaId == picked.mangaId)
          entry,
    ]..sort((a, b) => a.downloadedAtMs.compareTo(b.downloadedAtMs));
    for (final entry in mine) {
      final pages = await MangaDownloadStore.localPages(
        entry.source,
        entry.mangaId,
        entry.chapterId,
      );
      if (pages == null || pages.isEmpty) continue;
      final bytesList = <Uint8List>[];
      for (final page in pages) {
        bytesList.add(
          await File(Uri.parse(page.url).toFilePath()).readAsBytes(),
        );
      }
      chapters.add(MangaPackChapter(entry: entry, pages: bytesList));
    }
    if (chapters.isEmpty) {
      if (context.mounted) {
        AnikumoDialog.showToast(message: S.t('本地文件不完整，无法导出整本'));
      }
      return;
    }
    final progress =
        MangaLibraryStore.loadProgressMap()['${picked.source}:${picked.mangaId}'];
    final bytes = await compute(
      (args) => buildMangaPackBytes(
        source: args.$1,
        mangaId: args.$2,
        title: args.$3,
        coverUrl: args.$4,
        chapters: args.$5,
        progress: args.$6,
      ),
      (
        picked.source,
        picked.mangaId,
        picked.mangaTitle,
        picked.coverUrl,
        chapters,
        progress,
      ),
    );
    final path = await FilePicker.platform.saveFile(
      dialogTitle: S.t('导出整本离线包'),
      fileName: mangaPackFileName(picked.mangaTitle),
      type: FileType.custom,
      allowedExtensions: ['anikumo-manga'],
      bytes: bytes,
    );
    if (path != null && !Platform.isAndroid && !Platform.isIOS) {
      await File(path).writeAsBytes(bytes);
    }
    if (context.mounted && path != null) {
      AnikumoDialog.showToast(
        message: S.f('已导出整本：{} 话 {} 页', [
          chapters.length,
          chapters.fold<int>(0, (sum, c) => sum + c.pages.length),
        ]),
      );
    }
  } catch (e) {
    if (context.mounted) {
      AnikumoDialog.showToast(message: S.f('导出失败：{}', [friendlyError(e)]));
    }
  }
}

/// Returns true when a pack was imported (caller reloads).
Future<bool> importMangaPack(BuildContext context) async {
  try {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['anikumo-manga', 'zip'],
      withData: true,
    );
    final bytes = result?.files.firstOrNull?.bytes;
    if (bytes == null) return false;
    final pack = await compute(parseMangaPackBytes, bytes);
    if (pack == null) {
      if (context.mounted) {
        AnikumoDialog.showToast(message: S.t('离线包校验失败：文件损坏或不是 Anikumo 漫画离线包'));
      }
      return false;
    }
    for (final chapter in pack.chapters) {
      await MangaDownloadStore.importChapterPages(chapter.entry, chapter.pages);
    }
    final progress = pack.progress;
    if (progress != null) {
      final existing = MangaLibraryStore.loadProgressMap()[progress.key];
      // Never roll the reader backwards: only a newer
      // progress record replaces the local one.
      if (existing == null || progress.updatedAtMs >= existing.updatedAtMs) {
        await MangaLibraryStore.recordProgress(progress);
      }
    }
    if (context.mounted) {
      AnikumoDialog.showToast(
        message: S.f('已导入《{}》：{} 话 {} 页，可离线续读', [
          pack.title,
          pack.chapters.length,
          pack.pageCount,
        ]),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      AnikumoDialog.showToast(message: S.f('导入失败：{}', [friendlyError(e)]));
    }
    return false;
  }
}
