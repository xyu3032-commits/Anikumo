import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'package:anikumo/services/manga/manga_image_pipeline.dart';

/// Batch 51: the manga reader's own page cache.
///
/// Reader pages used to share CachedNetworkImage's default
/// cache manager with every cover in the app — capped at 200
/// objects for the WHOLE app. Heavy reading filled it with
/// full-size pages; browsing covers then evicted the pages
/// (and vice versa), so the more the app was used the more
/// re-download/re-decode churn every scroll hit. The reader
/// now has a dedicated store sized for reading: up to 1500
/// pages kept for two weeks. Covers keep the default store.
// B408: must mix in ImageCacheManager or
// CachedNetworkImage ignores memCacheWidth entirely
// (assertion in debug, silent in release) and every
// page decodes at full original resolution.
class _MangaImageCacheManager extends CacheManager
    with ImageCacheManager {
  _MangaImageCacheManager(super.config);
}

final CacheManager mangaPageCacheManager = _MangaImageCacheManager(
  Config(
    'anikumoMangaPagesV2',
    // Batch 87: cap the on-disk page cache tighter (1500 -> 800
    // objects, 14 -> 10 days). 800 pages still covers several
    // chapters of resume-reading headroom, while the worst-case
    // storage footprint roughly halves.
    // Batch 239: 10 days / 800 -> 7 days / 500 ("less
    // cache" pass; the byte budget halved alongside in
    // cache_budget_trimmer.dart). Resume-reading a recent
    // chapter still hits the store.
    stalePeriod: const Duration(days: 7),
    maxNrOfCacheObjects: 500,
    // Batch 185: downloads pass the image-magic check
    // before they may enter the store (see
    // MangaImageFileService) — a 200 HTML challenge page
    // is no longer cached as a page for ten days.
    fileService: MangaImageFileService(
      gated: true,
      priority: MangaImagePriority.visible,
    ),
  ),
);
