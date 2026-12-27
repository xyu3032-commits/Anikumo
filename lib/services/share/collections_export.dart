import 'dart:convert';

import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 324 (#11): export all four zones' collections as
/// one JSON document or one CSV table (title / status /
/// rating / progress / source). Pure builders are unit
/// tested; [gather] reads each zone through its public
/// store API only. No tokens or credentials are included.
class CollectionExportRow {
  const CollectionExportRow({
    required this.zone,
    required this.title,
    this.status = '',
    this.rating = '',
    this.progress = '',
    this.source = '',
  });

  /// anime / manga / novel / film
  final String zone;
  final String title;
  final String status;
  final String rating;
  final String progress;
  final String source;

  Map<String, dynamic> toJson() => {
        'zone': zone,
        'title': title,
        'status': status,
        'rating': rating,
        'progress': progress,
        'source': source,
      };
}

class CollectionsExport {
  CollectionsExport._();

  static const _animeStatus = {
    1: '在看',
    2: '想看',
    3: '搁置',
    4: '看过',
    5: '抛弃',
  };

  static String buildJson(
    List<CollectionExportRow> rows, {
    DateTime? exportedAt,
  }) {
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'anikumo',
      'kind': 'collections-export',
      'version': 1,
      'exportedAt': (exportedAt ?? DateTime.now()).toIso8601String(),
      'count': rows.length,
      'items': [for (final r in rows) r.toJson()],
    });
  }

  static String _csvCell(String value) {
    if (value.contains(',') ||
        value.contains('"') ||
        value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }

  static String buildCsv(List<CollectionExportRow> rows) {
    final buffer = StringBuffer('zone,title,status,rating,progress,source\n');
    for (final r in rows) {
      buffer.writeln([
        r.zone,
        r.title,
        r.status,
        r.rating,
        r.progress,
        r.source,
      ].map(_csvCell).join(','));
    }
    return buffer.toString();
  }

  /// Film snapshot map → row (tolerant of snapshot shape).
  static CollectionExportRow filmRow(Map<String, dynamic> snapshot) {
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = snapshot[k]?.toString().trim() ?? '';
        if (v.isNotEmpty) return v;
      }
      return '';
    }

    return CollectionExportRow(
      zone: 'film',
      title: pick(['title', 'name', 'vod_name']),
      rating: pick(['rating', 'score', 'vod_score']),
      source: pick(['source', 'sourceName', 'sourceId']),
    );
  }

  static Future<List<CollectionExportRow>> gather() async {
    final rows = <CollectionExportRow>[];
    // B375: locked privacy-space works are excluded.
    final hidden = PrivacySpace.hiddenChecker();

    for (final c in GStorage.collectibles.values) {
      if (hidden('anime:${c.bangumiItem.id}')) continue;
      final item = c.bangumiItem;
      rows.add(CollectionExportRow(
        zone: 'anime',
        title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
        status: _animeStatus[c.type] ?? '${c.type}',
        rating: item.ratingScore > 0
            ? item.ratingScore.toStringAsFixed(1)
            : '',
        source: 'bangumi:${item.id}',
      ));
    }

    final mangaProgress = {
      for (final p in MangaLibraryStore.loadProgressList()) p.key: p,
    };
    for (final f in MangaLibraryStore.loadFavorites()) {
      if (hidden('manga:${f.key}')) continue;
      final p = mangaProgress[f.key];
      rows.add(CollectionExportRow(
        zone: 'manga',
        title: f.title,
        progress: p == null
            ? ''
            : '${p.chapterLabel} ${p.page + 1}/${p.totalPages}',
        source: f.source,
      ));
    }

    final novelProgress = {
      for (final p in NovelLibraryStore.loadProgressList())
        p.item.storageKey: p,
    };
    for (final f in NovelLibraryStore.loadFavorites()) {
      if (hidden('novel:${f.storageKey}')) continue;
      final p = novelProgress[f.storageKey];
      rows.add(CollectionExportRow(
        zone: 'novel',
        title: f.title,
        progress: p == null ? '' : p.chapterTitle,
        source: f.sourceName.isNotEmpty ? f.sourceName : f.source,
      ));
    }

    try {
      final service = VideoEngineService.instance;
      service.loadRegistry();
      if (service.hasSources) {
        final engine = await service.engine();
        for (final favorite in await engine.favorites.list()) {
          if (hidden('film:${favorite.mediaId}')) continue;
          final snapshot = favorite.mediaSnapshot;
          if (snapshot.isNotEmpty) rows.add(filmRow(snapshot));
        }
      }
    } catch (_) {
      // Film zone unavailable (no sources / engine error):
      // export the other three zones rather than fail.
    }

    return rows;
  }
}
