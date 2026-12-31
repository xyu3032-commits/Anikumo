import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/pages/manga/manga_detail_page.dart';
import 'package:anikumo/services/gap29/gap29_wiring.dart';
import 'package:anikumo/services/manga/manga_features.dart';
import 'package:anikumo/services/network/metered_network_service.dart';
import 'package:anikumo/services/manga/manga_image_enhance.dart';
import 'package:anikumo/services/manga/manga_auto_scroll.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/pages/manga/manga_translation_overlay.dart';
import 'package:anikumo/pages/reader/eye_care_widgets.dart';
import 'package:anikumo/services/manga/manga_colorize.dart';
import 'package:anikumo/services/manga/manga_page_translation.dart';
import 'package:anikumo/services/manga/remote_ocr.dart';
import 'package:anikumo/services/manga/reader_spread.dart';
import 'package:anikumo/services/subtitle/subtitle_translator.dart';
import 'package:anikumo/pages/manga/manga_panel_view.dart';
import 'package:anikumo/pages/manga/manga_widgets.dart';
import 'package:anikumo/services/manga/manga_api.dart';
import 'package:anikumo/services/reader_chrome_prefs.dart';
import 'package:anikumo/services/manga/manga_image_pipeline.dart';
import 'package:anikumo/services/manga/manga_engine_extras.dart';
import 'package:anikumo/services/manga/manga_load_governor.dart';
import 'package:anikumo/services/manga/manga_perf_utils.dart';
import 'package:anikumo/services/manga/manga_page_cache.dart';
import 'package:anikumo/services/manga/js/js_manga_source.dart';
import 'package:anikumo/services/manga/manga_header_probe.dart';
import 'package:anikumo/services/manga/manga_source.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';
import 'package:anikumo/services/manga/manga_sources.dart';
import 'package:anikumo/services/storage/cache_budget_trimmer.dart';
import 'package:anikumo/services/manga/reader_settings.dart';
import 'package:anikumo/services/ui/app_extras.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// The manga reader, driven by the Venera-style reading settings:
/// gallery modes left-to-right and right-to-left (RTL), continuous
/// scroll, tap-to-turn with optional reversal, page animation,
/// a page-number chip, auto page turning and keep-screen-on.
class MangaReaderPage extends StatefulWidget {
  const MangaReaderPage({super.key, required this.args});

  final MangaReaderArgs args;

  @override
  State<MangaReaderPage> createState() => _MangaReaderPageState();
}

class _MangaReaderPageState extends State<MangaReaderPage> {
  // Batch 21: failed pages used to be dead ends (a broken
  // icon forever). Tapping one evicts its cached entry and
  // rebuilds the image under a fresh key.
  // Batch 90: the nonce is per page — retrying one failed
  // page no longer re-keys (and reloads) every page on
  // screen.
  final Map<String, int> _pageRetryNonces = {};

  int _nonceFor(String url) => _pageRetryNonces[url] ?? 0;

  void _retryPage(String url) {
    unawaited(CachedNetworkImage.evictFromCache(url));
    // Batch 112: the reader's images live in the page
    // cache manager, not CachedNetworkImage's default
    // store — evict there too, or a poisoned entry is
    // served again and the retry can never succeed.
    unawaited(mangaPageCacheManager.removeFile(url));
    setState(() => _pageRetryNonces[url] = _nonceFor(url) + 1);
  }

  /// Batch 90: pages that already spent their one automatic
  /// retry in this chapter (see _PageError below). Cleared
  /// whenever a chapter's pages land.
  final Set<String> _autoRetriedUrls = {};

  // B398-C: raw pages as the source returned them, so a
  // header change re-adapts from the original declared
  // headers instead of layering over the old merge.
  List<MangaPage> _rawPages = const [];

  String? get _sourceRoot {
    final source = MangaSources.byId(_manga.source);
    return source is JsBackedMangaSource ? source.declaredUrl : null;
  }

  String? get _detailUrl => _manga.id.startsWith('http') ? _manga.id : null;

  List<MangaPage> _adapt(List<MangaPage> pages) =>
      MangaSourceHeaders.adaptPages(
        pages,
        sourceId: _manga.source,
        baseUrl: _sourceRoot ?? _detailUrl,
        refererHint: _detailUrl ?? _sourceRoot,
      );

  /// B398-C: 一键换头重试 — probe header combinations
  /// against this very page URL, save the winner as the
  /// source's custom headers, re-adapt and reload.
  Future<bool> _probeHeadersAndReload(String url) async {
    final result = await MangaHeaderProbe.probe(
      sourceId: _manga.source,
      targetUrls: [url, _manga.coverUrl],
      sourceRoot: _sourceRoot,
      detailUrl: _detailUrl,
    );
    if (!mounted) return false;
    if (result.ok) {
      AnikumoDialog.showToast(
        message: S.f('已找到可用请求头并保存（试了 {} 组）', [result.tried]),
      );
      setState(() => _pages = _adapt(_rawPages));
      _retryPage(url);
      return true;
    }
    AnikumoDialog.showToast(
      message: S.f('自动寻找失败：试了 {} 组都没通（最后 {}），可手动填写请求头或先网页登录', [
        result.tried,
        result.error,
      ]),
    );
    return false;
  }

  Widget _pageErrorWidget(String url, double? height, {Object? error}) {
    return _PageError(
      height: height,
      failure: classifyMangaPageError(url, error),
      canAutoRetry: error != null && !_autoRetriedUrls.contains(url),
      onAutoRetry: () {
        _autoRetriedUrls.add(url);
        _retryPage(url);
      },
      onRetry: () => _retryPage(url),
      onProbeHeaders: () => _probeHeadersAndReload(url),
    );
  }

  Widget _pageLoadingWidget(String url, {double? height}) {
    return _PageLoading(
      key: ValueKey('loading-$url#${_nonceFor(url)}'),
      height: height,
      onRetry: () => _retryPage(url),
      onProbeHeaders: () => _probeHeadersAndReload(url),
    );
  }

  late final List<MangaChapter> _chapters;
  late int _chapterIndex;
  List<MangaPage> _pages = const [];
  bool _loading = true;
  bool _failed = false;
  bool _probingChapter = false;
  bool _overlayVisible = true;
  bool _showDiag = false; // B408 reader self-diagnostic overlay

  // Batch 251: chrome auto-hide timer (see _armChromeTimer)
  // and the strip's measured page aspects (see
  // _notePageAspect).
  Timer? _chromeTimer;
  final Map<String, double> _pageAspects = {};
  double _stripFallbackAspect = 1.4;

  // Batch 234: reader-filter pack state + auto-scroll
  // pack state.
  ColorFilter? _readerFilter;
  // B353 (#18): enhancement filter, composed outside
  // the reader filter.
  ColorFilter? _enhanceFilter;
  // Batch 279 (#8): auto-trim page borders.
  bool _autoTrim = false;
  bool _autoScrolling = false;
  // B323 (#8): tap pauses (keeps the session), tap again resumes;
  // the toolbar button still starts/stops outright.
  bool _autoScrollPaused = false;
  double _autoScrollResidual = 0;
  Timer? _autoScrollTimer;
  // B351 (#9): auto-scroll hit the chapter end and the next
  // chapter is loading — resume scrolling once it lands.
  bool _resumeAutoScrollAfterLoad = false;

  // Reading settings, (re)read when the settings page closes.
  String _mode = MangaReaderModes.galleryLtr;
  bool _tapToTurn = true;
  bool _reverseTap = false;
  bool _pageAnimation = true;
  bool _showPageNumber = true;
  int _autoPageSeconds = 0;
  bool _wakelockEnabled = false;
  Timer? _autoTimer;
  // Batch 186: scroll-to-load-next-chapter state. The
  // chapter-end button stays (tap to load); reaching the
  // end by scrolling now loads the next chapter too —
  // armed once per chapter so it can never chain-fire.
  bool _autoNextArmed = true;
  Timer? _bottomDwell;
  int _autoElapsed = 0;

  // Batch 15: in-app dim (M11), pinch-zoom lock (M3), reading
  // statistics accumulation (M6) and next-chapter prefetch (M7).
  double _dim = 0;
  bool _showDimPanel = false;
  bool _zoomLocked = false;
  DateTime _statsStamp = DateTime.now();
  int _pendingPages = 0;
  bool _chapterCounted = false;
  // Batch 185: chapter-load ticket — a slow chapter fetch
  // must not land after a newer chapter was requested
  // (the novel reader's batch-30 guard, which this reader
  // never had: fast chapter hops could paint the old
  // chapter's pages under the new chapter's title and
  // record progress against the wrong chapter).
  int _loadTicket = 0;
  final Set<String> _prefetching = {};
  int _lastPrecacheMs = 0;

  // Batch 299 (#16): page image translation state.
  // Results are kept per page for the session (the
  // service also caches on disk by page bytes), the
  // overlay shows only on its own page, and the chip
  // flips between translation and original.
  final Map<int, MangaPageTranslation> _pageTranslations = {};
  bool _showOriginalText = false;
  bool _translatingPage = false;
  // Batch 311 (#13): AI colorize in flight.
  bool _colorizingPage = false;
  MlKitMangaPageOcr? _ownedOcr;
  MlKitSubtitleTranslator? _ownedTranslator;

  final ValueNotifier<int> _pageNotifier = ValueNotifier<int>(0);
  late final PageController _pageController;
  final ScrollController _scrollController = ScrollController();

  MangaItem get _manga => widget.args.manga;
  MangaChapter get _chapter => _chapters[_chapterIndex];
  int get _page => _pageNotifier.value;
  bool get _isContinuous => _mode == MangaReaderModes.continuous;
  bool get _isRtl => _mode == MangaReaderModes.galleryRtl;

  /// Landscape paged reading shows two-page spreads (batch 14).
  /// B393 (#25): fit mode off/auto/always — auto keeps
  /// the landscape/wide rule, always spreads in
  /// portrait too.
  bool _landscape = false;
  String _doublePageMode = MangaDoublePageMode.off;
  bool get _spreadActive => mangaSpreadActive(
    mode: _doublePageMode,
    continuous: _isContinuous,
    panelMode: _panelMode,
    wideOrLandscape: _landscape,
    pageCount: _pages.length,
  );

  // Batch 315 (#34): panel-by-panel reading. Mutually
  // exclusive with spreads and the continuous strip;
  // the page (and progress) is shared, so switching
  // modes never loses the place.
  bool _panelMode = false;
  bool get _panelActive => _panelMode && !_isContinuous;

  /// Gallery modes lay pages out in display order: RTL reverses
  /// it. In spread mode the unit is a spread, not a page: the
  /// display index addresses spreads and the real page is the
  /// spread's first page.
  int _displayIndexOf(int realPage) {
    if (_spreadActive) {
      final spread = spreadIndexOfPage(realPage);
      final total = spreadCount(_pages.length);
      return _isRtl ? total - 1 - spread : spread;
    }
    return _isRtl ? _pages.length - 1 - realPage : realPage;
  }

  int _realPageOf(int displayIndex) {
    if (_spreadActive) {
      final total = spreadCount(_pages.length);
      final spread = _isRtl ? total - 1 - displayIndex : displayIndex;
      return spreadFirstPage(spread).clamp(0, _pages.length - 1);
    }
    return _isRtl ? _pages.length - 1 - displayIndex : displayIndex;
  }

  /// Batch 51: the framework image cache defaults to
  /// 100MB; a long chapter at full decode width holds more
  /// than that, so late-chapter scrolling kept evicting and
  /// re-decoding pages. The reader raises the ceiling while
  /// it is open and restores it on exit.
  int? _previousImageCacheBytes;
  int? _previousImageCacheCount;

  @override
  void initState() {
    super.initState();
    final imageCache = PaintingBinding.instance.imageCache;
    _previousImageCacheBytes = imageCache.maximumSizeBytes;
    // Batch 145: 256 -> 160 MB while reading. Pages decode
    // width-capped, so ~160 MB still keeps a generous
    // window of pages resident around the reading position;
    // the old cap let a long session hold hundreds of MB of
    // long-past pages in RAM.
    // Batch 239: 160 -> 128 MB in the "less cache" pass;
    // the window around the reading position is unaffected.
    // Batch 268: SmoothMode （低内存模式） tightens the reader
    // cache further, to 64 MB — long strip chapters churn
    // less and low-RAM devices stop evicting under pressure.
    imageCache.maximumSizeBytes =
        (SmoothMode.notifier.value ? 64 : 128) * 1024 * 1024;
    // B410: also cap entry count — hundreds of small
    // decoded covers/pages otherwise linger past the
    // byte budget's intent on low-RAM devices.
    _previousImageCacheCount = imageCache.maximumSize;
    imageCache.maximumSize = SmoothMode.notifier.value ? 160 : 320;
    _chapters = widget.args.chapters;
    _chapterIndex = widget.args.chapterIndex;
    _pageController = PageController();
    _pageNotifier.value = widget.args.initialPage;
    _scrollController.addListener(_onScroll);
    _applySettings();
    _autoTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_autoPageSeconds <= 0 ||
          _isContinuous ||
          _loading ||
          _pages.isEmpty) {
        return;
      }
      _autoElapsed++;
      if (_autoElapsed >= _autoPageSeconds) {
        _autoElapsed = 0;
        final target = mangaTurnTarget(
          _page,
          _pages.length,
          spread: _spreadActive,
          forward: true,
        );
        if (target != null) {
          _goToRealPage(target);
        }
      }
    });
    _loadChapter(_chapterIndex, initialPage: widget.args.initialPage);
    _armChromeTimer();
  }

  @override
  void dispose() {
    _chromeTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _autoScrollTimer?.cancel();
    if (_previousImageCacheBytes != null) {
      PaintingBinding.instance.imageCache.maximumSizeBytes =
          _previousImageCacheBytes!;
    }
    if (_previousImageCacheCount != null) {
      PaintingBinding.instance.imageCache.maximumSize =
          _previousImageCacheCount!;
    }
    // Batch 145: leaving the reader is when the page store
    // has just grown the most — trim it back to its byte
    // budget in the background.
    unawaited(trimMangaPageCache());
    _flushStats();
    _recordProgress(force: true);
    _autoTimer?.cancel();
    _bottomDwell?.cancel();
    if (_wakelockEnabled) {
      WakelockPlus.disable();
    }
    _pageController.dispose();
    _scrollController.dispose();
    _pageNotifier.dispose();
    final ocr = _ownedOcr;
    if (ocr != null) unawaited(ocr.close());
    final translator = _ownedTranslator;
    if (translator != null) unawaited(translator.close());
    super.dispose();
  }

  void _applySettings() {
    _doublePageMode = MangaDoublePageMode.resolve(
      readSettingOrDefault(SettingsKeys.mangaDoublePageMode),
      legacyEnabled: readSettingOrDefault(SettingsKeys.mangaDoublePage),
    );
    _panelMode = readSettingOrDefault(SettingsKeys.mangaPanelMode);
    // Batch 271: a mode remembered for this work wins
    // over the global mode.
    _mode =
        MangaReaderModeMemory.modeForWork(_manga.storageKey) ??
        normalizeMangaReaderMode(
          GStorage.getSetting(SettingsKeys.mangaReaderMode),
        );
    _tapToTurn = GStorage.getSetting(SettingsKeys.mangaTapToTurn);
    _reverseTap = GStorage.getSetting(SettingsKeys.mangaReverseTap);
    _pageAnimation = GStorage.getSetting(SettingsKeys.mangaPageAnimation);
    _showPageNumber = GStorage.getSetting(SettingsKeys.mangaShowPageNumber);
    _autoPageSeconds = GStorage.getSetting(SettingsKeys.mangaAutoPageSeconds);
    _autoTrim = GStorage.getSetting(SettingsKeys.mangaAutoTrim);
    // B407: clamp stored dim — a value >= 1 from an old
    // build / imported backup paints an opaque black
    // overlay over every page (and breaks the Slider).
    final storedDim = GStorage.getSetting(SettingsKeys.mangaReaderDim);
    // B408: cap 0.5 — stacked with eye-care dim the
    // page used to reach ~12% brightness (near black).
    _dim = storedDim.isFinite ? storedDim.clamp(0.0, 0.5) : 0;
    // Batch 234: the filter follows the pack + choice.
    _readerFilter = MangaFeatures.isInstalled(MangaFeatures.readerFiltersId)
        ? MangaReaderFilters.filterFor(
            GStorage.getSetting(SettingsKeys.mangaReaderFilter),
          )
        : null;
    _enhanceFilter = MangaImageEnhance.filterFor(
      GStorage.getSetting(SettingsKeys.mangaEnhanceMode),
      GStorage.getSetting(SettingsKeys.mangaEnhanceStrength),
    );
    if (!MangaFeatures.isInstalled(MangaFeatures.autoScrollId) &&
        _autoScrolling) {
      _stopAutoScroll();
    }
    final keepOn = GStorage.getSetting(SettingsKeys.mangaKeepScreenOn);
    if (keepOn && !_wakelockEnabled) {
      _wakelockEnabled = true;
      WakelockPlus.enable();
    } else if (!keepOn && _wakelockEnabled) {
      _wakelockEnabled = false;
      WakelockPlus.disable();
    }
  }

  Future<void> _loadChapter(int index, {int initialPage = 0}) async {
    final ticket = ++_loadTicket;
    _autoNextArmed = true;
    _bottomDwell?.cancel();
    _flushStats();
    _chapterCounted = false;
    setState(() {
      _chapterIndex = index;
      _loading = true;
      _failed = false;
    });
    // Batch 15: prefetched page lists and downloaded chapters
    // open instantly, without touching the network.
    final chapter = _chapters[index];
    final cacheKey = ChapterPrefetchCache.keyOf(
      _manga.source,
      _manga.id,
      chapter.id,
    );
    final cached = ChapterPrefetchCache.peek(cacheKey);
    // B367 (#6): every non-success exit clears the
    // resume-auto-scroll flag; left set, it would restart
    // scrolling on some later, unrelated chapter load.
    List<MangaPage>? local;
    try {
      local =
          cached ??
          await MangaDownloadStore.localPages(
            _manga.source,
            _manga.id,
            chapter.id,
          );
    } catch (_) {
      _resumeAutoScrollAfterLoad = false;
      if (!mounted || ticket != _loadTicket) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
      return;
    }
    if (ticket != _loadTicket) {
      _resumeAutoScrollAfterLoad = false;
      return;
    }
    // Batch 27: a throwing page fetch previously bypassed
    // the _failed state entirely — the reader spun forever
    // instead of showing its retry UI.
    List<MangaPage> pages;
    try {
      pages = local ?? await MangaApi.fetchChapterPages(_manga, chapter);
    } catch (_) {
      _resumeAutoScrollAfterLoad = false;
      if (!mounted || ticket != _loadTicket) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
      return;
    }
    if (!mounted || ticket != _loadTicket) {
      _resumeAutoScrollAfterLoad = false;
      return;
    }
    if (pages.isEmpty) {
      // Empty chapter = failed load; the post-frame resume
      // below never runs for it.
      _resumeAutoScrollAfterLoad = false;
    }
    setState(() {
      _rawPages = pages;
      _pages = _adapt(pages);
      _autoRetriedUrls.clear();
      _loading = false;
      _failed = pages.isEmpty;
      _pageNotifier.value = pages.isEmpty
          ? 0
          : initialPage.clamp(0, pages.length - 1);
    });
    _autoElapsed = 0;
    _showChrome();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pages.isEmpty) return;
      _jumpToCurrentPage();
      _precacheAround(_page);
      _probeStripAspectsAround(_page);
      _warmStripDownloads(_page);
      // B351 (#9): the chapter auto-scroll rolled into —
      // pick the scroll back up where it left off.
      if (_resumeAutoScrollAfterLoad) {
        _resumeAutoScrollAfterLoad = false;
        if (_isContinuous) _startAutoScroll();
      }
    });
    _recordProgress();
  }

  /// Pre-downloads the pages around the current one so page turns
  /// in gallery modes don't wait on the network.
  void _precacheAround(int realPage) {
    if (_pages.isEmpty || !mounted) return;
    // Batch 88: one more page ahead — on slow sources the
    // third page was regularly still in flight when reached,
    // which showed up as a loading stall mid-chapter.
    // B402: prefetch window widens when flipping fast.
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final gapMs = _lastPrecacheMs == 0 ? 3000 : nowMs - _lastPrecacheMs;
    _lastPrecacheMs = nowMs;
    final window = mangaPrefetchWindow(
      velocityPxPerSec: gapMs <= 0 ? 3000 : 600 * 1000 / gapMs,
    );
    for (final offset in [for (var i = 1; i <= window; i++) i, -1]) {
      final index = realPage + offset;
      if (index < 0 || index >= _pages.length) continue;
      if (_pages[index].url.startsWith('file://') ||
          _pages[index].url.toLowerCase().startsWith('data:')) {
        continue;
      }
      // Batch 102/103: pages with a load spec (transform,
      // modifyImage, fallback) warm their cache through the
      // pipeline instead of the image provider.
      final aroundSpec = mangaPageLoadSpec(
        manga: _manga,
        chapter: _chapter,
        page: _pages[index],
      );
      if (aroundSpec != null) {
        prefetchProcessedImage(
          cacheManager: mangaPageCacheManager,
          spec: aroundSpec,
        );
        continue;
      }
      precacheImage(
        CachedNetworkImageProvider(
          _pages[index].url,
          headers: _pages[index].headers,
          // Batch 192: warm the decode size the current
          // mode will actually request (the image cache
          // keys on it), or the precache misses.
          maxWidth: _isContinuous ? _stripDecodeWidth : _decodeWidth,
          cacheManager: mangaPageCacheManager,
        ),
        context,
      ).ignore();
    }
  }

  void _jumpToCurrentPage() {
    if (_isContinuous) {
      if (_scrollController.hasClients && _pages.length > 1) {
        final max = _scrollController.position.maxScrollExtent;
        _scrollController.jumpTo(
          stripOffsetForPage(_page, _stripWidth(context)).clamp(0.0, max),
        );
      }
    } else if (_pageController.hasClients) {
      _pageController.jumpToPage(_displayIndexOf(_page));
    }
  }

  void _goToRealPage(int realPage) {
    if (_pages.isEmpty) return;
    _pokeChrome();
    final target = realPage.clamp(0, _pages.length - 1);
    _autoElapsed = 0;
    if (_isContinuous) {
      if (_scrollController.hasClients && _pages.length > 1) {
        final max = _scrollController.position.maxScrollExtent;
        final offset = stripOffsetForPage(
          target,
          _stripWidth(context),
        ).clamp(0.0, max);
        if (_pageAnimation) {
          _scrollController.animateTo(
            offset,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        } else {
          _scrollController.jumpTo(offset);
        }
      }
      _pageNotifier.value = target;
      _recordProgress();
      return;
    }
    if (_panelActive) {
      // No PageView is mounted in panel mode; the panel
      // view rebuilds on the new page directly.
      _pageNotifier.value = target;
      _recordProgress();
      _precacheAround(target);
      return;
    }
    final display = _displayIndexOf(target);
    if (_pageAnimation) {
      _pageController.animateToPage(
        display,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    } else {
      _pageController.jumpToPage(display);
    }
  }

  /// Batch 15 (M6/M7): page-turn bookkeeping — statistics
  /// accumulation, chapter-finished detection and the 70%
  /// next-chapter prefetch trigger.
  void _onPageTurned() {
    _pendingPages++;
    if (_pages.isNotEmpty && _page >= _pages.length - 1 && !_chapterCounted) {
      _chapterCounted = true;
      MangaStatsStore.recordChapterFinished();
    }
    _maybePrefetchNext();
    final now = DateTime.now();
    if (now.difference(_statsStamp).inSeconds >= 30) _flushStats();
  }

  void _flushStats() {
    final now = DateTime.now();
    final seconds = now.difference(_statsStamp).inSeconds;
    _statsStamp = now;
    if (_pendingPages > 0) {
      MangaStatsStore.recordPages(_pendingPages);
      _pendingPages = 0;
    }
    if (seconds > 0) MangaStatsStore.recordSeconds(seconds, now);
  }

  Future<void> _maybePrefetchNext() async {
    if (_pages.isEmpty) return;
    if (_page < (_pages.length * 0.7).floor()) return;
    final nextIndex = _chapterIndex + 1;
    if (nextIndex >= _chapters.length) return;
    final next = _chapters[nextIndex];
    // B414: smart pre-download schedule (wifi/metered
    // aware) warms the following chapters, replacing the
    // fixed deep-prefetch single chapter.
    for (final index in gapReaderPreDownload(
      currentChapter: _chapterIndex,
      totalChapters: _chapters.length,
      metered: MeteredNetworkService.isMetered,
    )) {
      if (index != nextIndex) unawaited(_prefetchChapterAt(index));
    }
    final key = ChapterPrefetchCache.keyOf(_manga.source, _manga.id, next.id);
    if (ChapterPrefetchCache.peek(key) != null) return;
    if (!_prefetching.add(key)) return;
    final downloaded = await MangaDownloadStore.localPages(
      _manga.source,
      _manga.id,
      next.id,
    );
    if (downloaded != null) return;
    final pages = await MangaApi.fetchChapterPages(_manga, next);
    if (pages.isEmpty) return;
    ChapterPrefetchCache.put(key, pages);
    if (!mounted) return;
    for (final page in pages.take(2)) {
      if (page.url.startsWith('file://')) continue;
      // Batch 102/103: same spec warm-up for the next
      // chapter's first pages.
      final nextSpec = mangaPageLoadSpec(
        manga: _manga,
        chapter: next,
        page: page,
      );
      if (nextSpec != null) {
        prefetchProcessedImage(
          cacheManager: mangaPageCacheManager,
          spec: nextSpec,
        );
        continue;
      }
      precacheImage(
        CachedNetworkImageProvider(
          page.url,
          headers: page.headers,
          maxWidth: _decodeWidth,
          cacheManager: mangaPageCacheManager,
        ),
        context,
      ).ignore();
    }
  }

  /// Batch 234 （深度预读 pack): the page-list + first-pages
  /// warm-up for an arbitrary chapter index (used for the
  /// chapter after next; the next chapter itself keeps
  /// the original path above).
  Future<void> _prefetchChapterAt(int index) async {
    final chapter = _chapters[index];
    final key = ChapterPrefetchCache.keyOf(
      _manga.source,
      _manga.id,
      chapter.id,
    );
    if (ChapterPrefetchCache.peek(key) != null) return;
    if (!_prefetching.add(key)) return;
    try {
      final downloaded = await MangaDownloadStore.localPages(
        _manga.source,
        _manga.id,
        chapter.id,
      );
      if (downloaded != null) return;
      final pages = await MangaApi.fetchChapterPages(_manga, chapter);
      if (pages.isEmpty) return;
      ChapterPrefetchCache.put(key, pages);
      if (!mounted) return;
      for (final page in pages.take(2)) {
        if (page.url.startsWith('file://')) continue;
        final spec = mangaPageLoadSpec(
          manga: _manga,
          chapter: chapter,
          page: page,
        );
        if (spec != null) {
          prefetchProcessedImage(
            cacheManager: mangaPageCacheManager,
            spec: spec,
          );
          continue;
        }
        precacheImage(
          CachedNetworkImageProvider(
            page.url,
            headers: page.headers,
            maxWidth: _decodeWidth,
            cacheManager: mangaPageCacheManager,
          ),
          context,
        ).ignore();
      }
    } catch (_) {
      // Prefetch is speculative; failures stay silent.
    } finally {
      _prefetching.remove(key);
    }
  }

  /// Batch 16: page images used to decode at full original
  /// resolution (multi-megapixel) — the reader's biggest memory
  /// and jank cost. Decode at display width instead (capped;
  /// tighter under SmoothMode).
  bool get _saverQuality =>
      GStorage.getSetting(SettingsKeys.mangaImageQuality) == 'saver';

  int get _decodeWidth {
    final mq = MediaQuery.of(context);
    // B402: B401 decode-width logic wired in; SmoothMode
    // counts as memory-pressure level 1.
    final plan = mangaMemoryDegradePlan(
      level: SmoothMode.notifier.value ? 1 : 0,
      baseDecodeCap: 1600,
    );
    var width = mangaDecodeWidth(
      displayWidth: mq.size.width,
      devicePixelRatio: mq.devicePixelRatio,
      cap: plan.decodeCap,
    );
    // B379 （高4): 省流 quality also caps decode width
    // (the fetch layer rewrites MangaDex pages to the
    // data-saver rendition; this is the generic half).
    if (SmoothMode.notifier.value || _saverQuality) {
      width = width.clamp(320, 900);
    }
    return width.clamp(320, 1600);
  }

  /// Batch 192: strip (continuous) mode never pinch-zooms
  /// a single page, so its pages decode tighter than the
  /// paged modes'. At the 1600px cap a tall page is a
  /// ~30MB bitmap and the cache extent holds several —
  /// on mid-range phones that memory churn is the scroll
  /// jank. Paged modes keep the sharper cap for zooming.
  int get _stripDecodeWidth {
    final mq = MediaQuery.of(context);
    var width = mangaDecodeWidth(
      displayWidth: mq.size.width,
      devicePixelRatio: mq.devicePixelRatio,
      cap: 1200,
    );
    if (SmoothMode.notifier.value || _saverQuality) {
      width = width.clamp(320, 900);
    }
    return width.clamp(320, 1200);
  }

  int _lastRecordedPage = -1;
  String _lastRecordedChapter = '';
  DateTime _lastRecordedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Progress writes re-encode the whole library JSON; during
  /// continuous scrolling this fired per estimated page change.
  /// Coalesce: persist on chapter change, every 3 pages, every
  /// 5 seconds, or when forced (dispose).
  void _recordProgress({bool force = false}) {
    if (_pages.isEmpty) return;
    final now = DateTime.now();
    final due =
        force ||
        _chapter.id != _lastRecordedChapter ||
        (_page - _lastRecordedPage).abs() >= 3 ||
        now.difference(_lastRecordedAt) >= const Duration(seconds: 5);
    if (!due) return;
    _lastRecordedPage = _page;
    _lastRecordedChapter = _chapter.id;
    _lastRecordedAt = now;
    MangaLibraryStore.recordProgress(
      MangaProgress(
        mangaId: _manga.id,
        mangaTitle: _manga.title,
        coverUrl: _manga.coverUrl,
        chapterId: _chapter.id,
        chapterLabel: _chapter.displayLabel,
        page: _page,
        totalPages: _pages.length,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        mangaSource: _manga.source,
      ),
    );
  }

  // Batch 251: the reader chrome used to stay on screen
  // until the next tap, so most reading happened with the
  // bars up. It now fades by itself: visible on entry and
  // whenever the user calls it up, hidden again after a
  // few idle seconds. Scrolling and page turns restart
  // the countdown while it is visible (auto-scroll's own
  // ticks do not — the reader is meant to disappear under
  // the reader's eye, not stay up for the whole chapter).
  // The system bars follow the chrome (immersive while
  // hidden), restored on exit.
  // Batch 252: the idle delay is the user's
  // readerChromeHideSeconds preference now (0.5–5 s,
  // default 1.5), read live in _armChromeTimer.

  void _armChromeTimer() {
    _chromeTimer?.cancel();
    if (!_overlayVisible) return;
    // B408: chrome must never auto-hide while there is
    // nothing readable on screen (loading / failed /
    // empty) — that read as a dead black page with no UI
    // and no way back.
    if (_loading || _failed || _pages.isEmpty) return;
    _chromeTimer = Timer(readerChromeHideDelay(), () {
      if (!mounted || !_overlayVisible) return;
      setState(() => _overlayVisible = false);
      _syncSystemUi();
    });
  }

  void _toggleOverlay() {
    setState(() => _overlayVisible = !_overlayVisible);
    _syncSystemUi();
    _armChromeTimer();
  }

  void _showChrome() {
    if (!_overlayVisible) {
      setState(() => _overlayVisible = true);
      _syncSystemUi();
    }
    _armChromeTimer();
  }

  void _pokeChrome() {
    if (!_overlayVisible) return;
    // B410: scroll events fire per frame; recreating the
    // hide timer each time is churn. 250 ms granularity
    // is invisible against a >=0.5 s hide delay.
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastPokeMs < 250) return;
    _lastPokeMs = now;
    _armChromeTimer();
  }

  void _syncSystemUi() {
    SystemChrome.setEnabledSystemUIMode(
      _overlayVisible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
    );
  }

  // Batch 251 (strip smoothness): remember every page's
  // measured aspect ratio. Placeholders for unmeasured
  // pages use the chapter's running median instead of a
  // flat 1.4 guess, and the scroll-position <-> page
  // mapping sums measured heights instead of assuming
  // all pages are equally tall — the old proportional
  // estimate drifted further with every page that
  // finished loading at a different height, which read
  // as worsening judder over a long reading session.
  void _notePageAspect(String url, double aspect) {
    if (aspect <= 0 || !aspect.isFinite) return;
    if (_pageAspects[url] == aspect) return;
    _pageAspects[url] = aspect;
    _stripIndex = null;
    if (_pageAspects.length > 800) {
      for (final key in _pageAspects.keys.take(200).toList()) {
        _pageAspects.remove(key);
      }
    }
    final known = [
      for (final page in _pages)
        if (_pageAspects[page.url] != null) _pageAspects[page.url]!,
    ]..sort();
    if (known.isNotEmpty) {
      _stripFallbackAspect = known[known.length ~/ 2];
    }
  }

  double _stripPageHeight(String url, double width) =>
      width * (_pageAspects[url] ?? _stripFallbackAspect);

  double _stripWidth(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return screenWidth > 640 ? 640.0 : screenWidth;
  }

  /// Scroll offset where [page] starts, from measured
  /// page heights (fallback aspect for unmeasured ones).
  MangaStripIndex get _stripIdx {
    if (_stripIndex == null || _stripIndexPages != _pages.length) {
      _stripIndexPages = _pages.length;
      _stripIndex = MangaStripIndex([
        for (final p in _pages) _pageAspects[p.url] ?? _stripFallbackAspect,
      ]);
    }
    return _stripIndex!;
  }

  double stripOffsetForPage(int page, double width) =>
      _stripIdx.offsetOfPage(page) * width;

  /// The page under the reading line (viewport middle)
  /// at [offset], from measured page heights.
  int stripPageAtOffset(double offset, double width, double viewportHeight) =>
      width <= 0
          ? 0
          : _stripIdx.pageAt(offset / width, viewportHeight / width);

  final Set<String> _aspectProbesInFlight = {};
  // B410: prefix-sum strip index, rebuilt only when the
  // page list or a measured aspect changes — scroll
  // events binary-search it instead of rescanning every
  // page (and reallocating the URL list) per event.
  MangaStripIndex? _stripIndex;
  int _stripIndexPages = -1;
  int _lastPokeMs = 0;

  /// Batch 252: URLs whose bytes this session already
  /// warmed (or is warming) for the strip download-ahead.
  final Set<String> _warmedStripUrls = {};

  /// Batch 252: pull the BYTES of the pages beyond the
  /// aspect probe's decode window (probe covers +6)
  /// into the page cache, so a steady scroll on a slow
  /// source stops outrunning the network — the widget
  /// then reads from disk instead of waiting on a
  /// download that only started when it scrolled in.
  /// Bytes only, no decode; failures are silent (the
  /// widget retries on its own when it gets there).
  void _warmStripDownloads(int fromPage) {
    if (!_isContinuous || !mounted || _pages.isEmpty) return;
    for (var i = fromPage + 6; i < _pages.length && i < fromPage + 14; i++) {
      final page = _pages[i];
      final url = page.url;
      if (url.startsWith('file://')) continue;
      if (!_warmedStripUrls.add(url)) continue;
      if (_warmedStripUrls.length > 800) {
        _warmedStripUrls.removeAll(_warmedStripUrls.take(200).toList());
      }
      final spec = mangaPageLoadSpec(
        manga: _manga,
        chapter: _chapter,
        page: page,
      );
      unawaited(() async {
        try {
          if (spec != null) {
            await loadProcessedImageBytes(
              cacheManager: mangaPageCacheManager,
              spec: spec,
              priority: MangaImagePriority.prefetch,
            );
          } else {
            // B404: strip warm-up is prefetch, not visible.
            await warmMangaPageFile(
              cacheManager: mangaPageCacheManager,
              url: url,
              headers: page.headers,
            );
          }
        } catch (_) {
          // Silent: the page widget loads it for real
          // when it scrolls into view.
        }
      }());
    }
  }

  /// Measure the pages just ahead of the reading position
  /// (decode only — the bytes land in the same caches the
  /// widgets read from), so their placeholders are sized
  /// correctly before they scroll into view.
  void _probeStripAspectsAround(int fromPage) {
    if (!_isContinuous || !mounted || _pages.isEmpty) return;
    for (var i = fromPage; i < _pages.length && i < fromPage + 6; i++) {
      final page = _pages[i];
      final url = page.url;
      if (_pageAspects.containsKey(url) || url.startsWith('file://')) {
        continue;
      }
      if (!_aspectProbesInFlight.add(url)) continue;
      final spec = mangaPageLoadSpec(
        manga: _manga,
        chapter: _chapter,
        page: page,
      );
      unawaited(() async {
        try {
          double aspect;
          if (spec != null) {
            final bytes = await loadProcessedImageBytes(
              cacheManager: mangaPageCacheManager,
              spec: spec,
              priority: MangaImagePriority.prefetch,
            );
            final codec = await ui.instantiateImageCodec(bytes);
            final frame = await codec.getNextFrame();
            aspect = frame.image.height / frame.image.width;
            frame.image.dispose();
            codec.dispose();
          } else {
            final provider = ResizeImage(
              CachedNetworkImageProvider(
                url,
                headers: page.headers,
                cacheManager: mangaPageCacheManager,
              ),
              width: _stripDecodeWidth,
            );
            final completer = Completer<ImageInfo>();
            final stream = provider.resolve(ImageConfiguration.empty);
            late final ImageStreamListener listener;
            listener = ImageStreamListener(
              (info, _) {
                stream.removeListener(listener);
                if (!completer.isCompleted) completer.complete(info);
              },
              onError: (error, _) {
                stream.removeListener(listener);
                if (!completer.isCompleted) {
                  completer.completeError(error);
                }
              },
            );
            stream.addListener(listener);
            final info = await completer.future;
            aspect = info.image.height / info.image.width;
            info.image.dispose();
          }
          if (mounted) _notePageAspect(url, aspect);
        } catch (_) {
          // A failed probe just leaves the fallback aspect.
        } finally {
          _aspectProbesInFlight.remove(url);
        }
      }());
    }
  }

  void _onScroll() {
    if (!_isContinuous || _pages.isEmpty || !_scrollController.hasClients) {
      return;
    }
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) return;
    // Batch 186: resting at the very bottom of a chapter
    // loads the next one (the pull-past-the-end gesture
    // fires it immediately via the overscroll handler).
    // The dwell keeps a fast flick that merely passes the
    // end from triggering it.
    final nearBottom = _scrollController.position.pixels >= max - 240;
    if (nearBottom && _autoNextArmed && !_loading) {
      _bottomDwell ??= Timer(const Duration(milliseconds: 600), () {
        _bottomDwell = null;
        if (!mounted || !_scrollController.hasClients) return;
        final m = _scrollController.position.maxScrollExtent;
        if (_scrollController.position.pixels >= m - 240) {
          _maybeAutoNextChapter();
        }
      });
    } else if (!nearBottom) {
      _bottomDwell?.cancel();
      _bottomDwell = null;
    }
    if (!_autoScrolling) _pokeChrome();
    final clamped = stripPageAtOffset(
      _scrollController.offset,
      _stripWidth(context),
      _scrollController.position.viewportDimension,
    );
    if (clamped != _page) {
      _pageNotifier.value = clamped;
      _recordProgress();
      _onPageTurned();
      _probeStripAspectsAround(clamped);
      _warmStripDownloads(clamped);
    }
  }

  /// Batch 186: fires the next-chapter load at most once
  /// per chapter, only when a next chapter exists.
  void _maybeAutoNextChapter() {
    if (!_autoNextArmed || _loading || _pages.isEmpty) return;
    if (_chapterIndex >= _chapters.length - 1) return;
    _autoNextArmed = false;
    _bottomDwell?.cancel();
    _nextChapter();
  }

  /// Whether the paged view sits on its last display unit
  /// (in RTL the reading end is display index 0).
  bool get _atReadingEnd {
    if (_pages.isEmpty) return false;
    final count = _spreadActive ? spreadCount(_pages.length) : _pages.length;
    final display = _displayIndexOf(_page);
    return _isRtl ? display <= 0 : display >= count - 1;
  }

  void _nextChapter() {
    if (_chapterIndex >= _chapters.length - 1) {
      AnikumoDialog.showToast(message: S.t('已经是最后一话了'));
      return;
    }
    _loadChapter(_chapterIndex + 1);
  }

  void _prevChapter() {
    if (_chapterIndex <= 0) {
      AnikumoDialog.showToast(message: S.t('已经是第一话了'));
      return;
    }
    _loadChapter(_chapterIndex - 1);
  }

  void _forward() {
    final target = mangaTurnTarget(
      _page,
      _pages.length,
      spread: _spreadActive,
      forward: true,
    );
    if (target != null) {
      _goToRealPage(target);
    } else {
      _nextChapter();
    }
  }

  void _backward() {
    final target = mangaTurnTarget(
      _page,
      _pages.length,
      spread: _spreadActive,
      forward: false,
    );
    if (target != null) {
      _goToRealPage(target);
    } else {
      _prevChapter();
    }
  }

  void _handlePagedTap(TapUpDetails details) {
    // B408: hidden chrome + any tap = show chrome first;
    // page turns only happen with chrome already visible
    // or via the middle-third toggle below.
    if (!_overlayVisible) {
      _toggleOverlay();
      return;
    }
    if (!_tapToTurn) {
      _toggleOverlay();
      return;
    }
    final width = MediaQuery.sizeOf(context).width;
    final dx = details.localPosition.dx;
    if (dx > width / 3 && dx < width * 2 / 3) {
      _toggleOverlay();
      return;
    }
    // Forward sits on the right for LTR, on the left for RTL;
    // the reverse-tap setting flips it again.
    final forwardOnRight = (!_isRtl) ^ _reverseTap;
    final tappedRight = dx >= width * 2 / 3;
    if (tappedRight == forwardOnRight) {
      _forward();
    } else {
      _backward();
    }
  }

  /// Batch 279 (#8): the raw bytes behind one page, from
  /// the same source its untrimmed widget would use —
  /// the local file for downloads, the processing
  /// pipeline for spec pages, the page cache otherwise.
  Future<Uint8List> _loadPageBytes(
    MangaPage page,
    MangaImageLoadSpec? spec,
  ) async {
    if (page.url.startsWith('file://')) {
      return File(Uri.parse(page.url).toFilePath()).readAsBytes();
    }
    if (page.url.toLowerCase().startsWith('data:')) {
      final bytes = decodeMangaDataUri(page.url);
      if (bytes == null) {
        throw const FormatException('data page uri undecodable');
      }
      return bytes;
    }
    if (spec != null) {
      return loadProcessedImageBytes(
        cacheManager: mangaPageCacheManager,
        spec: spec,
      );
    }
    final file = await mangaPageCacheManager.getSingleFile(
      page.url,
      headers: page.headers,
    );
    return file.readAsBytes();
  }

  Widget _pageImage(int realIndex) {
    final page = _pages[realIndex];
    // B398-C: an empty/unresolvable page URL used to go
    // into CachedNetworkImage and sit on a black page;
    // show the reason + retry/换头 instead.
    if (!page.url.startsWith('http') &&
        !page.url.startsWith('file://') &&
        !page.url.startsWith('data:')) {
      return _pageErrorWidget(page.url, null);
    }
    // Batch 103: the page's load spec (transform / modify /
    // fallback), or null for the ordinary provider path.
    final spec = mangaPageLoadSpec(
      manga: _manga,
      chapter: _chapter,
      page: page,
    );
    Widget image;
    if (_autoTrim) {
      // Batch 279 (#8): every page kind funnels through
      // the byte-level trim; the loader below is exactly
      // the source the untrimmed branch would have used.
      image = MangaTrimmedPageImage(
        key: ValueKey('${page.url}#${_nonceFor(page.url)}#trim'),
        loadBytes: () => _loadPageBytes(page, spec),
        memCacheWidth: _decodeWidth,
        fit: BoxFit.contain,
        placeholder: _pageLoadingWidget(page.url),
        errorWidget: _pageErrorWidget(page.url, null),
        errorBuilder: (error) => _pageErrorWidget(page.url, null, error: error),
      );
    } else if (page.url.toLowerCase().startsWith('data:')) {
      // B407: inline base64 page — CachedNetworkImage
      // cannot load data: URIs and sat black.
      final bytes = decodeMangaDataUri(page.url);
      image = bytes == null
          ? _pageErrorWidget(page.url, null)
          : Image.memory(
              bytes,
              fit: BoxFit.contain,
              cacheWidth: _decodeWidth,
              gaplessPlayback: true,
              errorBuilder: (context, error, _) =>
                  _pageErrorWidget(page.url, null, error: error),
            );
    } else if (page.url.startsWith('file://')) {
      // Downloaded chapter (M1): render from disk.
      image = Image.file(
        File(Uri.parse(page.url).toFilePath()),
        fit: BoxFit.contain,
        cacheWidth: _decodeWidth,
        gaplessPlayback: true,
        errorBuilder: (context, error, _) =>
            _pageErrorWidget(page.url, null, error: error),
      );
    } else if (spec != null) {
      // Batch 102/103: pages the pipeline must process
      // (onResponse transform, modifyImage edit) or rescue
      // (onLoadFailed fallback) before they can display.
      image = MangaTransformedImage(
        key: ValueKey('${page.url}#${_nonceFor(page.url)}'),
        url: page.url,
        headers: page.headers,
        cacheManager: mangaPageCacheManager,
        spec: spec,
        priority: MangaImagePriority.visible,
        memCacheWidth: mangaDecodeWidthForAspect(
          decodeWidth: _decodeWidth,
          aspect: _pageAspects[page.url],
        ),
        fit: BoxFit.contain,
        placeholder: _pageLoadingWidget(page.url),
        errorWidget: _pageErrorWidget(page.url, null),
        errorBuilder: (error) => _pageErrorWidget(page.url, null, error: error),
      );
    } else {
      image = CachedNetworkImage(
        key: ValueKey('${page.url}#${_nonceFor(page.url)}'),
        imageUrl: page.url,
        httpHeaders: page.headers,
        cacheManager: mangaPageCacheManager,
        memCacheWidth: mangaDecodeWidthForAspect(
          decodeWidth: _decodeWidth,
          aspect: _pageAspects[page.url],
        ),
        fit: BoxFit.contain,
        // Batch 88: same anti-flash settings as the
        // continuous strip (no fade from black, keep the
        // old frame while a re-resolution is in flight).
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        useOldImageOnUrlChange: true,
        placeholder: (context, _) => _pageLoadingWidget(page.url),
        errorWidget: (context, _, error) =>
            _pageErrorWidget(page.url, null, error: error),
      );
    }
    if (_isContinuous) return _filtered(image);
    // Pinch zoom (M3): pan/pinch on the page; while zoomed the
    // PageView stops swiping so panning the page wins.
    return _ZoomablePage(
      onZoomLockChanged: (locked) {
        if (locked != _zoomLocked && mounted) {
          setState(() => _zoomLocked = locked);
        }
      },
      child: _filtered(image),
    );
  }

  /// Batch 234 （阅读滤镜 pack): wraps a page image in
  /// the active filter, or returns it untouched.
  Widget _filtered(Widget child) {
    var result = _readerFilter == null
        ? child
        : ColorFiltered(colorFilter: _readerFilter!, child: child);
    if (_enhanceFilter != null) {
      result = ColorFiltered(colorFilter: _enhanceFilter!, child: result);
    }
    return result;
  }

  /// Batch 234 （自动滚动 pack): start/stop the continuous
  /// mode auto-scroll. The timer nudges the strip's scroll
  /// position at the configured speed and stops at the
  /// end of the chapter.
  void _toggleAutoScroll() {
    _resumeAutoScrollAfterLoad = false;
    if (_autoScrolling || _autoScrollPaused) {
      _stopAutoScroll();
      return;
    }
    _startAutoScroll();
  }

  void _startAutoScroll() {
    if (!_scrollController.hasClients) return;
    _autoScrollTimer?.cancel();
    _autoScrollResidual = 0;
    // B323 (#8): 16 ms ticks with fractional-pixel carry read as
    // continuous motion; speed is still read per tick (Batch 251)
    // so the sheet/settings retune a running scroll live.
    _autoScrollTimer = Timer.periodic(MangaAutoScroll.tickInterval, (_) {
      if (!mounted || !_scrollController.hasClients) {
        _stopAutoScroll();
        return;
      }
      final position = _scrollController.position;
      if (position.pixels >= position.maxScrollExtent - 1) {
        // B351 (#9): with continue-next-chapter on, reaching
        // the end loads the next chapter and scrolling
        // resumes after it lands; off keeps the old stop.
        _resumeAutoScrollAfterLoad = MangaAutoScroll.shouldContinueNextChapter(
          enabled: GStorage.getSetting(
            SettingsKeys.mangaAutoScrollContinueNextChapter,
          ),
          wasAutoScrolling: _autoScrolling,
          hasNextChapter: _chapterIndex < _chapters.length - 1,
        );
        _stopAutoScroll();
        // B323 (#8): reaching the chapter end by auto-scroll
        // loads the next chapter (armed once, Batch 186 guard).
        _maybeAutoNextChapter();
        return;
      }
      final speed = MangaAutoScroll.clampSpeed(
        GStorage.getSetting(SettingsKeys.mangaAutoScrollSpeed),
      );
      final (pixels, residual) = MangaAutoScroll.step(
        speed,
        MangaAutoScroll.tickInterval.inMilliseconds.toDouble(),
        _autoScrollResidual,
      );
      _autoScrollResidual = residual;
      if (pixels > 0) {
        _scrollController.jumpTo(
          (position.pixels + pixels).clamp(0.0, position.maxScrollExtent),
        );
      }
    });
    setState(() {
      _autoScrolling = true;
      _autoScrollPaused = false;
    });
  }

  void _pauseAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    if (mounted) {
      setState(() {
        _autoScrolling = false;
        _autoScrollPaused = true;
      });
    }
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollPaused = false;
    if (_autoScrolling && mounted) {
      setState(() => _autoScrolling = false);
    } else {
      _autoScrolling = false;
    }
  }

  /// Batch 251: feature settings live next to the
  /// feature's own control. The auto-scroll speed used to
  /// exist only on the settings page — using the feature
  /// meant leaving the reader to tune it. This sheet is
  /// the feature's own settings button: same key, same
  /// range as the settings page, applied live.
  Future<void> _showAutoScrollSpeedSheet() async {
    await showModalBottomSheet<void>(
      backgroundColor: ImmersivePalette.soft,
      context: context,
      // B346: black reader — sheet must not inherit a light app theme.
      builder: (sheetContext) => Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: StatefulBuilder(
          builder: (context, setSheetState) {
            final speed = GStorage.getSetting(
              SettingsKeys.mangaAutoScrollSpeed,
            );
            final theme = Theme.of(context);
            return SafeArea(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(S.t('自动滚动速度'), style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        S.f('{} 像素/秒 · 调整立即生效', [speed]),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.outline,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final (tier, label) in MangaAutoScroll.tiers)
                            ChoiceChip(
                              label: Text(S.t(label)),
                              selected:
                                  MangaAutoScroll.tierForSpeed(speed) == tier,
                              onSelected: (_) {
                                GStorage.putSetting(
                                  SettingsKeys.mangaAutoScrollSpeed,
                                  MangaAutoScroll.speedForTier(tier),
                                );
                                setSheetState(() {});
                              },
                            ),
                        ],
                      ),
                      Slider(
                        value: speed.toDouble(),
                        min: 20,
                        // Batch 252: same 1500 px/s top as
                        // the settings page.
                        max: 1500,
                        divisions: 148,
                        label: '$speed',
                        onChanged: (value) {
                          GStorage.putSetting(
                            SettingsKeys.mangaAutoScrollSpeed,
                            value.round(),
                          );
                          setSheetState(() {});
                        },
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(S.t('慢'), style: theme.textTheme.bodySmall),
                          Text(S.t('快'), style: theme.textTheme.bodySmall),
                        ],
                      ),
                      // B351 (#9): roll into the next chapter
                      // instead of stopping at the chapter end.
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(S.t('章末自动续滚下一章')),
                        subtitle: Text(S.t('滚到本章末尾时自动进入下一章并继续滚动')),
                        value: GStorage.getSetting(
                          SettingsKeys.mangaAutoScrollContinueNextChapter,
                        ),
                        onChanged: (value) {
                          GStorage.putSetting(
                            SettingsKeys.mangaAutoScrollContinueNextChapter,
                            value,
                          );
                          setSheetState(() {});
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    _pokeChrome();
  }

  /// Batch 271: per-work reading mode. Picking a mode
  /// here stores it against this work only (the global
  /// mode in settings stays the default for everything
  /// else); 「跟随全局」 clears the override.
  Future<void> _showModeSheet() async {
    final workKey = _manga.storageKey;
    final remembered = MangaReaderModeMemory.modeForWork(workKey);
    final picked = await showModalBottomSheet<String>(
      backgroundColor: ImmersivePalette.soft,
      context: context,
      isScrollControlled: true,
      // B346: black reader — sheet must not inherit a light app theme;
      // scrollable so 5 radio rows fit landscape / 1.3x font.
      builder: (sheetContext) => Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    S.t('阅读模式（本作）'),
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    S.t('只影响这部作品，其它作品仍用全局阅读模式'),
                    style: Theme.of(sheetContext).textTheme.bodySmall,
                  ),
                ),
                for (final entry in MangaReaderModes.labels.entries)
                  RadioListTile<String>(
                    title: Text(S.t(entry.value)),
                    value: entry.key,
                    groupValue: remembered ?? '',
                    onChanged: (value) => Navigator.pop(sheetContext, value),
                  ),
                RadioListTile<String>(
                  title: Text(S.t('跟随全局')),
                  value: '',
                  groupValue: remembered ?? '',
                  onChanged: (value) => Navigator.pop(sheetContext, value),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await MangaReaderModeMemory.setModeForWork(
      workKey,
      picked.isEmpty ? null : picked,
    );
    if (!mounted) return;
    setState(_applySettings);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pages.isNotEmpty) _jumpToCurrentPage();
    });
    _pokeChrome();
  }

  /// Batch 299 (#16): translate the current page —
  /// OCR + on-device translation, cached by the
  /// service. Paged modes paint the overlay in place;
  /// continuous mode opens the page in a dialog with
  /// the same overlay (the strip's scroll position
  /// makes in-place alignment unreliable).
  Future<void> _translateCurrentPage() async {
    if (_translatingPage || _pages.isEmpty) return;
    final pageIndex = _page;
    final existing = _pageTranslations[pageIndex];
    if (existing != null && !_isContinuous) {
      setState(() => _showOriginalText = !_showOriginalText);
      _pokeChrome();
      return;
    }
    setState(() => _translatingPage = true);
    try {
      final page = _pages[pageIndex];
      final spec = mangaPageLoadSpec(
        manga: _manga,
        chapter: _chapter,
        page: page,
      );
      final bytes = await _loadPageBytes(page, spec);
      // B384 (#26): a configured user OCR endpoint
      // replaces on-device OCR; failure surfaces as
      // the existing ocrFailed toast, never silent.
      final remoteOcr = RemoteOcrConfig.load();
      final service = MangaPageTranslationService(
        ocr: remoteOcr.configured
            ? RemoteMangaPageOcr(remoteOcr)
            : (_ownedOcr ??= MlKitMangaPageOcr()),
        translator: _ownedTranslator ??= MlKitSubtitleTranslator(),
      );
      final result = await service.translatePage(bytes);
      if (!mounted) return;
      setState(() {
        _pageTranslations[pageIndex] = result;
        _showOriginalText = false;
      });
      if (_isContinuous) {
        await _showTranslationDialog(bytes, result);
      }
    } on MangaTranslationException catch (e) {
      if (!mounted) return;
      AnikumoDialog.showToast(
        message: switch (e.failure) {
          MangaTranslationFailure.noText => S.t('本页没有识别到文字'),
          MangaTranslationFailure.alreadyChinese => S.t('本页已经是中文，无需翻译'),
          MangaTranslationFailure.ocrFailed => S.t('文字识别失败，请重试'),
          MangaTranslationFailure.translatorFailed => S.t('翻译失败，请检查网络后重试'),
        },
      );
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('翻译失败，请检查网络后重试'));
      }
    } finally {
      if (mounted) setState(() => _translatingPage = false);
      _pokeChrome();
    }
  }

  Future<void> _showTranslationDialog(
    Uint8List bytes,
    MangaPageTranslation translation,
  ) async {
    var showOriginal = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Theme(
        // B346: black dialog — buttons must not use light-theme colors.
        data: immersiveHomeTheme(Theme.of(context)),
        child: StatefulBuilder(
          builder: (context, setDialogState) => Dialog(
            backgroundColor: Colors.black,
            insetPadding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: translation.aspect,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.memory(bytes, fit: BoxFit.contain),
                        MangaTranslationOverlay(
                          translation: translation,
                          showOriginal: showOriginal,
                        ),
                      ],
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: () =>
                          setDialogState(() => showOriginal = !showOriginal),
                      child: Text(showOriginal ? S.t('看译文') : S.t('对照原文')),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: Text(S.t('关闭')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Batch 311 (#13): colorize the current page through
  /// the user's AI endpoint (cached per page); without a
  /// working channel the compare dialog shows a clearly
  /// labelled colour filter, never fake AI.
  Future<void> _colorizeCurrentPage() async {
    if (_colorizingPage || _pages.isEmpty) return;
    setState(() => _colorizingPage = true);
    try {
      final pageIndex = _page;
      final page = _pages[pageIndex];
      final spec = mangaPageLoadSpec(
        manga: _manga,
        chapter: _chapter,
        page: page,
      );
      final bytes = await _loadPageBytes(page, spec);
      final result = await MangaColorizeService.colorize(
        cacheKey: colorizeCacheKey(
          workKey: _manga.storageKey,
          chapterKey: _chapter.id,
          pageIndex: pageIndex,
          pageUrl: page.url,
        ),
        pageBytes: bytes,
      );
      if (!mounted) return;
      await _showColorizeDialog(bytes, result);
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('上色失败，请重试'));
      }
    } finally {
      if (mounted) setState(() => _colorizingPage = false);
      _pokeChrome();
    }
  }

  Future<void> _showColorizeDialog(
    Uint8List original,
    ColorizeResult result,
  ) async {
    var split = 0.5;
    final aiBytes = result.hasImage ? result.bytes : null;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Theme(
        // B346: black dialog — buttons must not use light-theme colors.
        data: immersiveHomeTheme(Theme.of(context)),
        child: StatefulBuilder(
          builder: (context, setDialogState) => Dialog(
            backgroundColor: Colors.black,
            insetPadding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    aiBytes != null
                        ? S.t('AI 上色（拖动对比原图）')
                        : S.t('未配置可用的 AI 接口，下面是滤镜效果，不是 AI 上色'),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                Flexible(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      return Stack(
                        children: [
                          Image.memory(original, fit: BoxFit.contain),
                          Positioned.fill(
                            child: ClipRect(
                              clipper: _SplitClipper(split),
                              child: aiBytes != null
                                  ? Image.memory(aiBytes, fit: BoxFit.contain)
                                  : ColorFiltered(
                                      // Warm duotone-ish filter lane,
                                      // labelled as a filter above.
                                      colorFilter: const ColorFilter.matrix([
                                        1.1,
                                        0.2,
                                        0,
                                        0,
                                        18,
                                        0.1,
                                        0.95,
                                        0.1,
                                        0,
                                        8,
                                        0,
                                        0.15,
                                        0.85,
                                        0,
                                        -6,
                                        0,
                                        0,
                                        0,
                                        1,
                                        0,
                                      ]),
                                      child: Image.memory(
                                        original,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                            ),
                          ),
                          Positioned(
                            left: width * split - 1,
                            top: 0,
                            bottom: 0,
                            child: Container(width: 2, color: Colors.white70),
                          ),
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onHorizontalDragUpdate: (details) {
                                setDialogState(() {
                                  split = (details.localPosition.dx / width)
                                      .clamp(0.0, 1.0);
                                });
                              },
                              onTapDown: (details) {
                                setDialogState(() {
                                  split = (details.localPosition.dx / width)
                                      .clamp(0.0, 1.0);
                                });
                              },
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: Text(S.t('关闭')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openSettings() {
    context.pushNamed('/manga/settings').then((_) {
      if (!mounted) return;
      setState(_applySettings);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.isNotEmpty) _jumpToCurrentPage();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final landscape = mangaSpreadEnabled(
      enabled: true,
      continuous: false,
      width: size.width,
      height: size.height,
    );
    if (landscape != _landscape) {
      _landscape = landscape;
      // The display-index math changes with orientation (spread
      // on/off); re-anchor on the current page next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToCurrentPage();
      });
    }
    // B346: whole reader is black; chrome widgets (slider, retry
    // button, chips) must use dark-theme colors even in light mode.
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: Colors.black,
        // B408: fit expand — a non-positioned shrink
        // child (EyeCareOverlay inactive) collapsed this
        // Stack to 0x0, zero-sizing the whole reader
        // content (black page, chrome auto-hid).
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: _buildContent()),
            if (_dim > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: _dim),
                  ),
                ),
              ),
            // B359 (#41): eye-care warm/dim overlay.
            const EyeCareOverlay(),
            // Batch 299 (#16): translation overlay for the
            // current page (paged modes; continuous mode
            // uses the dialog instead). In spread mode it
            // aligns to the half holding the current page.
            if (!_isContinuous && _pageTranslations.isNotEmpty)
              ValueListenableBuilder<int>(
                valueListenable: _pageNotifier,
                builder: (context, page, _) {
                  final translation = _pageTranslations[page];
                  if (translation == null) return const SizedBox.shrink();
                  var left = 0.0;
                  var width = size.width;
                  if (_spreadActive) {
                    final spread = spreadIndexOfPage(page);
                    final visual = spreadVisualPages(
                      spread,
                      _pages.length,
                      rtl: _isRtl,
                    );
                    final slot = visual.indexOf(page);
                    width = size.width / visual.length;
                    left = width * (slot < 0 ? 0 : slot);
                  }
                  return Positioned(
                    left: left,
                    top: 0,
                    width: width,
                    height: size.height,
                    child: IgnorePointer(
                      child: MangaTranslationOverlay(
                        translation: translation,
                        showOriginal: _showOriginalText,
                      ),
                    ),
                  );
                },
              ),
            if (_showPageNumber && !_loading && _pages.isNotEmpty)
              ValueListenableBuilder<int>(
                valueListenable: _pageNotifier,
                builder: (context, page, _) {
                  // B346: was fixed bottom:12 — sat on top of the bottom
                  // toolbar (and its next-chapter button) whenever the
                  // chrome was visible, and under the gesture bar inset.
                  final chipVisible =
                      !_isContinuous && _pageTranslations.containsKey(page);
                  final bottom =
                      MediaQuery.paddingOf(context).bottom +
                      (_overlayVisible ? 68 : 12) +
                      (chipVisible ? 56 : 0);
                  return Positioned(
                    right: 12,
                    bottom: bottom,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 120),
                        child: Text(
                          '${page + 1} / ${_pages.length}',
                          key: ValueKey(page),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            if (_showDiag)
              Positioned(
                left: 12,
                top: MediaQuery.paddingOf(context).top + 76,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(
                      _diagText(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        height: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
            // Batch 299 (#16): compare/close chip while a
            // translation overlay is on screen.
            if (!_isContinuous && _pageTranslations.isNotEmpty)
              ValueListenableBuilder<int>(
                valueListenable: _pageNotifier,
                builder: (context, page, _) {
                  if (!_pageTranslations.containsKey(page)) {
                    return const SizedBox.shrink();
                  }
                  return Positioned(
                    // B346: clear toolbar + gesture-bar inset.
                    bottom:
                        MediaQuery.paddingOf(context).bottom +
                        (_overlayVisible ? 68 : 16),
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(20),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: () => setState(
                                () => _showOriginalText = !_showOriginalText,
                              ),
                              child: Text(
                                _showOriginalText ? S.t('看译文') : S.t('对照原文'),
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                            IconButton(
                              onPressed: () => setState(
                                () => _pageTranslations.remove(page),
                              ),
                              icon: const Icon(
                                AnikumoIcons.close_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                              tooltip: S.t('关闭译文'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            if (_overlayVisible) ...[
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: const Color(0xFFB7A6FF).withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: S.t('返回'),
                          // B346: 7 default 48dp buttons left ~0dp for the title at 360dp.
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(
                            AnikumoIcons.arrow_back,
                            color: Colors.white,
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _manga.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                _chapter.displayLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          // B346: 7 default 48dp buttons left ~0dp for the title at 360dp.
                          visualDensity: VisualDensity.compact,
                          onPressed: _showModeSheet,
                          icon: const Icon(
                            AnikumoIcons.auto_stories_rounded,
                            color: Colors.white,
                          ),
                          tooltip: S.t('阅读模式（本作）'),
                        ),
                        // Batch 299 (#16): page translation
                        // (Android/iOS only — ML Kit).
                        if (mangaPageTranslationSupported)
                          IconButton(
                            // B346: 7 default 48dp buttons left ~0dp for the title at 360dp.
                            visualDensity: VisualDensity.compact,
                            onPressed: _translatingPage
                                ? null
                                : _translateCurrentPage,
                            icon: _translatingPage
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    AnikumoIcons.translate_rounded,
                                    color: Colors.white,
                                  ),
                            tooltip: S.t('翻译本页'),
                          ),
                        // Batch 311 (#13): AI colorize compare.
                        IconButton(
                          // B346: 7 default 48dp buttons left ~0dp for the title at 360dp.
                          visualDensity: VisualDensity.compact,
                          onPressed: _colorizingPage
                              ? null
                              : _colorizeCurrentPage,
                          icon: _colorizingPage
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  AnikumoIcons.palette_rounded,
                                  color: Colors.white,
                                ),
                          tooltip: S.t('AI 上色'),
                        ),
                        // Batch 315 (#34): panel-by-panel mode.
                        IconButton(
                          // B346: 7 default 48dp buttons left ~0dp for the title at 360dp.
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            setState(() => _panelMode = !_panelMode);
                            GStorage.putSetting(
                              SettingsKeys.mangaPanelMode,
                              _panelMode,
                            );
                            if (!_panelMode && _pageController.hasClients) {
                              _pageController.jumpToPage(
                                _displayIndexOf(_page),
                              );
                            }
                          },
                          icon: Icon(
                            AnikumoIcons.grid_view_rounded,
                            color: _panelMode
                                ? const Color(0xFFDCBFA0)
                                : Colors.white,
                          ),
                          tooltip: S.t('分镜模式'),
                        ),
                        IconButton(
                          // B346: 7 default 48dp buttons left ~0dp for the title at 360dp.
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              setState(() => _showDimPanel = !_showDimPanel),
                          icon: const Icon(
                            AnikumoIcons.brightness_6_rounded,
                            color: Colors.white,
                          ),
                          tooltip: S.t('亮度遮罩'),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              setState(() => _showDiag = !_showDiag),
                          icon: Icon(
                            AnikumoIcons.bug_report_outlined,
                            color: _showDiag
                                ? const Color(0xFFDCBFA0)
                                : Colors.white,
                          ),
                          tooltip: S.t('阅读诊断'),
                        ),
                        IconButton(
                          // B346: 7 default 48dp buttons left ~0dp for the title at 360dp.
                          visualDensity: VisualDensity.compact,
                          onPressed: _openSettings,
                          icon: const Icon(
                            AnikumoIcons.tune_rounded,
                            color: Colors.white,
                          ),
                          tooltip: S.t('阅读设置'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_showDimPanel)
                Positioned(
                  // B346: clear toolbar + gesture-bar inset.
                  bottom: MediaQuery.paddingOf(context).bottom + 68,
                  left: 16,
                  right: 16,
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Row(
                        children: [
                          const Icon(
                            AnikumoIcons.brightness_low_rounded,
                            color: Colors.white70,
                            size: 20,
                          ),
                          Expanded(
                            child: Slider(
                              value: _dim,
                              min: 0,
                              max: 0.5,
                              onChanged: (value) =>
                                  setState(() => _dim = value),
                              onChangeEnd: (value) => GStorage.putSetting(
                                SettingsKeys.mangaReaderDim,
                                value,
                              ),
                            ),
                          ),
                          const Icon(
                            AnikumoIcons.brightness_high_rounded,
                            color: Colors.white70,
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  top: false,
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: const Color(0xFFB7A6FF).withValues(alpha: 0.25),
                      ),
                    ),
                    child: ValueListenableBuilder<int>(
                      valueListenable: _pageNotifier,
                      builder: (context, page, _) {
                        return Row(
                          children: [
                            IconButton(
                              onPressed: _prevChapter,
                              icon: const Icon(
                                AnikumoIcons.skip_previous,
                                color: Colors.white,
                              ),
                              tooltip: S.t('上一话'),
                            ),
                            Expanded(
                              child: _isContinuous
                                  ? Text(
                                      S.f('第 {} / {} 页（滚动）', [
                                        page + 1,
                                        _pages.length,
                                      ]),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                      ),
                                    )
                                  : Slider(
                                      value: _pages.isEmpty
                                          ? 0
                                          : page.toDouble(),
                                      min: 0,
                                      max: _pages.isEmpty
                                          ? 0
                                          : (_pages.length - 1).toDouble(),
                                      onChanged: _pages.isEmpty
                                          ? null
                                          : (value) =>
                                                _goToRealPage(value.round()),
                                    ),
                            ),
                            if (!_isContinuous)
                              Text(
                                '${page + 1} / ${_pages.length}',
                                style: const TextStyle(color: Colors.white),
                              ),
                            IconButton(
                              onPressed: _nextChapter,
                              icon: const Icon(
                                AnikumoIcons.skip_next,
                                color: Colors.white,
                              ),
                              tooltip: S.t('下一话'),
                            ),
                            if (_isContinuous &&
                                MangaFeatures.isInstalled(
                                  MangaFeatures.autoScrollId,
                                ))
                              IconButton(
                                onPressed: _toggleAutoScroll,
                                icon: Icon(
                                  _autoScrolling
                                      ? AnikumoIcons.pause_rounded
                                      : AnikumoIcons.play_arrow_rounded,
                                  color: Colors.white,
                                ),
                                tooltip: _autoScrolling
                                    ? S.t('停止自动滚动')
                                    : S.t('自动滚动'),
                              ),
                            if (_isContinuous &&
                                MangaFeatures.isInstalled(
                                  MangaFeatures.autoScrollId,
                                ))
                              IconButton(
                                onPressed: _showAutoScrollSpeedSheet,
                                icon: const Icon(
                                  AnikumoIcons.speed_rounded,
                                  color: Colors.white,
                                ),
                                tooltip: S.t('自动滚动速度'),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _diagText() {
    final page = _pages.isEmpty
        ? null
        : _pages[_page.clamp(0, _pages.length - 1)];
    final host = page == null
        ? '-'
        : (Uri.tryParse(page.url)?.host ?? page.url.split(':').first);
    return [
      S.f('模式 {} · 页 {}/{}', [_mode, _pages.isEmpty ? 0 : _page + 1, _pages.length]),
      S.f('状态 {}', [
        _loading
            ? S.t('加载中')
            : _failed
            ? S.t('加载失败')
            : S.t('已加载'),
      ]),
      S.f('页图域名 {}', [host]),
      S.f('调光 {} · 分镜 {} · 裁边 {}', [
        _dim.toStringAsFixed(2),
        _panelMode ? S.t('开') : S.t('关'),
        _autoTrim ? S.t('开') : S.t('关'),
      ]),
      S.f('源 {}', [_manga.source]),
    ].join('\n');
  }

  Widget _buildContent() {
    if (_loading) {
      // Batch 188: name the chapter being loaded. A bare
      // spinner on black read as a frozen black screen
      // when a chapter switch took a while.
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Colors.white),
            const SizedBox(height: 16),
            // B346: long chapter titles wrapped unbounded (landscape
            // overflow / edge-to-edge text).
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                _chapter.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
      );
    }
    if (_failed || _pages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                S.t('这一话加载失败（源没返回页图，或请求被源站拒绝）'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => _loadChapter(_chapterIndex),
              child: Text(S.t('重试')),
            ),
            const SizedBox(height: 8),
            // B398-C: header probe against the cover, then
            // reload the chapter with the saved headers.
            OutlinedButton(
              onPressed: _probingChapter
                  ? null
                  : () async {
                      setState(() => _probingChapter = true);
                      final ok = await _probeHeadersAndReload(_manga.coverUrl);
                      if (!mounted) return;
                      setState(() => _probingChapter = false);
                      if (ok) _loadChapter(_chapterIndex);
                    },
              child: Text(
                _probingChapter ? S.t('正在自动寻找可用请求头…') : S.t('一键换头重试'),
              ),
            ),
          ],
        ),
      );
    }
    if (_panelActive && _pages.isNotEmpty) {
      return ValueListenableBuilder<int>(
        valueListenable: _pageNotifier,
        builder: (context, page, _) {
          final index = page.clamp(0, _pages.length - 1);
          final mangaPage = _pages[index];
          if (!mangaPage.url.startsWith('http') &&
              !mangaPage.url.startsWith('file://') &&
              !mangaPage.url.toLowerCase().startsWith('data:')) {
            return _pageErrorWidget(mangaPage.url, null);
          }
          return MangaPanelView(
            key: ValueKey('panel-$index-${mangaPage.url}'),
            url: mangaPage.url,
            headers: mangaPage.headers,
            rtl: _isRtl,
            onNextPage: () {
              if (index + 1 < _pages.length) {
                _goToRealPage(index + 1);
              } else {
                _nextChapter();
              }
            },
            onPrevPage: () {
              if (index > 0) _goToRealPage(index - 1);
            },
            onTapMiddle: _toggleOverlay,
          );
        },
      );
    }
    if (_isContinuous) {
      return GestureDetector(
        // B323 (#8): while auto-scrolling (or paused) a tap
        // pauses/resumes instead of toggling the chrome.
        onTap: () {
          if (!_overlayVisible && !_autoScrolling && !_autoScrollPaused) {
            _toggleOverlay();
          } else if (_autoScrolling) {
            _pauseAutoScroll();
          } else if (_autoScrollPaused) {
            _startAutoScroll();
          } else {
            _toggleOverlay();
          }
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            // Batch 186: pulling past the last page is a
            // deliberate "give me the next chapter".
            if (notification is OverscrollNotification &&
                notification.overscroll > 0) {
              _maybeAutoNextChapter();
            }
            return false;
          },
          child: ListView.builder(
            controller: _scrollController,
            // Batch 88: a taller cache extent keeps pages that
            // just scrolled off alive a little longer, so a
            // small scroll back doesn't rebuild (and re-flash)
            // them.
            scrollCacheExtent: const ScrollCacheExtent.pixels(1600),
            itemCount: _pages.length + 1,
            itemBuilder: (context, index) {
              if (index == _pages.length) {
                return Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: FilledButton(
                        onPressed: _nextChapter,
                        child: Text(S.t('下一话')),
                      ),
                    ),
                  ),
                );
              }
              // Batch 73: in landscape the strip no longer
              // stretches edge to edge — pages stay at a
              // readable width and sit centered. Portrait
              // widths are below the cap and unchanged.
              final screenWidth = MediaQuery.sizeOf(context).width;
              final width = screenWidth > 640 ? 640.0 : screenWidth;
              final stripPage = _pages[index];
              // Batch 251: reserve the page's measured
              // height (or the chapter median) while it
              // loads — a flat 1.4 guess snapped to the
              // real height on every arrival.
              final stripHeight = _stripPageHeight(stripPage.url, width);
              final stripSpec = mangaPageLoadSpec(
                manga: _manga,
                chapter: _chapter,
                page: stripPage,
              );
              return RepaintBoundary(
                child: Center(
                  child: _filtered(
                    // B398-C: empty URL / downloaded file pages
                    // in the strip (file:// used to go into
                    // CachedNetworkImage and fail black).
                    (!stripPage.url.startsWith('http') &&
                            !stripPage.url.startsWith('file://') &&
                            !stripPage.url.toLowerCase().startsWith('data:'))
                        ? SizedBox(
                            width: width,
                            height: stripHeight,
                            child: _pageErrorWidget(stripPage.url, stripHeight),
                          )
                        : stripPage.url.toLowerCase().startsWith('data:')
                        ? Builder(
                            builder: (context) {
                              final bytes = decodeMangaDataUri(stripPage.url);
                              return bytes == null
                                  ? SizedBox(
                                      width: width,
                                      height: stripHeight,
                                      child: _pageErrorWidget(
                                        stripPage.url,
                                        stripHeight,
                                      ),
                                    )
                                  : Image.memory(
                                      bytes,
                                      width: width,
                                      fit: BoxFit.fitWidth,
                                      cacheWidth: _stripDecodeWidth,
                                      errorBuilder: (context, error, _) =>
                                          _pageErrorWidget(
                                            stripPage.url,
                                            stripHeight,
                                            error: error,
                                          ),
                                    );
                            },
                          )
                        : stripPage.url.startsWith('file://')
                        ? Image.file(
                            File(Uri.parse(stripPage.url).toFilePath()),
                            width: width,
                            fit: BoxFit.fitWidth,
                            cacheWidth: _stripDecodeWidth,
                            errorBuilder: (context, error, _) =>
                                _pageErrorWidget(
                                  stripPage.url,
                                  stripHeight,
                                  error: error,
                                ),
                          )
                        : stripSpec != null
                        // Batch 102/103: pipeline pages in the strip
                        // (see _pageImage).
                        ? MangaTransformedImage(
                            key: ValueKey(
                              '${stripPage.url}#${_nonceFor(stripPage.url)}',
                            ),
                            url: stripPage.url,
                            headers: stripPage.headers,
                            cacheManager: mangaPageCacheManager,
                            spec: stripSpec,
                            priority: MangaImagePriority.visible,
                            width: width,
                            memCacheWidth: mangaDecodeWidthForAspect(
                              decodeWidth: _stripDecodeWidth,
                              aspect: _pageAspects[stripPage.url],
                            ),
                            fit: BoxFit.fitWidth,
                            placeholder: SizedBox(
                              width: width,
                              height: stripHeight,
                              child: _pageLoadingWidget(
                                stripPage.url,
                                height: stripHeight,
                              ),
                            ),
                            errorWidget: _pageErrorWidget(
                              stripPage.url,
                              stripHeight,
                            ),
                            errorBuilder: (error) => _pageErrorWidget(
                              stripPage.url,
                              stripHeight,
                              error: error,
                            ),
                          )
                        : CachedNetworkImage(
                            key: ValueKey(
                              '${_pages[index].url}#${_nonceFor(_pages[index].url)}',
                            ),
                            imageUrl: _pages[index].url,
                            httpHeaders: _pages[index].headers,
                            cacheManager: mangaPageCacheManager,
                            width: width,
                            memCacheWidth: mangaDecodeWidthForAspect(
                              decodeWidth: _stripDecodeWidth,
                              aspect: _pageAspects[_pages[index].url],
                            ),
                            fit: BoxFit.fitWidth,
                            // Batch 88: no fade-in here. The default 500ms
                            // fade cross-fades FROM the transparent
                            // placeholder — i.e. from the black scaffold —
                            // so every page entering during a scroll flashed
                            // as a black bar that then "disappeared".
                            // Keeping the old frame on re-resolution stops
                            // the same flash when an item is rebuilt.
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                            useOldImageOnUrlChange: true,
                            placeholder: (context, _) => SizedBox(
                              width: width,
                              height: stripHeight,
                              child: _pageLoadingWidget(
                                _pages[index].url,
                                height: stripHeight,
                              ),
                            ),
                            errorWidget: (context, _, error) =>
                                _pageErrorWidget(
                                  _pages[index].url,
                                  stripHeight,
                                  error: error,
                                ),
                          ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        // Batch 186: swiping past the last page loads the
        // next chapter (the tap zones already did). The
        // reading-end edge flips with direction: trailing
        // in LTR, leading in RTL.
        if (notification is OverscrollNotification &&
            _atReadingEnd &&
            ((_isRtl && notification.overscroll < 0) ||
                (!_isRtl && notification.overscroll > 0))) {
          _maybeAutoNextChapter();
        }
        return false;
      },
      child: PageView.builder(
        // B410: keep neighbours built so a page turn
        // never pays first-build of the incoming page.
        allowImplicitScrolling: true,
        controller: _pageController,
        physics: _zoomLocked ? const NeverScrollableScrollPhysics() : null,
        itemCount: _spreadActive ? spreadCount(_pages.length) : _pages.length,
        onPageChanged: (displayIndex) {
          _pageNotifier.value = _realPageOf(displayIndex);
          _autoElapsed = 0;
          _recordProgress();
          _precacheAround(_page);
          _onPageTurned();
        },
        itemBuilder: (context, displayIndex) {
          if (_spreadActive) {
            final total = spreadCount(_pages.length);
            final spread = _isRtl ? total - 1 - displayIndex : displayIndex;
            final visual = spreadVisualPages(
              spread,
              _pages.length,
              rtl: _isRtl,
            );
            return GestureDetector(
              onTapUp: _handlePagedTap,
              child: Row(
                children: [
                  for (final realIndex in visual)
                    Expanded(child: _pageImage(realIndex)),
                ],
              ),
            );
          }
          final realIndex = _realPageOf(displayIndex);
          return GestureDetector(
            onTapUp: _handlePagedTap,
            child: _pageImage(realIndex),
          );
        },
      ),
    );
  }
}

/// B398-C: a failed page's error tile — shows WHY (empty
/// URL / HTTP code / decode / timeout / network), a retry
/// button, and 一键换头重试 (probe header combinations
/// against this page, save the winner, reload). One
/// automatic retry still fires first for transient drops
/// (batch 90), except for empty-URL pages where retrying
/// the same nothing is pointless.
class _PageError extends StatefulWidget {
  const _PageError({
    required this.height,
    required this.failure,
    required this.canAutoRetry,
    required this.onAutoRetry,
    required this.onRetry,
    required this.onProbeHeaders,
  });

  final double? height;
  final MangaPageFailure failure;
  final bool canAutoRetry;
  final VoidCallback onAutoRetry;
  final VoidCallback onRetry;
  final Future<bool> Function() onProbeHeaders;

  @override
  State<_PageError> createState() => _PageErrorState();
}

class _PageErrorState extends State<_PageError> {
  Timer? _timer;
  bool _autoFired = false;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    if (widget.canAutoRetry) {
      _timer = Timer(const Duration(milliseconds: 1200), () {
        if (!mounted) return;
        setState(() => _autoFired = true);
        widget.onAutoRetry();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String get _reason {
    final f = widget.failure;
    return switch (f.kind) {
      'empty' => S.t('这一页图片地址为空（源没有返回页图）'),
      'http' => S.f('这一页加载失败：HTTP {}（多半是防盗链或请求头被拒）', [f.httpCode]),
      'decode' => S.t('这一页图片解码失败（源站返回的可能不是图片）'),
      'timeout' => S.t('这一页加载超时'),
      'network' => S.t('这一页网络连接失败'),
      'login' => S.t('这一页需要登录后才能看（到漫画源里网页登录后重试）'),
      'region' => S.t('这一页有地区限制（源站不对当前地区开放）'),
      'rate-limit' => S.t('源站限流了，等几分钟再重试'),
      'verification' => S.t('这一页被源站验证拦截（到漫画源里完成网页验证后重试）'),
      _ => S.t('这一页加载失败'),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (widget.canAutoRetry && !_autoFired) {
      return SizedBox(
        height: widget.height,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Colors.white54),
              const SizedBox(height: 8),
              Text(
                S.t('加载失败，自动重试中…'),
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: widget.height,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                AnikumoIcons.broken_image_outlined,
                color: Colors.white54,
              ),
              const SizedBox(height: 8),
              Text(
                _reason,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton(
                    onPressed: _probing ? null : widget.onRetry,
                    child: Text(S.t('重试')),
                  ),
                  OutlinedButton(
                    onPressed: _probing
                        ? null
                        : () async {
                            setState(() => _probing = true);
                            await widget.onProbeHeaders();
                            if (mounted) {
                              setState(() => _probing = false);
                            }
                          },
                    child: Text(_probing ? S.t('正在自动寻找可用请求头…') : S.t('一键换头重试')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// B398-C: page loading placeholder with an exit — a
/// wedged image request used to spin on black forever
/// (the cache manager's HTTP fetch has no timeout).
/// After 20s it names the stall and offers retry / 换头.
class _PageLoading extends StatefulWidget {
  const _PageLoading({
    super.key,
    required this.height,
    required this.onRetry,
    required this.onProbeHeaders,
  });

  final double? height;
  final VoidCallback onRetry;
  final Future<bool> Function() onProbeHeaders;

  @override
  State<_PageLoading> createState() => _PageLoadingState();
}

class _PageLoadingState extends State<_PageLoading> {
  Timer? _timer;
  bool _stalled = false;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 20), () {
      if (mounted) setState(() => _stalled = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Colors.white54),
            if (_stalled) ...[
              const SizedBox(height: 12),
              Text(
                S.t('这一页加载很久了，可能是请求头被源站拒绝'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton(
                    onPressed: _probing ? null : widget.onRetry,
                    child: Text(S.t('重试')),
                  ),
                  OutlinedButton(
                    onPressed: _probing
                        ? null
                        : () async {
                            setState(() => _probing = true);
                            await widget.onProbeHeaders();
                            if (mounted) {
                              setState(() => _probing = false);
                            }
                          },
                    child: Text(_probing ? S.t('正在自动寻找可用请求头…') : S.t('一键换头重试')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Pinch-zoom wrapper for one reader page (batch 15, M3).
/// Reports zoom state upward so the PageView can stop swiping
/// while the user pans a zoomed page.
class _ZoomablePage extends StatefulWidget {
  const _ZoomablePage({required this.child, required this.onZoomLockChanged});

  final Widget child;
  final void Function(bool locked) onZoomLockChanged;

  @override
  State<_ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<_ZoomablePage> {
  final TransformationController _controller = TransformationController();
  bool _locked = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onInteraction() {
    final scale = _controller.value.getMaxScaleOnAxis();
    final locked = scale > 1.02;
    if (locked != _locked) {
      _locked = locked;
      widget.onZoomLockChanged(locked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return InteractiveViewer(
          transformationController: _controller,
          minScale: 1,
          maxScale: 4,
          onInteractionUpdate: (_) => _onInteraction(),
          onInteractionEnd: (_) => _onInteraction(),
          child: SizedBox(
            width: constraints.maxWidth,
            height: constraints.maxHeight,
            child: widget.child,
          ),
        );
      },
    );
  }
}

/// Batch 251: strip geometry over measured page aspects
/// (pure; the reader state delegates). [urls] are the
/// chapter's pages in order; a url missing from
/// [aspects] uses [fallbackAspect].
double stripOffsetForPageIn(
  List<String> urls,
  Map<String, double> aspects,
  double fallbackAspect,
  int page,
  double width,
) {
  var sum = 0.0;
  final end = page.clamp(0, urls.length);
  for (var i = 0; i < end; i++) {
    sum += width * (aspects[urls[i]] ?? fallbackAspect);
  }
  return sum;
}

/// The page under the reading line (viewport middle) at
/// [offset]; the last page when the line runs past the
/// end, 0 for an empty chapter.
int stripPageAtOffsetIn(
  List<String> urls,
  Map<String, double> aspects,
  double fallbackAspect,
  double offset,
  double width,
  double viewportHeight,
) {
  if (urls.isEmpty) return 0;
  final line = offset + viewportHeight * 0.5;
  var acc = 0.0;
  for (var i = 0; i < urls.length; i++) {
    acc += width * (aspects[urls[i]] ?? fallbackAspect);
    if (line < acc) return i;
  }
  return urls.length - 1;
}

/// Batch 311 (#13): left-side clip for the colorize
/// before/after compare slider.
class _SplitClipper extends CustomClipper<Rect> {
  const _SplitClipper(this.split);

  final double split;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * split, size.height);

  @override
  bool shouldReclip(_SplitClipper oldClipper) => oldClipper.split != split;
}
