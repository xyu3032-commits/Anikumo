import 'package:anikumo/utils/tap_debouncer.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/dialog/material_bottom_sheet.dart';
import 'package:anikumo/bean/widget/anikumo_menu.dart';
import 'package:anikumo/bean/widget/loading_indicator.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/bean/widget/state_presentation.dart';
import 'package:anikumo/bean/theme/signature.dart';
import 'package:anikumo/bean/widget/violet_components.dart';

import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/pages/compare/compare_entries.dart';
import 'package:anikumo/pages/search/cross_search_widgets.dart';
import 'package:anikumo/pages/search/search_controller.dart';
import 'package:anikumo/services/cross_search_trio.dart';
import 'package:anikumo/services/search/search_zone_weights.dart';
import 'package:anikumo/services/search/unified_search.dart';
import 'package:anikumo/services/search/search_dedupe.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/manga/cross_media.dart';
import 'package:anikumo/services/manga/manga_api.dart';
import 'package:anikumo/services/manga/manga_sources.dart';
import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/ui/app_extras.dart';
import 'package:anikumo/services/manga/manga_search_utils.dart';
import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/services/novel/novel_api.dart';
import 'package:anikumo/services/novel/novel_sources.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:liuguang_core/liuguang_core.dart' as lg;
import 'package:anikumo/pages/liuguang/film_widgets.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/utils/date_time.dart';
import 'package:anikumo/utils/search_parser.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/search/scan_dispatch.dart';
import 'package:anikumo/services/search/voice_search.dart';
import 'package:anikumo/pages/search/image_search_sheet.dart';
import 'package:anikumo/pages/search/search_suggestions_dropdown.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/search/search_suggestions.dart';

part 'search_filter_sheet.dart';
part 'search_widgets.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.controller,
    this.initialQuery = '',
  });

  final SearchPageController controller;
  final String initialQuery;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  // Preserve the input subtree when the header moves in or out of the scroll view.
  final _searchHeaderKey = GlobalKey();
  String? _submittedQuery;
  bool _managingHistory = false;

  // Unified search: anime, manga and novels in one page.
  // Batch 64: the mode defaults to THIS zone (anime) — it
  // used to default to 全部， so an anime-zone search opened
  // on a mixed page. Batch 72: submits fetch only the
  // visible mode's backends; the rest load lazily on the
  // first switch to them (see _ensureModeData).
  CrossSearchMode _searchMode = CrossSearchMode.anime;

  // Batch 72: which query each zone's backend was last
  // fetched for. Submits only fetch the visible mode's
  // backend; the others load lazily on the first switch to
  // a mode that shows them (_ensureModeData), so an anime
  // search no longer pays for the manga JS bridge and the
  // novel fan-out it will never display.
  String? _animeFetchedFor;
  String? _mangaFetchedFor;
  String? _novelFetchedFor;
  String? _filmFetchedFor;
  List<MangaItem> _mangaResults = const [];

  /// Batch 64: the manga-mode list — the same results the
  /// manga zone's own search would show (ranked, not
  /// strict-filtered). _mangaResults above stays the
  /// precision-filtered companion-section list.
  List<MangaItem> _mangaResultsAll = const [];

  /// Batch 75: cross-search bookkeeping — the raw merged
  /// list behind the ranked views (「更多搜索」 unions onto
  /// it so the original results stay), the sources the
  /// default trio search already covered, and the keyword
  /// they were searched with.
  List<MangaItem> _mangaRawMerged = const [];
  Set<String> _mangaSearchedIds = {};
  String _mangaKeyword = '';
  bool _mangaExpanding = false;

  /// Manga entries auto-hidden because the source has no
  /// readable chapters for them (batch 12).
  final Set<String> _hiddenMangaKeys = {};

  List<MangaItem> get _visibleMangaResults => [
    for (final item in _mangaResults)
      if (!_hiddenMangaKeys.contains(item.storageKey)) item,
  ];

  List<MangaItem> get _visibleMangaModeResults => [
    for (final item in _mangaResultsAll)
      if (!_hiddenMangaKeys.contains(item.storageKey)) item,
  ];
  bool _mangaLoading = false;
  int _mangaGeneration = 0;

  /// Batch 293 (#13): per-zone failure flags for the
  /// grouped view — one zone failing renders its own
  /// retry row and never takes the other groups down.
  bool _mangaFailed = false;

  SearchPageController get _controller => widget.controller;
  bool get _hasSearched => _submittedQuery != null;

  // Batch 284 (#18/#19): voice input and the in-app
  // scanner. Both entries earn their place only when the
  // platform can actually serve them — voice availability
  // is probed once (recognizer + permission), and the
  // scanner exists on the mobile platforms only.
  bool _voiceAvailable = false;

  // B362 (#53): film favourite titles for suggestions
  // (the film store is async, loaded once on open).
  List<(String, String)> _filmFavoriteTitles = const [];

  bool get _scanAvailable => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    // B376: lock/unlock/hidden-set or guest flips
    // re-filter suggestions and personal sections now,
    // not on next page open.
    PrivacySpace.revision.addListener(_onPrivacyChanged);
    PrivacyGate.guestRevision.addListener(_onPrivacyChanged);
    _scroll.addListener(_loadMoreOnScroll);
    _inputFocus.addListener(() {
      if (mounted) setState(() {});
    });
    _controller.loadSearchHistories();
    unawaited(() async {
      try {
        final engine = await VideoEngineService.instance.engine();
        final favorites = await engine.favorites.list();
        if (mounted) {
          setState(
            () => _filmFavoriteTitles = [
              for (final favorite in favorites)
                if (favorite.mediaSnapshot.isNotEmpty)
                  (
                    favorite.mediaId,
                    lg.TVSeries.mediaFromJson(favorite.mediaSnapshot).title,
                  ),
            ],
          );
        }
      } catch (_) {}
    }());
    if (widget.initialQuery.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submit(widget.initialQuery);
      });
    }
    unawaited(() async {
      final available = await VoiceSearchService.instance.isAvailable();
      if (mounted && available) setState(() => _voiceAvailable = true);
    }());
  }

  /// Batch 284 (#19): opens the scanner and acts on the
  /// dispatched result — a search term is filled in and
  /// submitted; a LAN payload routes to the backup page
  /// with the endpoint prefilled. Deep links never come
  /// back here: the scan page opens them in place.
  Future<void> _openScanner() async {
    final result = await context.pushNamed<Object?>('/search/scan/');
    if (!mounted || result == null) return;
    switch (result) {
      case ScanSearch(:final query):
        _writeInput(query);
        await _submit(query);
      case ScanLanReceive(:final endpoint):
        await context.pushNamed(
          '/settings/toolbox/backup/',
          arguments: endpoint,
        );
      default:
        break;
    }
  }

  /// Batch 284 (#18): the listening sheet — live
  /// transcript while the recognizer runs; the final
  /// utterance fills the search box and submits.
  Future<void> _startVoiceSearch() async {
    final text = await showModalBottomSheet<String>(
      backgroundColor: ImmersivePalette.soft,
      context: context,
      isScrollControlled: true,
      builder: (_) => Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: const _VoiceListenSheet(),
      ),
    );
    if (!mounted || text == null || text.trim().isEmpty) return;
    _writeInput(text.trim());
    await _submit(text.trim());
  }

  void _onPrivacyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    PrivacySpace.revision.removeListener(_onPrivacyChanged);
    PrivacyGate.guestRevision.removeListener(_onPrivacyChanged);
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _writeInput(String value) {
    _input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  Future<void> _submit(String value) async {
    final filters = SearchParser(value).toFilterState();
    // B362 (#53): hot-term counts feed the suggestion
    // dropdown's resting state.
    if (filters.keyword.trim().isNotEmpty) {
      unawaited(SearchHotTerms.record(filters.keyword));
    }
    final query = SearchParser.fromFilterState(filters);
    _inputFocus.unfocus();
    _writeInput(query);
    setState(() {
      _submittedQuery = query;
      // Batch 72: a new query invalidates the other zones'
      // results — clear them so a later mode switch can
      // never show the previous query's manga/novels.
      _mangaResults = const [];
      _mangaResultsAll = const [];
      _mangaLoading = false;
      _novelResults = const [];
      _novelResultsAll = const [];
      _novelLoading = false;
      _filmResults = const [];
      _filmLoading = false;
      _mangaFailed = false;
      _novelFailed = false;
      _filmFailed = false;
      _animeFetchedFor = null;
      _mangaFetchedFor = null;
      _novelFetchedFor = null;
      _filmFetchedFor = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    // Batch 72: only the visible mode's backends run (plus
    // anime, this page's primary). The rest are fetched by
    // _ensureModeData when the user switches to them.
    _animeFetchedFor = query;
    final request = _controller.searchBangumi(query, type: 'init');
    switch (_searchMode) {
      case CrossSearchMode.anime:
        break;
      case CrossSearchMode.manga:
        _mangaFetchedFor = filters.keyword;
        _searchManga(filters.keyword);
      case CrossSearchMode.novel:
        _novelFetchedFor = filters.keyword;
        _searchNovel(filters.keyword);
      case CrossSearchMode.film:
        _filmFetchedFor = filters.keyword;
        _searchFilm(filters.keyword);
      case CrossSearchMode.all:
        _mangaFetchedFor = filters.keyword;
        _searchManga(filters.keyword);
        _novelFetchedFor = filters.keyword;
        _searchNovel(filters.keyword);
        _filmFetchedFor = filters.keyword;
        _searchFilm(filters.keyword);
    }
    await request;
  }

  /// Batch 72: lazy per-mode fetching — called when the
  /// mode switch changes what is visible. Anything already
  /// fetched for the current query is left alone.
  void _ensureModeData(CrossSearchMode mode) {
    final query = _submittedQuery;
    if (query == null) return;
    final keyword = SearchParser(query).toFilterState().keyword;
    if ((mode == CrossSearchMode.anime || mode == CrossSearchMode.all) &&
        _animeFetchedFor != query) {
      _animeFetchedFor = query;
      _controller.searchBangumi(query, type: 'init');
    }
    if ((mode == CrossSearchMode.manga || mode == CrossSearchMode.all) &&
        _mangaFetchedFor != keyword) {
      _mangaFetchedFor = keyword;
      _searchManga(keyword);
    }
    if ((mode == CrossSearchMode.novel || mode == CrossSearchMode.all) &&
        _novelFetchedFor != keyword) {
      _novelFetchedFor = keyword;
      _searchNovel(keyword);
    }
    if ((mode == CrossSearchMode.film || mode == CrossSearchMode.all) &&
        _filmFetchedFor != keyword) {
      _filmFetchedFor = keyword;
      _searchFilm(keyword);
    }
  }

  /// Batch 293 (#13): single funnel for scope changes —
  /// the top switch and every group's 查看全部 land here,
  /// so lazy per-mode fetching behaves identically.
  void _switchMode(CrossSearchMode mode) {
    if (_searchMode != mode) setState(() => _searchMode = mode);
    _ensureModeData(mode);
  }

  /// Batch 293 (#13): 查看全部 for one group — switches to
  /// that zone's dedicated mode, which renders its full
  /// result list for the same keyword (no refetch: the
  /// grouped view already paid for it).
  void _viewAll(CrossSearchMode section) {
    final target = unifiedViewAllMode(section);
    if (target != null) _switchMode(target);
  }

  /// Batch 293 (#13): retry one failed group in place;
  /// the other groups keep their results untouched.
  void _retrySection(CrossSearchMode section) {
    final query = _submittedQuery;
    if (query == null) return;
    final keyword = SearchParser(query).toFilterState().keyword;
    switch (section) {
      case CrossSearchMode.anime:
        _animeFetchedFor = query;
        _controller.searchBangumi(query, type: 'init');
      case CrossSearchMode.manga:
        _mangaFetchedFor = keyword;
        setState(() => _mangaFailed = false);
        _searchManga(keyword);
      case CrossSearchMode.novel:
        _novelFetchedFor = keyword;
        setState(() => _novelFailed = false);
        _searchNovel(keyword);
      case CrossSearchMode.film:
        _filmFetchedFor = keyword;
        setState(() => _filmFailed = false);
        _searchFilm(keyword);
      case CrossSearchMode.all:
        break;
    }
  }

  /// Batch 293 (#13): the 查看全部 trailing entry of a
  /// group header, shown only when the preview is capped.
  Widget? _viewAllTrailing(CrossSearchMode section, int totalCount) {
    if (!unifiedSectionHasMore(totalCount)) return null;
    return TextButton.icon(
      onPressed: () => _viewAll(section),
      icon: const Icon(AnikumoIcons.chevron_right_rounded, size: 18),
      iconAlignment: IconAlignment.end,
      label: Text(S.t('查看全部')),
    );
  }

  /// Batch 293 (#13): one group's failure row — zone
  /// label + its own retry, isolated from other groups.
  Widget _sectionErrorRow(CrossSearchMode section) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Icon(
            AnikumoIcons.cloud_off_rounded,
            size: 20,
            color: ImmersivePalette.muted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              S.f('{}搜索失败', [S.t(section.label)]),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: ImmersivePalette.muted,
              ),
            ),
          ),
          TextButton.icon(
            onPressed: () => _retrySection(section),
            icon: const Icon(AnikumoIcons.refresh_rounded, size: 18),
            label: Text(S.t('重试')),
          ),
        ],
      ),
    );
  }

  Future<void> _searchManga(String keyword) async {
    final generation = ++_mangaGeneration;
    if (keyword.trim().isEmpty) {
      setState(() {
        _mangaResults = const [];
        _mangaLoading = false;
      });
      return;
    }
    // Batch 75: a fresh search starts again from the trio.
    _mangaKeyword = keyword;
    _mangaSearchedIds = {
      for (final source in MangaApi.crossSearchSources()) source.id,
    };
    _mangaRawMerged = const [];
    _mangaExpanding = false;
    setState(() {
      _mangaLoading = true;
      _hiddenMangaKeys.clear();
    });
    // Multi-source (batch 14): the manga section follows the
    // manga zone's active source instead of hard-coding
    // MangaDex. Items carry their source, so detail routing and
    // the availability check below resolve per-source as usual.
    // Batch 37: this await had no failure path — a throwing
    // manga source (the broken-JS case) left _mangaLoading
    // true and the page sat on 正在搜索 forever. Settle to the
    // empty state on error; the anime side is unaffected.
    // Batch 72: results are applied through one funnel for
    // both the progressive partial merges and the final
    // list, so the section fills in as sources land instead
    // of waiting for the slowest one.
    void apply(List<MangaItem> results) {
      if (!mounted || generation != _mangaGeneration) return;
      _mangaRawMerged = results;
      // Batch 64: keep two views of the same results. The
      // dedicated manga mode must behave like the manga
      // zone's own search — ranked results as the sources
      // returned them. The batch-26 strict filter stays ONLY
      // on the companion section (全部 mode), where precision
      // matters; applied to the dedicated mode it emptied
      // the page whenever titles didn't literally contain
      // the keyword (alternate/translated names), while the
      // same search worked fine inside the manga zone.
      final ranked = rankMangaResults(results, keyword);
      for (final item in ranked) {
        if (!mangaHasInfo(item)) _hiddenMangaKeys.add(item.storageKey);
      }
      setState(() {
        _mangaResultsAll = ranked;
        _mangaResults = [
          for (final item in filterRelevantMangaResults(
            ranked,
            keyword,
            strict: true,
          ))
            if (mangaHasInfo(item)) item,
        ];
      });
    }

    List<MangaItem> results;
    var failed = false;
    try {
      // Batch 72: parallel multi-source merge with partial
      // emissions (see MangaApi.searchMangaMulti).
      results = await MangaApi.searchMangaMulti(
        keyword,
        limit: 24,
        onPartial: apply,
      );
    } catch (_) {
      // Batch 293 (#13): keep whatever partial merges
      // already landed; the group only turns into a
      // failure row when nothing arrived at all.
      failed = true;
      results = _mangaRawMerged;
    }
    if (!mounted || generation != _mangaGeneration) return;
    apply(results);
    setState(() {
      _mangaLoading = false;
      _mangaFailed = failed;
    });
    _checkMangaAvailability(_mangaResultsAll, generation);
  }

  // Batch 72: the availability probe costs one source
  // call per item; cap it at the first 12 ranked results
  // (the rest stay visible, matching the checker's
  // failed-check-stays-visible rule) so it stops competing
  // with cover loads for the bridge and the network.
  void _checkMangaAvailability(List<MangaItem> items, int generation) {
    // Batch 91: same stop-when-covered rule as the manga
    // search page — the probe must not keep fetching
    // chapters (and hiding results) after the user has
    // opened a manga or left search.
    bool active() =>
        mounted &&
        generation == _mangaGeneration &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    MangaAvailabilityChecker.checkAll(
      items.take(12).toList(),
      shouldContinue: active,
      onResult: (item, readable) {
        if (!active() || readable) return;
        setState(() => _hiddenMangaKeys.add(item.storageKey));
      },
    );
  }

  /// Batch 75: 「更多搜索」 — widen the manga search to every
  /// source the trio did not cover, keeping the results
  /// already on screen (the union re-ranks as one list).
  Future<void> _expandMangaSearch() async {
    final keyword = _mangaKeyword;
    if (keyword.trim().isEmpty || _mangaExpanding || _mangaLoading) return;
    final generation = _mangaGeneration;
    setState(() => _mangaExpanding = true);
    List<MangaItem> rest;
    try {
      rest = await MangaApi.searchMangaRest(
        keyword,
        excludeIds: _mangaSearchedIds,
      );
    } catch (_) {
      rest = const [];
    }
    if (!mounted || generation != _mangaGeneration) return;
    _mangaSearchedIds = {for (final source in MangaSources.all()) source.id};
    setState(() => _mangaExpanding = false);
    if (rest.isEmpty) {
      AnikumoDialog.showToast(message: S.t('其他源也没有找到更多结果'));
      return;
    }
    // Re-apply through the same funnel _searchManga uses:
    // ranked view + strict companion view over the union.
    final ranked = rankMangaResults([..._mangaRawMerged, ...rest], keyword);
    for (final item in ranked) {
      if (!mangaHasInfo(item)) _hiddenMangaKeys.add(item.storageKey);
    }
    setState(() {
      _mangaRawMerged = [..._mangaRawMerged, ...rest];
      _mangaResultsAll = ranked;
      _mangaResults = [
        for (final item in filterRelevantMangaResults(
          ranked,
          keyword,
          strict: true,
        ))
          if (mangaHasInfo(item)) item,
      ];
    });
    _checkMangaAvailability(rest, generation);
  }

  // Batch 48: novel side of the cross search — every novel
  // source at once (NovelApi.searchAll), strict-ranked like
  // the companion rails.
  // Batch 64: two views, same split as the manga side —
  // _novelResults stays strict for the 全部-mode section,
  // while _novelResultsAll (ranked, unfiltered) feeds the
  // dedicated novel mode, matching the novel zone's own
  // search which never strict-filters.
  List<NovelItem> _novelResults = const [];
  List<NovelItem> _novelResultsAll = const [];
  bool _novelLoading = false;
  int _novelGeneration = 0;
  bool _novelFailed = false;

  /// Batch 75: same trio bookkeeping as the manga side —
  /// the raw list behind the ranked views, the covered
  /// sources, and the keyword.
  List<NovelItem> _novelRawAll = const [];
  Set<String> _novelSearchedIds = {};
  String _novelKeyword = '';
  bool _novelExpanding = false;

  Future<void> _searchNovel(String keyword) async {
    final generation = ++_novelGeneration;
    if (keyword.trim().isEmpty) {
      setState(() {
        _novelResults = const [];
        _novelResultsAll = const [];
        _novelLoading = false;
      });
      return;
    }
    // Batch 75: the cross search starts from the trio,
    // like the manga side; the novel zone's own search page
    // still fans out to every source via searchAll.
    _novelKeyword = keyword;
    _novelSearchedIds = {
      for (final source in NovelApi.crossSearchSources()) source.id,
    };
    _novelRawAll = const [];
    _novelExpanding = false;
    setState(() => _novelLoading = true);
    List<NovelItem> strictResults;
    List<NovelItem> allResults;
    var failed = false;
    try {
      // Batch 293 (#13): bounded wait — a wedged novel
      // source must not hold its group (or the page)
      // hostage; on timeout the group shows its retry row.
      final all = await NovelApi.searchCross(
        keyword,
      ).timeout(const Duration(seconds: 60));
      _novelRawAll = all;
      strictResults = rankNovels(keyword, all, strict: true);
      allResults = rankNovels(keyword, all);
    } catch (_) {
      failed = true;
      strictResults = const [];
      allResults = const [];
    }
    if (!mounted || generation != _novelGeneration) return;
    setState(() {
      _novelResults = strictResults;
      _novelResultsAll = allResults;
      _novelLoading = false;
      _novelFailed = failed;
    });
  }

  // Batch 231: film side of the cross search — the film
  // zone's aggregated search over its installed sources,
  // with the 全部/电影/电视剧/其他 sub-filter the user
  // asked for on the film mode.
  List<lg.MediaItem> _filmResults = const [];
  bool _filmLoading = false;
  int _filmGeneration = 0;
  bool _filmFailed = false;
  FilmCrossFilter _filmFilter = FilmCrossFilter.all;

  Future<void> _searchFilm(String keyword) async {
    final generation = ++_filmGeneration;
    if (keyword.trim().isEmpty) {
      setState(() {
        _filmResults = const [];
        _filmLoading = false;
      });
      return;
    }
    final service = VideoEngineService.instance;
    service.loadRegistry();
    if (!service.hasSources) {
      setState(() {
        _filmResults = const [];
        _filmLoading = false;
      });
      return;
    }
    setState(() => _filmLoading = true);
    List<lg.MediaItem> results;
    var failed = false;
    try {
      final engine = await service.engine();
      // Batch 293 (#13): same bounded wait as the novel
      // group — film sources are user-installed CMS
      // endpoints and can hang.
      final page = await engine
          .search(lg.SearchRequest(keyword: keyword))
          .timeout(const Duration(seconds: 25));
      results = page.items;
    } catch (_) {
      failed = true;
      results = const [];
    }
    if (!mounted || generation != _filmGeneration) return;
    setState(() {
      _filmResults = results;
      _filmLoading = false;
      _filmFailed = failed;
    });
  }

  /// B386 (#37): merged cross-zone titles strip.
  Widget _mergedTitlesStrip(List<BangumiItem> animeItems) {
    final groups = mergeCrossZoneTitles([
      for (final item in animeItems)
        SearchDedupeEntry(
          title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
          zone: '动漫',
        ),
      for (final item in _visibleMangaResults)
        SearchDedupeEntry(title: item.title, zone: '漫画'),
      for (final item in _novelResults)
        SearchDedupeEntry(title: item.title, zone: '小说'),
      for (final item in _filmResults)
        SearchDedupeEntry(title: item.title, zone: '影视'),
    ]);
    if (groups.isEmpty) return const SizedBox.shrink();
    CrossSearchMode modeFor(String zone) => switch (zone) {
      '漫画' => CrossSearchMode.manga,
      '小说' => CrossSearchMode.novel,
      '影视' => CrossSearchMode.film,
      _ => CrossSearchMode.anime,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.t('跨区同名已合并'),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          for (final group in groups.take(8))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      group.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (final zone in group.zones)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: ActionChip(
                        label: Text(S.t(zone)),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _viewAll(modeFor(zone)),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _filmSectionSlivers() {
    final status = unifiedSectionStatus(
      loading: _filmLoading,
      failed: _filmFailed,
      count: _filmResults.length,
    );
    return switch (status) {
      UnifiedSectionStatus.loading => const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: LoadingIndicator(size: 28)),
          ),
        ),
      ],
      UnifiedSectionStatus.error => [
        SliverToBoxAdapter(
          child: CrossSectionHeader(title: S.t('影视'), count: 0),
        ),
        SliverToBoxAdapter(child: _sectionErrorRow(CrossSearchMode.film)),
      ],
      UnifiedSectionStatus.empty => const [],
      UnifiedSectionStatus.ready => [
        SliverToBoxAdapter(
          child: CrossSectionHeader(
            title: S.t('影视'),
            count: _filmResults.length,
            busy: _filmLoading,
            trailing: _viewAllTrailing(
              CrossSearchMode.film,
              _filmResults.length,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: FilmRail(
            items: unifiedSectionPreview(_filmResults),
            onTapItem: (item) => openFilmDetail(context, item),
          ),
        ),
      ],
    };
  }

  List<Widget> _filmResultSlivers() {
    if (_filmLoading) {
      return const [SliverToBoxAdapter(child: _SearchLoadingState())];
    }
    final service = VideoEngineService.instance;
    service.loadRegistry();
    if (!service.hasSources) {
      return [
        SliverToBoxAdapter(
          child: GeneralEmptyState(
            icon: AnikumoIcons.movie_rounded,
            title: S.t('影视区还没有数据源'),
          ),
        ),
      ];
    }
    final filtered = _filmResults.where(_filmFilter.matches).toList();
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final filter in FilmCrossFilter.values) ...[
                  ChoiceChip(
                    label: Text(S.t(filter.label)),
                    selected: _filmFilter == filter,
                    onSelected: (_) => setState(() => _filmFilter = filter),
                  ),
                  const SizedBox(width: 7),
                ],
                const SizedBox(width: 6),
                Text(
                  S.f('{} 部影视 · 点开进入影视专区', [filtered.length]),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: ImmersivePalette.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      if (filtered.isEmpty)
        SliverToBoxAdapter(
          child: GeneralEmptyState(
            icon: AnikumoIcons.movie_rounded,
            title: S.t('没有找到影视'),
          ),
        )
      else
        SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 12,
            crossAxisSpacing: 10,
            childAspectRatio: 0.56,
          ),
          itemCount: filtered.length,
          itemBuilder: (context, index) => FilmPosterCard(
            item: filtered[index],
            onTap: () => openFilmDetail(context, filtered[index]),
          ),
        ),
    ];
  }

  /// Batch 75: 「更多搜索」 for novels — every source the
  /// trio did not cover, unioned with the results already
  /// on screen.
  Future<void> _expandNovelSearch() async {
    final keyword = _novelKeyword;
    if (keyword.trim().isEmpty || _novelExpanding || _novelLoading) return;
    final generation = _novelGeneration;
    setState(() => _novelExpanding = true);
    List<NovelItem> rest;
    try {
      rest = await NovelApi.searchCrossRest(
        keyword,
        excludeIds: _novelSearchedIds,
      );
    } catch (_) {
      rest = const [];
    }
    if (!mounted || generation != _novelGeneration) return;
    _novelSearchedIds = {for (final source in NovelSources.all()) source.id};
    setState(() => _novelExpanding = false);
    if (rest.isEmpty) {
      AnikumoDialog.showToast(message: S.t('其他源也没有找到更多结果'));
      return;
    }
    final union = [..._novelRawAll, ...rest];
    _novelRawAll = union;
    setState(() {
      _novelResults = rankNovels(keyword, union, strict: true);
      _novelResultsAll = rankNovels(keyword, union);
    });
  }

  /// Batch 75: the dedicated manga/novel modes' footer —
  /// 「更多搜索」 widening plus the trio picker entry.
  List<Widget> _crossSearchFooter({required bool manga}) {
    final installedIds = manga
        ? {for (final source in MangaSources.all()) source.id}
        : {for (final source in NovelSources.all()) source.id};
    if (installedIds.isEmpty) return const [];
    final keyword = manga ? _mangaKeyword : _novelKeyword;
    if (keyword.trim().isEmpty) return const [];
    final searched = manga ? _mangaSearchedIds : _novelSearchedIds;
    final remaining = installedIds.difference(searched).length;
    final expanding = manga ? _mangaExpanding : _novelExpanding;
    final loading = manga ? _mangaLoading : _novelLoading;
    final theme = Theme.of(context);
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
          child: Row(
            children: [
              if (expanding) ...[
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Text(
                  S.t('正在搜索更多源…'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: ImmersivePalette.muted,
                  ),
                ),
              ] else if (remaining > 0)
                FilledButton.tonalIcon(
                  onPressed: loading
                      ? null
                      : (manga ? _expandMangaSearch : _expandNovelSearch),
                  icon: const Icon(
                    AnikumoIcons.manage_search_outlined,
                    size: 18,
                  ),
                  label: Text(S.f('更多搜索（还有 {} 个源）', [remaining])),
                )
              else
                Text(
                  S.f('已搜索全部 {} 个源', [installedIds.length]),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: ImmersivePalette.muted,
                  ),
                ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _pickCrossSources(manga: manga),
                icon: const Icon(AnikumoIcons.tune, size: 18),
                label: Text(S.t('搜索源')),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  /// Batch 75: pick which sources the default cross search
  /// uses (at most [maxCrossSearchSources]). Saving re-runs
  /// that zone's search with the new trio; an empty pick
  /// means "automatic", same as 恢复默认.
  Future<void> _pickCrossSources({required bool manga}) async {
    final options = manga
        ? [
            for (final source in MangaSources.sortForDisplay(
              MangaSources.all(),
            ))
              (id: source.id, name: source.name),
          ]
        : [
            for (final source in NovelSources.sortForDisplay(
              NovelSources.all(),
            ))
              (id: source.id, name: source.name),
          ];
    if (options.isEmpty) return;
    final selected = <String>{
      if (manga)
        for (final source in MangaApi.crossSearchSources()) source.id
      else
        for (final source in NovelApi.crossSearchSources()) source.id,
    };
    final result = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: AlertDialog(
          title: Text(manga ? S.t('选择漫画搜索源') : S.t('选择小说搜索源')),
          content: SizedBox(
            width: double.maxFinite,
            child: StatefulBuilder(
              builder: (context, setLocal) => ListView(
                shrinkWrap: true,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      S.f('默认同时搜索的源，最多 {} 个；想一次搜全部源，用结果下方的「更多搜索」。', [
                        maxCrossSearchSources,
                      ]),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: ImmersivePalette.muted,
                      ),
                    ),
                  ),
                  for (final option in options)
                    CheckboxListTile(
                      value: selected.contains(option.id),
                      title: Text(option.name),
                      onChanged: (checked) {
                        if (checked == true &&
                            !selected.contains(option.id) &&
                            selected.length >= maxCrossSearchSources) {
                          AnikumoDialog.showToast(
                            message: S.f('最多选 {} 个源', [maxCrossSearchSources]),
                          );
                          return;
                        }
                        setLocal(() {
                          if (checked == true) {
                            selected.add(option.id);
                          } else {
                            selected.remove(option.id);
                          }
                        });
                      },
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, const <String>[]),
              child: Text(S.t('恢复默认')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, selected.toList()),
              child: Text(S.t('保存')),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await GStorage.putSetting(
      manga
          ? SettingsKeys.mangaCrossSearchSourceIds
          : SettingsKeys.novelCrossSearchSourceIds,
      jsonEncode(result),
    );
    if (!mounted) return;
    if (manga) {
      if (_mangaKeyword.isNotEmpty) _searchManga(_mangaKeyword);
    } else {
      if (_novelKeyword.isNotEmpty) _searchNovel(_novelKeyword);
    }
  }

  List<Widget> _novelSectionSlivers() {
    final status = unifiedSectionStatus(
      loading: _novelLoading,
      failed: _novelFailed,
      count: _novelResults.length,
    );
    return switch (status) {
      UnifiedSectionStatus.loading => const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: LoadingIndicator(size: 28)),
          ),
        ),
      ],
      UnifiedSectionStatus.error => [
        SliverToBoxAdapter(
          child: CrossSectionHeader(title: S.t('小说'), count: 0),
        ),
        SliverToBoxAdapter(child: _sectionErrorRow(CrossSearchMode.novel)),
      ],
      UnifiedSectionStatus.empty => const [],
      UnifiedSectionStatus.ready => [
        SliverToBoxAdapter(
          child: CrossSectionHeader(
            title: S.t('小说'),
            count: _novelResults.length,
            trailing: _viewAllTrailing(
              CrossSearchMode.novel,
              _novelResults.length,
            ),
          ),
        ),
        NovelResultsSliver(items: unifiedSectionPreview(_novelResults)),
      ],
    };
  }

  List<Widget> _novelResultSlivers() {
    if (_novelLoading) {
      return const [SliverToBoxAdapter(child: _SearchLoadingState())];
    }
    if (_novelResultsAll.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: GeneralEmptyState(
            icon: AnikumoIcons.auto_stories_outlined,
            title: S.t('没有找到小说'),
          ),
        ),
        ..._crossSearchFooter(manga: false),
      ];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            S.f('{} 本小说 · 点一行进入小说专区', [_novelResultsAll.length]),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: ImmersivePalette.muted),
          ),
        ),
      ),
      NovelResultsSliver(items: _novelResultsAll),
      ..._crossSearchFooter(manga: false),
    ];
  }

  List<Widget> _mangaSectionSlivers() {
    // Batch 72: partial merges render under the loading
    // state; the spinner only owns the section while
    // nothing has landed yet.
    if (_mangaLoading && _mangaResults.isEmpty) {
      return const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: LoadingIndicator(size: 28)),
          ),
        ),
      ];
    }
    final status = unifiedSectionStatus(
      loading: _mangaLoading,
      failed: _mangaFailed,
      count: _visibleMangaResults.length,
    );
    if (status == UnifiedSectionStatus.error) {
      return [
        SliverToBoxAdapter(
          child: CrossSectionHeader(title: S.t('漫画'), count: 0),
        ),
        SliverToBoxAdapter(child: _sectionErrorRow(CrossSearchMode.manga)),
      ];
    }
    if (_visibleMangaResults.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 20),
            child: Text(
              S.t('没有找到相关漫画'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: ImmersivePalette.muted),
            ),
          ),
        ),
      ];
    }
    return [
      SliverToBoxAdapter(
        child: CrossSectionHeader(
          title: S.t('漫画'),
          count: _visibleMangaResults.length,
          busy: _mangaLoading,
          trailing: _viewAllTrailing(
            CrossSearchMode.manga,
            _visibleMangaResults.length,
          ),
        ),
      ),
      MangaResultsSliver(items: unifiedSectionPreview(_visibleMangaResults)),
    ];
  }

  List<Widget> _mangaResultSlivers() {
    if (_mangaLoading && _mangaResultsAll.isEmpty) {
      return const [SliverToBoxAdapter(child: _SearchLoadingState())];
    }
    // Batch 64: the dedicated manga mode renders the
    // zone-faithful list, not the strict section list.
    final visible = _visibleMangaModeResults;
    if (visible.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: GeneralEmptyState(
            icon: AnikumoIcons.menu_book_outlined,
            title: _mangaResultsAll.isEmpty
                ? S.t('没有找到漫画')
                : S.t('找到的漫画都无法观看，已自动隐藏'),
          ),
        ),
        ..._crossSearchFooter(manga: true),
      ];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            S.f('{} 部漫画 · 点封面进入漫画专区', [visible.length]),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: ImmersivePalette.muted),
          ),
        ),
      ),
      MangaResultsSliver(items: visible),
      ..._crossSearchFooter(manga: true),
    ];
  }

  Future<void> _applyFilters(SearchFilterState filters) =>
      _submit(SearchParser.fromFilterState(filters));

  void _loadMoreOnScroll() {
    if (!_scroll.hasClients || _scroll.position.extentAfter > 360) return;
    _loadMore();
  }

  void _loadMore() {
    final query = _submittedQuery;
    if (query != null) _controller.searchBangumi(query);
  }

  Future<void> _showFilters() async {
    _inputFocus.unfocus();
    final result = await showAdaptiveBottomSheet<_SearchFilterResult>(
      immersive: true,
      context: context,
      maxHeightFactor: 0.9,
      builder: (_) => _SearchFilterSheet(
        initialState: SearchParser(_input.text).toFilterState(),
        initialNotShowWatched: _controller.notShowWatchedBangumis,
        initialNotShowAbandoned: _controller.notShowAbandonedBangumis,
      ),
    );
    if (!mounted || result == null) return;
    await _controller.setNotShowWatchedBangumis(result.notShowWatched);
    await _controller.setNotShowAbandonedBangumis(result.notShowAbandoned);
    if (!mounted) return;
    await _applyFilters(result.filterState);
  }

  void _clearSearch() {
    _inputFocus.unfocus();
    _writeInput('');
    _mangaGeneration++;
    setState(() {
      _submittedQuery = null;
      _managingHistory = false;
      _mangaResults = const [];
      _mangaLoading = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Widget _searchField() {
    // B340: explicit immersive colors — Theme.of(context)
    // here is the outer (light) theme, which painted the
    // field/chips near-white on the dark page.
    const colors = ImmersivePalette.soft;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _input,
      builder: (context, value, child) => SearchBar(
        controller: _input,
        focusNode: _inputFocus,
        hintText: S.t('搜索番剧名称'),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(color: ImmersivePalette.ink, fontSize: 16),
        ),
        hintStyle: const WidgetStatePropertyAll(
          TextStyle(color: ImmersivePalette.muted, fontSize: 16),
        ),
        textInputAction: TextInputAction.search,
        constraints: const BoxConstraints(minHeight: 64),
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: const WidgetStatePropertyAll(colors),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 8),
        ),
        leading: IconButton(
          tooltip: S.t('搜索'),
          onPressed: () => _submit(_input.text),
          icon: const Icon(AnikumoIcons.search_rounded),
        ),
        trailing: [
          // Batch 309 (#2): identify an anime from a
          // screenshot; the sheet carries the upload
          // privacy note.
          IconButton(
            tooltip: S.t('以图搜番'),
            onPressed: () => showImageSearchSheet(
              context,
              onSearchTitle: (title) {
                _input.text = title;
                _submit(title);
              },
            ),
            icon: const Icon(AnikumoIcons.photo_library_outlined),
          ),
          // Batch 284 (#19): in-app scanner (mobile only).
          if (_scanAvailable)
            IconButton(
              tooltip: S.t('扫码'),
              onPressed: _openScanner,
              icon: const Icon(AnikumoIcons.scanner),
            ),
          // Batch 284 (#18): voice input, shown only when
          // the recognizer probe said yes.
          if (_voiceAvailable)
            IconButton(
              tooltip: S.t('语音搜索'),
              onPressed: _startVoiceSearch,
              icon: const Icon(Icons.mic_rounded),
            ),
          if (value.text.isNotEmpty || _hasSearched)
            IconButton(
              tooltip: S.t('清空搜索'),
              onPressed: _clearSearch,
              icon: const Icon(AnikumoIcons.close_rounded),
            ),
          if (value.text.trim().isNotEmpty)
            IconButton(
              tooltip: S.t('保存这次搜索'),
              onPressed: () async {
                await SavedSearchStore.add(value.text);
                if (context.mounted) {
                  AnikumoDialog.showToast(message: S.t('已保存到「我保存的搜索」'));
                }
              },
              icon: const Icon(AnikumoIcons.bookmark_add_outlined),
            ),
        ],
        onSubmitted: _submit,
      ),
    );
  }

  /// Batch 110: discovery section label — signature
  /// accent bar + bold title, the same voice as the
  /// result section bars.
  Widget _sectionLabel(String text) {
    // B378: inner Builder context — the State context is
    // above the immersive Theme (light text theme).
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 8),
          child: Row(
            children: [
              const SectionAccentBar(height: 15),
              const SizedBox(width: 8),
              Text(
                text,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: ImmersivePalette.ink,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Batch 15 (G8): saved search keywords, one tap to re-run,
  /// long-press to remove.
  Widget _savedSearchesSection(ThemeData theme) {
    final saved = SavedSearchStore.load();
    if (saved.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionLabel(S.t('我保存的搜索')),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final keyword in saved)
                GestureDetector(
                  onLongPress: () async {
                    await SavedSearchStore.remove(keyword);
                    if (mounted) setState(() {});
                  },
                  child: ActionChip(
                    avatar: const Icon(
                      AnikumoIcons.bookmark_rounded,
                      size: 16,
                      color: ImmersivePalette.accent,
                    ),
                    backgroundColor: ImmersivePalette.soft,
                    labelStyle: const TextStyle(color: ImmersivePalette.ink),
                    label: Text(keyword),
                    onPressed: () {
                      _input.text = keyword;
                      _submit(keyword);
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  /// B362 (#53): suggestion candidates from every zone's
  /// local library plus history and hot terms. All local;
  /// a store that fails to read just contributes nothing.
  List<SuggestionCandidate> _suggestionCandidates() {
    // B375: guest mode gets no personal suggestions at
    // all; locked hidden works' titles never suggest.
    if (PrivacyGate.guestMode) return const [];
    final hidden = PrivacySpace.hiddenChecker();
    // B376: titles of hidden works, used below to also
    // strip matching history / saved / hot keywords —
    // a past search for a hidden title must not
    // resurface as a suggestion.
    final hiddenTitles = <String>{};
    final candidates = <SuggestionCandidate>[
      ...SearchHotTerms.candidates(SearchHotTerms.load()),
      for (final history in _controller.searchHistories)
        SuggestionCandidate(history.keyword, SuggestionZone.history, weight: 5),
      for (final keyword in SavedSearchStore.load())
        SuggestionCandidate(keyword, SuggestionZone.history, weight: 8),
    ];
    try {
      for (final collectible in GStorage.collectibles.values) {
        if (hidden('anime:${collectible.bangumiItem.id}')) {
          hiddenTitles.add(collectible.bangumiItem.nameCn);
          hiddenTitles.add(collectible.bangumiItem.name);
          continue;
        }
        final item = collectible.bangumiItem;
        candidates.add(
          SuggestionCandidate(
            item.nameCn.isNotEmpty ? item.nameCn : item.name,
            SuggestionZone.anime,
          ),
        );
        if (item.name.isNotEmpty && item.name != item.nameCn) {
          candidates.add(SuggestionCandidate(item.name, SuggestionZone.anime));
        }
      }
    } catch (_) {}
    try {
      for (final favorite in MangaLibraryStore.loadFavorites()) {
        if (hidden('manga:${favorite.key}')) {
          hiddenTitles.add(favorite.title);
          continue;
        }
        candidates.add(
          SuggestionCandidate(favorite.title, SuggestionZone.manga),
        );
      }
    } catch (_) {}
    try {
      for (final favorite in NovelLibraryStore.loadFavorites()) {
        if (hidden('novel:${favorite.storageKey}')) {
          hiddenTitles.add(favorite.title);
          continue;
        }
        candidates.add(
          SuggestionCandidate(favorite.title, SuggestionZone.novel),
        );
      }
    } catch (_) {}
    for (final (mediaId, title) in _filmFavoriteTitles) {
      if (hidden('film:$mediaId')) {
        hiddenTitles.add(title);
        continue;
      }
      candidates.add(SuggestionCandidate(title, SuggestionZone.film));
    }
    hiddenTitles.remove('');
    if (hiddenTitles.isNotEmpty) {
      candidates.removeWhere(
        (c) =>
            (c.zone == SuggestionZone.history ||
                c.zone == SuggestionZone.hot) &&
            c.text.trim().length >= 2 &&
            hiddenTitles.any(
              (t) => t.contains(c.text.trim()) || c.text.contains(t),
            ),
      );
    }
    return candidates;
  }

  Widget _header() => Padding(
    key: _searchHeaderKey,
    padding: EdgeInsets.only(top: _hasSearched ? 8 : 24, bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchField(),
        // B362 (#53): live suggestions while typing (and
        // hot/history at rest when the field is focused).
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _input,
          builder: (context, value, child) {
            final text = value.text.trim();
            final show =
                _inputFocus.hasFocus &&
                (text.isEmpty || text != _submittedQuery);
            if (!show) return const SizedBox.shrink();
            return SearchSuggestionsDropdown(
              suggestions: rankSuggestions(text, _suggestionCandidates()),
              onPick: (picked) {
                _writeInput(picked);
                _submit(picked);
              },
            );
          },
        ),
      ],
    ),
  );

  Widget _discovery() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Batch 293 (#13): the scope switch lives at the
        // top of the search page, selectable before
        // submitting; the default stays this zone
        // (anime) so existing habits are untouched.
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 20),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: CrossSearchModeSwitch(
                mode: _searchMode,
                onChanged: _switchMode,
              ),
            ),
          ),
        ),
        // B375: guest mode hides saved / recent searches.
        if (!PrivacyGate.guestMode) _savedSearchesSection(theme),
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            leading: const Icon(AnikumoIcons.tune_rounded),
            title: Text(S.t('按条件查找')),
            subtitle: Text(S.t('题材、放送时间与评分')),
            trailing: const Icon(AnikumoIcons.chevron_right_rounded),
            onTap: _showFilters,
          ),
        ),
        const SizedBox(height: 28),
        Observer(
          builder: (_) {
            final histories = PrivacyGate.guestMode
                ? const []
                : _controller.searchHistories.toList();
            if (histories.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 16, right: 4, bottom: 4),
                  child: Row(
                    children: [
                      const SectionAccentBar(height: 15),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          S.t('最近搜索'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: ImmersivePalette.ink,
                          ),
                        ),
                      ),
                      if (_managingHistory)
                        TextButton(
                          onPressed: () async {
                            await _controller.clearSearchHistory();
                            if (mounted) {
                              setState(() => _managingHistory = false);
                            }
                          },
                          child: Text(S.t('清空')),
                        ),
                      TextButton(
                        onPressed: () => setState(
                          () => _managingHistory = !_managingHistory,
                        ),
                        child: Text(_managingHistory ? S.t('完成') : S.t('管理')),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final history in histories.take(10))
                        InputChip(
                          avatar: const Icon(
                            AnikumoIcons.history_rounded,
                            size: 16,
                            color: ImmersivePalette.accent,
                          ),
                          label: Text(
                            _readableQuery(history.keyword),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          shape: const StadiumBorder(),
                          side: const BorderSide(color: Color(0xFF2C2C36)),
                          backgroundColor: ImmersivePalette.soft,
                          labelStyle: const TextStyle(
                            color: ImmersivePalette.ink,
                          ),
                          onPressed: () => _submit(history.keyword),
                          onDeleted: _managingHistory
                              ? () => _controller.deleteSearchHistory(history)
                              : null,
                          deleteButtonTooltipMessage: S.t('删除'),
                          deleteIcon: const Icon(
                            AnikumoIcons.close_rounded,
                            size: 16,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  List<Widget> _resultSlivers(double width) {
    final allItems = _controller.bangumiList.toList();
    final watched = _controller.notShowWatchedBangumis
        ? _controller.loadWatchedBangumiIds()
        : <int>{};
    final abandoned = _controller.notShowAbandonedBangumis
        ? _controller.loadAbandonedBangumiIds()
        : <int>{};
    final items = allItems
        .where(
          (item) => !watched.contains(item.id) && !abandoned.contains(item.id),
        )
        .toList();
    final busy = _controller.isLoading;
    final failed = _controller.isTimeOut || _controller.isSearchError;
    final submitted = SearchParser(_submittedQuery!).toFilterState();
    final summary = _filterSummary(submitted);

    final modeSwitchSliver = SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16),
        child: Align(
          alignment: Alignment.centerLeft,
          // Batch 231: five modes — scroll on narrow
          // screens rather than overflow.
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: CrossSearchModeSwitch(
              mode: _searchMode,
              onChanged: _switchMode,
            ),
          ),
        ),
      ),
    );
    if (_searchMode == CrossSearchMode.manga) {
      return [modeSwitchSliver, ..._mangaResultSlivers()];
    }
    if (_searchMode == CrossSearchMode.novel) {
      return [modeSwitchSliver, ..._novelResultSlivers()];
    }
    if (_searchMode == CrossSearchMode.film) {
      return [modeSwitchSliver, ..._filmResultSlivers()];
    }

    final animeSlivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      // Batch 293 (#13): in the grouped view
                      // the anime group carries its zone
                      // label like the other groups.
                      _searchMode == CrossSearchMode.all
                          ? S.t('动漫')
                          : S.t('搜索结果'),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!submitted.isIdSearch)
                    _SearchSortMenu(
                      value: submitted.sort,
                      onChanged: (sort) =>
                          _applyFilters(submitted.copyWith(sort: sort)),
                    ),
                  IconButton(
                    tooltip: S.t('筛选番剧'),
                    onPressed: _showFilters,
                    icon: Badge(
                      backgroundColor: ImmersivePalette.accent,
                      isLabelVisible:
                          submitted.hasAdvancedFilters ||
                          _controller.notShowWatchedBangumis ||
                          _controller.notShowAbandonedBangumis,
                      smallSize: 6,
                      child: const Icon(AnikumoIcons.tune_rounded),
                    ),
                  ),
                ],
              ),
              Text(
                busy
                    ? S.t('正在搜索…')
                    : items.length < allItems.length
                    ? S.f('{} 部番剧 · 隐藏 {} 部', [
                        items.length,
                        allItems.length - items.length,
                      ])
                    : S.f('{} 部番剧', [items.length]),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: ImmersivePalette.muted),
              ),
              if (summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: ImmersivePalette.muted,
                  ),
                ),
              ],
              if (_controller.fallbackKeywordUsed.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  S.f('原关键词无结果，已改用「{}」搜索', [_controller.fallbackKeywordUsed]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: ImmersivePalette.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      if (busy && allItems.isEmpty)
        const SliverToBoxAdapter(child: _SearchLoadingState())
      else if (allItems.isEmpty)
        SliverToBoxAdapter(
          child: _controller.isSearchError
              ? GeneralEmptyState(
                  icon: AnikumoIcons.cloud_off_rounded,
                  title: S.t('网络开小差了，搜索没能完成'),
                  actions: [
                    StateActionButton.tonal(
                      onPressed: () => _searchMode == CrossSearchMode.all
                          ? _retrySection(CrossSearchMode.anime)
                          : _submit(_submittedQuery!),
                      icon: AnikumoIcons.refresh_rounded,
                      text: S.t('重试'),
                    ),
                  ],
                )
              : GeneralEmptyState(
                  icon: AnikumoIcons.search_off_rounded,
                  title: S.t('没有找到番剧'),
                ),
        )
      else if (items.isEmpty)
        SliverToBoxAdapter(
          child: GeneralEmptyState(
            icon: AnikumoIcons.filter_alt_off_rounded,
            title: S.t('这些番剧被筛选隐藏了'),
            actions: [
              StateActionButton.tonal(
                onPressed: () async {
                  await _controller.setNotShowWatchedBangumis(false);
                  await _controller.setNotShowAbandonedBangumis(false);
                },
                icon: AnikumoIcons.visibility_outlined,
                text: S.t('显示全部'),
              ),
            ],
          ),
        )
      else
        _SearchResultGrid(
          // Batch 293 (#13): grouped view previews the
          // first page of anime results; the dedicated
          // anime mode keeps the full paged grid.
          items: _searchMode == CrossSearchMode.all
              ? unifiedSectionPreview(items)
              : items,
          width: width,
          showRating: GStorage.getSetting(SettingsKeys.showRating),
        ),
      if (_searchMode == CrossSearchMode.all)
        // Batch 293 (#13): the anime group's 查看全部 —
        // offered when the preview is capped or more
        // pages exist server-side.
        if (!busy &&
            unifiedSectionHasMore(
              items.length,
              hasMoreRemote: _controller.hasMoreSearchResults,
            ))
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _viewAll(CrossSearchMode.anime),
                  icon: const Icon(
                    AnikumoIcons.chevron_right_rounded,
                    size: 18,
                  ),
                  iconAlignment: IconAlignment.end,
                  label: Text(S.t('查看全部')),
                ),
              ),
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox.shrink())
      else if (allItems.isNotEmpty || !failed)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: busy
                  ? (allItems.isEmpty
                        ? const SizedBox.shrink()
                        : const LoadingIndicator(size: 32))
                  : _controller.hasMoreSearchResults
                  ? TextButton.icon(
                      onPressed: _loadMore,
                      icon: const Icon(AnikumoIcons.expand_more_rounded),
                      label: Text(S.t('加载更多')),
                    )
                  : Text(
                      S.t('已经看到全部结果'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: ImmersivePalette.muted,
                      ),
                    ),
            ),
          ),
        ),
    ];

    if (_searchMode == CrossSearchMode.all) {
      // Batch 293 (#13): groups are independent — anime
      // finding nothing (and not still loading/failing)
      // hides only the anime group; manga/novel/film
      // groups render regardless. The previous shape
      // returned the manga group alone here and silently
      // dropped novel and film results.
      final animeStatus = unifiedSectionStatus(
        loading: busy,
        failed: failed,
        count: allItems.length,
      );
      // B357 (#36): zone groups follow the user's search
      // weights; equal weights keep the historical order.
      final sectionSlivers = <CrossSearchMode, List<Widget>>{
        CrossSearchMode.anime: animeStatus == UnifiedSectionStatus.empty
            ? const []
            : animeSlivers,
        CrossSearchMode.manga: _mangaSectionSlivers(),
        CrossSearchMode.novel: _novelSectionSlivers(),
        CrossSearchMode.film: _filmSectionSlivers(),
      };
      return [
        modeSwitchSliver,
        // B386 (#37): same title found in several zones
        // merges into one row naming its zones.
        SliverToBoxAdapter(child: _mergedTitlesStrip(allItems)),
        for (final mode in SearchZoneWeights.orderedSections(
          SearchZoneWeights.load(),
        ))
          ...?sectionSlivers[mode],
      ];
    }
    return [modeSwitchSliver, ...animeSlivers];
  }

  @override
  Widget build(BuildContext context) {
    // Batch 293 (#13): scheme-1 immersive dark treatment,
    // scoped to the search page like home/detail/my.
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: SysAppBar(
          backgroundColor: Colors.transparent,
          title: Text(S.t('番剧搜索')),
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final horizontal = constraints.maxWidth >= 700 ? 32.0 : 20.0;
              final width = math.min(
                _hasSearched ? 1120.0 : 760.0,
                constraints.maxWidth - horizontal * 2,
              );
              final inset = (constraints.maxWidth - width) / 2;
              final pinSearch =
                  _hasSearched &&
                  constraints.maxHeight >= 420 &&
                  MediaQuery.textScalerOf(context).scale(16) <= 24;
              Widget scrollView(List<Widget> slivers) => CustomScrollView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
                    sliver: SliverMainAxisGroup(slivers: slivers),
                  ),
                ],
              );
              return Column(
                children: [
                  if (pinSearch)
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: inset),
                      child: _header(),
                    ),
                  Expanded(
                    child: _hasSearched
                        ? AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            switchInCurve: Curves.easeOut,
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, 0.015),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: KeyedSubtree(
                              key: ValueKey('$_searchMode|$_submittedQuery'),
                              child: Observer(
                                builder: (_) => scrollView([
                                  if (!pinSearch)
                                    SliverToBoxAdapter(child: _header()),
                                  ..._resultSlivers(width),
                                ]),
                              ),
                            ),
                          )
                        : scrollView([
                            SliverToBoxAdapter(child: _header()),
                            SliverToBoxAdapter(child: _discovery()),
                          ]),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Batch 284 (#18): the voice-input sheet. Starts the
/// recognizer on open, shows the live transcript, and
/// pops with the final utterance; closing it any other
/// way (or an empty final) pops with null and nothing is
/// searched.
class _VoiceListenSheet extends StatefulWidget {
  const _VoiceListenSheet();

  @override
  State<_VoiceListenSheet> createState() => _VoiceListenSheetState();
}

class _VoiceListenSheetState extends State<_VoiceListenSheet> {
  final VoiceSearchService _service = VoiceSearchService.instance;
  String _liveText = '';
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _service.onListeningDone = _handleDone;
    unawaited(
      _service.startListening(
        onResult: (words, isFinal) {
          if (!mounted || _finished) return;
          if (isFinal) {
            _finish(words.trim());
          } else {
            setState(() => _liveText = words);
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    if (_service.onListeningDone == _handleDone) {
      _service.onListeningDone = null;
    }
    unawaited(_service.cancelListening());
    super.dispose();
  }

  void _handleDone() {
    if (!mounted || _finished) return;
    // The recognizer stopped on its own: keep whatever
    // partial transcript we have, like a final result.
    _finish(_liveText.trim());
  }

  void _finish(String text) {
    if (_finished) return;
    _finished = true;
    unawaited(_service.stopListening());
    if (mounted) Navigator.of(context).pop(text.isEmpty ? null : text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mic_rounded, size: 44, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(S.t('正在聆听，说出想搜的作品名'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
            Text(
              _liveText.isEmpty ? S.t('聆听中…') : _liveText,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: _liveText.isEmpty
                    ? theme.colorScheme.outline
                    : theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: () {
                    // Mark finished first: a final result
                    // landing in the same frame must not
                    // pop a second time (it would pop the
                    // search page underneath).
                    _finished = true;
                    unawaited(_service.cancelListening());
                    Navigator.of(context).pop();
                  },
                  child: Text(S.t('取消')),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: () => _finish(_liveText.trim()),
                  child: Text(S.t('完成')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
