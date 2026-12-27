import 'package:flutter/widgets.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:liuguang_models/liuguang_models.dart';
import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/pages/liuguang/film_widgets.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/title_text.dart';

/// Batch 275 (#43/#45): cross-zone aggregation of the
/// user's own library — one mixed "continue" list for
/// the home rail (#45) and per-zone favorite shelves
/// for the overview page (#43). Read-only: every entry
/// opens the owning zone's own detail page through
/// that zone's established route, and nothing here
/// writes to any zone's store.

class ContinueEntry {
  final String zone; // 'anime' | 'manga' | 'novel' | 'film'
  final String title;
  final String subtitle;
  final String coverUrl;
  final int updatedAtMs;
  final void Function(BuildContext context) open;

  /// Batch 290: watched/read fraction in [0, 1] when
  /// the owning zone stores a total (manga page /
  /// totalPages, film position / duration). Anime
  /// history stores an episode position with no total
  /// and novel progress a chapter index with no chapter
  /// count, so those stay null and the home rail draws
  /// no progress bar rather than a fabricated one.
  final double? progress;

  /// Batch 290: anime entries carry their item and
  /// episode so the immersive hero can offer
  /// 「继续播放 第N集」 and the collect toggle without
  /// re-reading history. Null for other zones.
  final BangumiItem? bangumiItem;
  final int? episode;

  const ContinueEntry({
    required this.zone,
    required this.title,
    required this.subtitle,
    required this.coverUrl,
    required this.updatedAtMs,
    required this.open,
    this.progress,
    this.bangumiItem,
    this.episode,
  });
}

/// Merges per-zone continue lists into one rail order:
/// most recently touched first, capped per zone so one
/// binge cannot flood the rail.
List<ContinueEntry> mergeContinueEntries(
  List<ContinueEntry> all, {
  int perZoneCap = 6,
  int totalCap = 12,
}) {
  final sorted = [...all]
    ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  final counts = <String, int>{};
  final out = <ContinueEntry>[];
  for (final entry in sorted) {
    final count = counts[entry.zone] ?? 0;
    if (count >= perZoneCap) continue;
    counts[entry.zone] = count + 1;
    out.add(entry);
    if (out.length >= totalCap) break;
  }
  return out;
}

/// Batch 308: a zone home's hero takes only its OWN
/// zone's continue entries (device screenshot: the
/// anime home hero was a manga entry labelled
/// 继续观看）. The mixed list stays for the cross-zone
/// continue rail. Pure.
List<ContinueEntry> continueEntriesForZone(
  List<ContinueEntry> entries,
  String zone,
) => [
  for (final entry in entries)
    if (entry.zone == zone) entry,
];

/// Batch 308: human episode label from a film history
/// row's episode id ('mediaId::line::ep',
/// zero-based tail) — the raw id is an internal key
/// and must never reach the UI. '' when the id carries
/// no episode number.
String filmContinueSubtitle(String? episodeId) {
  if (episodeId == null || episodeId.isEmpty) return '';
  final tail = int.tryParse(episodeId.split('::').last);
  if (tail == null) return '';
  return S.f('第 {} 集', [tail + 1]);
}

/// B351 (#12): timeline bucket for a continue entry —
/// 0 today, 1 yesterday, 2 earlier. Pure; [now] injected
/// so the boundary is unit-testable.
int continueTimelineBucket(int updatedAtMs, DateTime now) {
  final at = DateTime.fromMillisecondsSinceEpoch(updatedAtMs);
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return 0;
  if (diff == 1) return 1;
  return 2;
}

/// B351 (#12): zone filter for the timeline page; '' or
/// 'all' keeps every zone. Order is preserved.
List<ContinueEntry> filterContinueByZone(
  List<ContinueEntry> entries,
  String zone,
) {
  if (zone.isEmpty || zone == 'all') return entries;
  return [
    for (final entry in entries)
      if (entry.zone == zone) entry,
  ];
}

abstract final class CrossZoneLibrary {
  /// The mixed continue list (#45). Film entries need
  /// the engine, hence async; failures in one zone
  /// never sink the others. B351 (#12): caps are
  /// parameters so the timeline page can ask for more
  /// than the home rail shows.
  static Future<List<ContinueEntry>> continueEntries({
    int perZoneCap = 6,
    int totalCap = 12,
  }) async {
    // B376: guest mode gets no continue list at all,
    // whichever caller asks (home rail, film shelf,
    // deep links, home widget).
    if (PrivacyGate.guestMode) return const [];
    final entries = <ContinueEntry>[];
    // B375: locked privacy-space works never enter the
    // continue list, whichever zone they belong to.
    final hidden = PrivacySpace.hiddenChecker();

    // Anime: watch history.
    try {
      final histories = [...GStorage.histories.values]
        ..sort((a, b) => b.lastWatchTime.compareTo(a.lastWatchTime));
      for (final history in histories
          .where((h) => !hidden('anime:${h.bangumiItem.id}'))
          .take(perZoneCap + 2)) {
        final item = history.bangumiItem;
        entries.add(
          ContinueEntry(
            zone: 'anime',
            title: cleanTitleText(item.nameCn.isNotEmpty ? item.nameCn : item.name),
            subtitle: history.lastWatchEpisodeName.isNotEmpty
                ? history.lastWatchEpisodeName
                : '第 ${history.lastWatchEpisode} 集',
            coverUrl: item.images['common'] ?? '',
            updatedAtMs: history.lastWatchTime.millisecondsSinceEpoch,
            bangumiItem: item,
            episode: history.lastWatchEpisode,
            open: (context) => context.pushNamed('/info/', arguments: item),
          ),
        );
      }
    } catch (_) {}

    // Manga: reading progress.
    try {
      final progress = [...MangaLibraryStore.loadProgressList()]
        ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
      for (final entry in progress
          .where((e) => !hidden('manga:${e.key}'))
          .take(perZoneCap + 2)) {
        final item = MangaItem(
          id: entry.mangaId,
          title: cleanTitleText(entry.mangaTitle),
          description: '',
          coverUrl: entry.coverUrl,
          author: '',
          status: '',
          year: null,
          tags: const [],
          source: entry.mangaSource,
        );
        entries.add(
          ContinueEntry(
            zone: 'manga',
            title: cleanTitleText(entry.mangaTitle),
            subtitle: entry.chapterLabel,
            coverUrl: entry.coverUrl,
            updatedAtMs: entry.updatedAtMs,
            progress: entry.totalPages > 0
                ? (entry.page + 1) / entry.totalPages
                : null,
            open: (context) =>
                context.pushNamed('/manga/detail', arguments: item),
          ),
        );
      }
    } catch (_) {}

    // Novel: reading progress.
    try {
      final progress = [...NovelLibraryStore.loadProgressList()]
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final entry in progress
          .where((e) => !hidden('novel:${e.item.storageKey}'))
          .take(perZoneCap + 2)) {
        final NovelItem item = entry.item;
        entries.add(
          ContinueEntry(
            zone: 'novel',
            title: cleanTitleText(item.title),
            subtitle: entry.chapterTitle,
            coverUrl: item.coverUrl,
            updatedAtMs: entry.updatedAt,
            open: (context) =>
                context.pushNamed('/novel/detail', arguments: item),
          ),
        );
      }
    } catch (_) {}

    // Film: engine continue-watching.
    try {
      final engine = await VideoEngineService.instance.engine();
      // B376: fetch wide, filter hidden first, then
      // limit — limiting before filtering let hidden
      // rows eat the cap and underfill the rail.
      final rows = (await engine.history.continueWatching(limit: 200))
          .where((row) => !hidden('film:${row.mediaId}'))
          .take(perZoneCap + 2)
          .toList();
      final favorites = await engine.favorites.list();
      final snapshots = <String, Map<String, dynamic>>{
        for (final f in favorites)
          if (f.mediaSnapshot.isNotEmpty) f.mediaId: f.mediaSnapshot,
      };
      for (final row in rows) {
        if (hidden('film:${row.mediaId}')) continue;
        final snapshot = snapshots[row.mediaId];
        entries.add(
          ContinueEntry(
            zone: 'film',
            title: cleanTitleText(row.title),
            subtitle: filmContinueSubtitle(row.episodeId),
            coverUrl: snapshot?['coverUrl']?.toString() ?? '',
            updatedAtMs: row.lastPlayedAt.millisecondsSinceEpoch,
            progress: row.duration.inMilliseconds > 0
                ? row.position.inMilliseconds / row.duration.inMilliseconds
                : null,
            open: (context) {
              if (snapshot != null) {
                openFilmDetail(context, TVSeries.mediaFromJson(snapshot));
              } else {
                context.pushNamed('/film/history');
              }
            },
          ),
        );
      }
    } catch (_) {}

    return mergeContinueEntries(entries, perZoneCap: perZoneCap, totalCap: totalCap);
  }

  /// Per-zone favorite counts for the overview header.
  static Future<Map<String, int>> favoriteCounts() async {
    // B375: counts must not leak how many hidden works exist.
    final hidden = PrivacySpace.hiddenChecker();
    var filmCount = 0;
    try {
      final engine = await VideoEngineService.instance.engine();
      filmCount = (await engine.favorites.list())
          .where((f) => !hidden('film:${f.mediaId}'))
          .length;
    } catch (_) {}
    return {
      'anime': GStorage.collectibles.values
          .where((c) => !hidden('anime:${c.bangumiItem.id}'))
          .length,
      'manga': MangaLibraryStore.loadFavorites()
          .where((m) => !hidden('manga:${m.key}'))
          .length,
      'novel': NovelLibraryStore.loadFavorites()
          .where((n) => !hidden('novel:${n.storageKey}'))
          .length,
      'film': filmCount,
    };
  }
}
