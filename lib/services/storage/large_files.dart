import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/download/download_directory_service.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/storage/library_housekeeping.dart';
import 'package:anikumo/utils/file_system.dart';

/// B359 (#42): largest-files ranking across the app's own
/// storage roots (downloads, image cache, temp scratch,
/// subtitle cache, backups, logs). Only files under those
/// roots are listed and deletable — favorites/progress live in
/// Hive boxes elsewhere and are never touched here. Deletion
/// is per-item confirmed in the UI; this service only scans
/// and deletes a single explicitly chosen file after
/// re-validating it still sits under an allowed root.
class LargeFileEntry {
  const LargeFileEntry({
    required this.path,
    required this.bytes,
    required this.categoryId,
  });

  final String path;
  final int bytes;

  /// Same ids as StorageAnalysis rows where applicable.
  final String categoryId;

  String get name => p.basename(path);
}

/// Pure ranking: biggest first, ties by path for stability,
/// capped at [limit]; non-positive sizes dropped.
List<LargeFileEntry> rankLargeFiles(
  Iterable<LargeFileEntry> entries, {
  int limit = 50,
}) {
  final list =
      [
        for (final e in entries)
          if (e.bytes > 0 && e.path.isNotEmpty) e,
      ]..sort((a, b) {
        final bySize = b.bytes.compareTo(a.bytes);
        return bySize != 0 ? bySize : a.path.compareTo(b.path);
      });
  return list.take(limit < 0 ? 0 : limit).toList();
}

/// Pure guard: [path] must be inside one of [roots]
/// (normalized, no `..` escape, root itself not deletable).
bool isDeletableLargeFile(String path, Iterable<String> roots) {
  final normalized = p.normalize(path);
  for (final root in roots) {
    final r = p.normalize(root);
    if (normalized == r) continue;
    if (p.isWithin(r, normalized)) return true;
  }
  return false;
}

abstract final class LargeFiles {
  /// Allowed roots with their category ids. Each root is
  /// guarded: a broken source is skipped, never fatal.
  static Future<List<({String id, Directory dir})>> roots() async {
    final out = <({String id, Directory dir})>[];
    Future<void> add(String id, Future<Directory> Function() resolve) async {
      try {
        out.add((id: id, dir: await resolve()));
      } catch (_) {}
    }

    await add('animeDownloads', () async {
      try {
        return Directory(
          await DownloadDirectoryService().getDownloadDirectory(),
        );
      } catch (_) {
        return Directory(await getDefaultDownloadDirectory());
      }
    });
    await add('mangaDownloads', MangaDownloadStore.root);
    await add(
      'filmDownloads',
      () => VideoEngineService.instance.downloadsDirectory(),
    );
    final temp = await getTemporaryDirectory();
    for (final key in cacheStoreKeys) {
      out.add((id: 'imageCache', dir: Directory(p.join(temp.path, key))));
    }
    out.add((id: 'playbackScratch', dir: temp));
    final support = await getApplicationSupportDirectory();
    out.add((
      id: 'subtitleCache',
      dir: Directory(p.join(support.path, 'subtitle_translations')),
    ));
    out.add((id: 'logs', dir: Directory(p.join(support.path, 'logs'))));
    final docs = await getApplicationDocumentsDirectory();
    out.add((
      id: 'backups',
      dir: Directory(p.join(docs.path, 'anikumo_backups')),
    ));
    return out;
  }

  /// Scans all roots and returns the ranked largest files.
  /// A file seen via two roots (temp contains image cache)
  /// keeps the first, more specific category.
  static Future<List<LargeFileEntry>> scan({int limit = 50}) async {
    final seen = <String>{};
    final entries = <LargeFileEntry>[];
    for (final root in await roots()) {
      if (!await root.dir.exists()) continue;
      try {
        await for (final entity in root.dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          if (!seen.add(p.normalize(entity.path))) continue;
          try {
            final stat = await entity.stat();
            if (stat.type == FileSystemEntityType.file && stat.size > 0) {
              entries.add(
                LargeFileEntry(
                  path: entity.path,
                  bytes: stat.size,
                  categoryId: root.id,
                ),
              );
            }
          } catch (_) {}
        }
      } catch (_) {}
    }
    return rankLargeFiles(entries, limit: limit);
  }

  /// Deletes one file after re-validating the root guard.
  /// Returns false when refused or already gone.
  static Future<bool> deleteEntry(LargeFileEntry entry) async {
    final allowed = [for (final r in await roots()) r.dir.path];
    if (!isDeletableLargeFile(entry.path, allowed)) return false;
    try {
      final file = File(entry.path);
      if (!await file.exists()) return false;
      await file.delete();
      return true;
    } catch (_) {
      return false;
    }
  }
}
