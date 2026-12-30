import 'package:liuguang_models/liuguang_models.dart';

import 'package:anikumo/services/collect/collect_insights.dart';
import 'package:anikumo/services/collect/watch_progress.dart';
import 'package:anikumo/services/cross_zone/favorite_tags.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B381: flattens the four zones' favorites into
/// [WorkRef]s plus timeline events and broadcast slots.
/// Privacy-hidden works are excluded while locked.
Future<
  ({
    List<WorkRef> refs,
    List<TimelineEvent> events,
    List<({String title, int weekday})> slots,
  })
>
loadCollectInsights() async {
  final hidden = PrivacySpace.hiddenChecker();
  final tags = FavoriteTags.load();
  final refs = <WorkRef>[];
  final events = <TimelineEvent>[];
  final slots = <({String title, int weekday})>[];
  final watched = watchedEpisodesById(GStorage.histories.values.toList());
  // B387 (#8): per-title playback sources, so the merge
  // dialog can tell same-title copies apart.
  final animeSources = <int, Set<String>>{};
  for (final h in GStorage.histories.values) {
    if (h.adapterName.isNotEmpty) {
      animeSources.putIfAbsent(h.bangumiItem.id, () => {}).add(h.adapterName);
    }
  }
  for (final c in GStorage.collectibles.values) {
    final item = c.bangumiItem;
    final key = FavoriteTags.animeKey(item.id);
    if (hidden(key)) continue;
    final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
    final total = item.totalEpisodes;
    refs.add(
      WorkRef(
        zone: 'anime',
        key: key,
        title: title,
        status: c.type,
        rating: item.ratingScore,
        progress: total > 0
            ? ((watched[item.id] ?? 0) / total).clamp(0, 1).toDouble()
            : 0,
        collectedAt: c.time,
        tags: FavoriteTags.tagsFor(tags, key),
        year: _yearOf(item.airDate),
        source: (animeSources[item.id] ?? const <String>{}).join(' / '),
        episode: watched[item.id] ?? 0,
        totalEpisodes: total,
      ),
    );
    events.add(
      TimelineEvent(
        at: c.time,
        kind: TimelineKind.collected,
        zone: 'anime',
        title: title,
      ),
    );
    if (c.type == 1) slots.add((title: title, weekday: item.airWeekday));
  }
  for (final h in GStorage.histories.values) {
    final title = h.bangumiItem.nameCn.isNotEmpty
        ? h.bangumiItem.nameCn
        : h.bangumiItem.name;
    if (hidden(FavoriteTags.animeKey(h.bangumiItem.id))) continue;
    events.add(
      TimelineEvent(
        at: h.lastWatchTime,
        kind: TimelineKind.watched,
        zone: 'anime',
        title: title,
        detail: '${h.lastWatchEpisode}',
      ),
    );
  }
  final mangaProgress = {
    for (final p in MangaLibraryStore.loadProgressList()) p.key: p,
  };
  for (final f in MangaLibraryStore.loadFavorites()) {
    final key = FavoriteTags.mangaKey(f.key);
    if (hidden(key)) continue;
    final p = mangaProgress[f.key];
    refs.add(
      WorkRef(
        zone: 'manga',
        key: key,
        title: f.title,
        // B387 (#8): real reading progress, so the keeper
        // is the furthest-read copy, not an arbitrary one.
        progress: p != null && p.totalPages > 0
            ? ((p.page + 1) / p.totalPages).clamp(0, 1).toDouble()
            : 0,
        tags: FavoriteTags.tagsFor(tags, key),
        source: f.source,
        episode: _firstNumber(p?.chapterLabel),
      ),
    );
    if (p != null) {
      events.add(
        TimelineEvent(
          at: DateTime.fromMillisecondsSinceEpoch(p.updatedAtMs),
          kind: TimelineKind.updated,
          zone: 'manga',
          title: f.title,
          detail: p.chapterLabel,
        ),
      );
    }
  }
  final novelProgress = {
    for (final p in NovelLibraryStore.loadProgressList()) p.item.storageKey: p,
  };
  for (final item in NovelLibraryStore.loadFavorites()) {
    final key = FavoriteTags.novelKey(item.storageKey);
    if (hidden(key)) continue;
    final p = novelProgress[item.storageKey];
    refs.add(
      WorkRef(
        zone: 'novel',
        key: key,
        title: item.title,
        tags: FavoriteTags.tagsFor(tags, key),
        source: item.sourceName.isNotEmpty ? item.sourceName : item.source,
        episode: p?.chapterIndex ?? 0,
      ),
    );
    if (p != null) {
      events.add(
        TimelineEvent(
          at: DateTime.fromMillisecondsSinceEpoch(p.updatedAt),
          kind: TimelineKind.updated,
          zone: 'novel',
          title: item.title,
          detail: p.chapterTitle,
        ),
      );
    }
  }
  try {
    final engine = await VideoEngineService.instance.engine();
    // B387 (#8): furthest film progress per media id.
    final filmEpisode = <String, int>{};
    final filmProgress = <String, double>{};
    try {
      for (final h in await engine.history.list(limit: 1000)) {
        final ep = _firstNumber(h.episodeId);
        if (ep > (filmEpisode[h.mediaId] ?? 0)) filmEpisode[h.mediaId] = ep;
        if (h.progress > (filmProgress[h.mediaId] ?? 0)) {
          filmProgress[h.mediaId] = h.progress;
        }
      }
    } catch (_) {
      // Progress is best-effort; favorites still load.
    }
    for (final f in await engine.favorites.list()) {
      if (f.mediaSnapshot.isEmpty) continue;
      final key = FavoriteTags.filmKey(f.mediaId);
      if (hidden(key)) continue;
      final media = TVSeries.mediaFromJson(f.mediaSnapshot);
      refs.add(
        WorkRef(
          zone: 'film',
          key: key,
          title: media.title,
          rating: media.rating.score,
          progress: filmProgress[f.mediaId] ?? 0,
          collectedAt: f.createdAt,
          tags: FavoriteTags.tagsFor(tags, key),
          year: media.year,
          source: media.sourceId,
          episode: filmEpisode[f.mediaId] ?? 0,
          totalEpisodes: media is TVSeries ? media.totalEpisodes : 0,
        ),
      );
      events.add(
        TimelineEvent(
          at: f.createdAt,
          kind: TimelineKind.collected,
          zone: 'film',
          title: media.title,
        ),
      );
    }
  } catch (_) {}
  return (refs: refs, events: events, slots: slots);
}

/// B387 (#8): leading year of an air-date string.
int? _yearOf(String airDate) {
  final year = int.tryParse(airDate.split('-').first.trim());
  return (year != null && year > 0) ? year : null;
}

/// First integer in a chapter/episode label (0 = none).
int _firstNumber(String? label) {
  if (label == null) return 0;
  final match = RegExp(r'\d+').firstMatch(label);
  return match == null ? 0 : int.tryParse(match.group(0)!) ?? 0;
}
