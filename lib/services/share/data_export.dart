import 'dart:convert';

import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B363 (#57): full viewing-data export — history,
/// favorites and progress from all four zones as one
/// CSV table or one JSON document. Pure builders are
/// unit tested; [gather] reads each zone through its
/// public store API only. No tokens or credentials.
/// Fields a zone does not record stay empty, and a
/// zone that fails to load is skipped, not faked.
class DataExportRow {
  const DataExportRow({
    required this.zone,
    required this.category,
    required this.title,
    this.detail = '',
    this.progress = '',
    this.updatedAt = '',
    this.source = '',
  });

  /// anime / manga / novel / film
  final String zone;

  /// favorite / history / progress
  final String category;
  final String title;
  final String detail;
  final String progress;

  /// ISO-8601, '' when the zone records no timestamp.
  final String updatedAt;
  final String source;

  Map<String, dynamic> toJson() => {
    'zone': zone,
    'category': category,
    'title': title,
    'detail': detail,
    'progress': progress,
    'updatedAt': updatedAt,
    'source': source,
  };
}

abstract final class DataExport {
  static const _animeStatus = {1: '在看', 2: '想看', 3: '搁置', 4: '看过', 5: '抛弃'};

  static String buildJson(List<DataExportRow> rows, {DateTime? exportedAt}) {
    final counts = <String, int>{};
    for (final r in rows) {
      counts['${r.zone}/${r.category}'] =
          (counts['${r.zone}/${r.category}'] ?? 0) + 1;
    }
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'anikumo',
      'kind': 'viewing-data-export',
      'version': 1,
      'exportedAt': (exportedAt ?? DateTime.now()).toIso8601String(),
      'count': rows.length,
      'counts': counts,
      'items': [for (final r in rows) r.toJson()],
    });
  }

  static String _csvCell(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }

  static String buildCsv(List<DataExportRow> rows) {
    final buffer = StringBuffer(
      'zone,category,title,detail,progress,updatedAt,source\n',
    );
    for (final r in rows) {
      buffer.writeln(
        [
          r.zone,
          r.category,
          r.title,
          r.detail,
          r.progress,
          r.updatedAt,
          r.source,
        ].map(_csvCell).join(','),
      );
    }
    return buffer.toString();
  }

  static String _isoMs(int ms) =>
      ms <= 0 ? '' : DateTime.fromMillisecondsSinceEpoch(ms).toIso8601String();

  static Future<List<DataExportRow>> gather() async {
    final rows = <DataExportRow>[];
    // B375: locked privacy-space works are excluded from
    // exports; unlock first to include them.
    final hidden = PrivacySpace.hiddenChecker();

    for (final c in GStorage.collectibles.values) {
      if (hidden('anime:${c.bangumiItem.id}')) continue;
      final item = c.bangumiItem;
      rows.add(
        DataExportRow(
          zone: 'anime',
          category: 'favorite',
          title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
          detail: _animeStatus[c.type] ?? '${c.type}',
          updatedAt: c.time.toIso8601String(),
          source: 'bangumi:${item.id}',
        ),
      );
    }
    for (final h in GStorage.histories.values) {
      if (hidden('anime:${h.bangumiItem.id}')) continue;
      final item = h.bangumiItem;
      final watched = h.progresses.values
          .map((p) => p.episode)
          .fold(0, (a, b) => a > b ? a : b);
      rows.add(
        DataExportRow(
          zone: 'anime',
          category: 'history',
          title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
          detail: h.lastWatchEpisodeName,
          progress: h.lastWatchEpisode > 0
              ? 'episode ${h.lastWatchEpisode}'
              : (watched > 0 ? 'episode $watched' : ''),
          updatedAt: h.lastWatchTime.toIso8601String(),
          source: h.adapterName,
        ),
      );
    }

    for (final f in MangaLibraryStore.loadFavorites()) {
      if (hidden('manga:${f.key}')) continue;
      rows.add(
        DataExportRow(
          zone: 'manga',
          category: 'favorite',
          title: f.title,
          source: f.source,
        ),
      );
    }
    for (final p in MangaLibraryStore.loadProgressList()) {
      if (hidden('manga:${p.key}')) continue;
      rows.add(
        DataExportRow(
          zone: 'manga',
          category: 'progress',
          title: p.mangaTitle,
          detail: p.chapterLabel,
          progress: p.totalPages > 0
              ? '${p.page + 1}/${p.totalPages}'
              : '${p.page + 1}',
          updatedAt: _isoMs(p.updatedAtMs),
          source: p.mangaSource,
        ),
      );
    }

    for (final f in NovelLibraryStore.loadFavorites()) {
      if (hidden('novel:${f.storageKey}')) continue;
      rows.add(
        DataExportRow(
          zone: 'novel',
          category: 'favorite',
          title: f.title,
          detail: f.author,
          source: f.sourceName.isNotEmpty ? f.sourceName : f.source,
        ),
      );
    }
    for (final p in NovelLibraryStore.loadProgressList()) {
      if (hidden('novel:${p.item.storageKey}')) continue;
      rows.add(
        DataExportRow(
          zone: 'novel',
          category: 'progress',
          title: p.item.title,
          detail: p.chapterTitle,
          progress: 'chapter ${p.chapterIndex + 1}',
          updatedAt: _isoMs(p.updatedAt),
          source: p.item.sourceName.isNotEmpty
              ? p.item.sourceName
              : p.item.source,
        ),
      );
    }

    try {
      final service = VideoEngineService.instance;
      service.loadRegistry();
      if (service.hasSources) {
        final engine = await service.engine();
        for (final favorite in await engine.favorites.list()) {
          if (hidden('film:${favorite.mediaId}')) continue;
          final snapshot = favorite.mediaSnapshot;
          if (snapshot.isEmpty) continue;
          rows.add(
            DataExportRow(
              zone: 'film',
              category: 'favorite',
              title:
                  snapshot['title']?.toString() ??
                  snapshot['name']?.toString() ??
                  '',
              source:
                  snapshot['sourceName']?.toString() ??
                  snapshot['source']?.toString() ??
                  '',
            ),
          );
        }
        for (final h in await engine.history.list(limit: 1000)) {
          if (hidden('film:${h.mediaId}')) continue;
          final tail = int.tryParse((h.episodeId ?? '').split('::').last);
          rows.add(
            DataExportRow(
              zone: 'film',
              category: 'history',
              title: h.title,
              progress: tail == null ? '' : 'episode ${tail + 1}',
              updatedAt: h.lastPlayedAt.toIso8601String(),
              source: h.mediaId,
            ),
          );
        }
      }
    } catch (_) {
      // Film zone unavailable: export the other zones.
    }
    return rows;
  }
}
