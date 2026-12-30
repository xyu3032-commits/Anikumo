import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:anikumo/services/download/download_directory_service.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/privacy/hidden_titles.dart';
import 'package:anikumo/services/storage/storage_analysis.dart';

/// B391 (#13): per-work storage ranking. Each top-level
/// entry under the anime/manga/film download roots is
/// one work; rows sort by size and carry a cleanup
/// suggestion when large, or old and not small. Hidden
/// works are filtered by title while locked, and the
/// page never deletes — it only ranks and suggests.
class WorkStorageRow {
  const WorkStorageRow({
    required this.zone,
    required this.name,
    required this.path,
    required this.bytes,
    required this.modifiedMs,
    required this.suggestCleanup,
  });

  /// anime / manga / film.
  final String zone;
  final String name;
  final String path;
  final int bytes;
  final int modifiedMs;
  final bool suggestCleanup;
}

bool suggestWorkCleanup({
  required int bytes,
  required int modifiedMs,
  required int nowMs,
}) {
  const mb = 1024 * 1024;
  if (bytes >= 500 * mb) return true;
  final ageDays = (nowMs - modifiedMs) ~/ Duration.millisecondsPerDay;
  return bytes >= 100 * mb && ageDays >= 90;
}

/// Ranks [entries] (name, path, bytes, modifiedMs) of one
/// zone; hidden titles dropped, largest first.
List<WorkStorageRow> rankWorkEntries(
  String zone,
  List<({String name, String path, int bytes, int modifiedMs})> entries, {
  required int nowMs,
  Set<String> hiddenTitles = const {},
}) {
  final rows = [
    for (final e in entries)
      if (e.bytes > 0 &&
          !mentionsHiddenTitle(e.name, hiddenTitles) &&
          !hiddenTitles.any((t) => t.isNotEmpty && e.name.contains(t)))
        WorkStorageRow(
          zone: zone,
          name: e.name,
          path: e.path,
          bytes: e.bytes,
          modifiedMs: e.modifiedMs,
          suggestCleanup: suggestWorkCleanup(
            bytes: e.bytes,
            modifiedMs: e.modifiedMs,
            nowMs: nowMs,
          ),
        ),
  ]..sort((a, b) => b.bytes.compareTo(a.bytes));
  return rows;
}

abstract final class WorkStorageRanking {
  static Future<List<WorkStorageRow>> measure({int? nowMs}) async {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final hidden = hiddenWorkTitles();
    final roots = <(String, Future<Directory> Function())>[
      (
        'anime',
        () async => Directory(
          await DownloadDirectoryService().getDownloadDirectory(),
        ),
      ),
      ('manga', () => MangaDownloadStore.root()),
      (
        'film',
        () => VideoEngineService.instance.downloadsDirectory(),
      ),
    ];
    final rows = <WorkStorageRow>[];
    for (final (zone, rootOf) in roots) {
      try {
        final root = await rootOf();
        if (!await root.exists()) continue;
        final entries =
            <({String name, String path, int bytes, int modifiedMs})>[];
        await for (final entity in root.list(followLinks: false)) {
          try {
            final stat = await entity.stat();
            final bytes = entity is Directory
                ? await directorySize(entity)
                : stat.size;
            entries.add((
              name: p.basename(entity.path),
              path: entity.path,
              bytes: bytes,
              modifiedMs: stat.modified.millisecondsSinceEpoch,
            ));
          } catch (_) {}
        }
        rows.addAll(
          rankWorkEntries(zone, entries, nowMs: now, hiddenTitles: hidden),
        );
      } catch (_) {}
    }
    rows.sort((a, b) => b.bytes.compareTo(a.bytes));
    return rows;
  }
}
