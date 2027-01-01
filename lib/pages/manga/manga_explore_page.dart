import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/bean/theme/violet_glass.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/pages/manga/manga_verification_page.dart';
import 'package:anikumo/pages/manga/manga_loading_widgets.dart';
import 'package:anikumo/pages/manga/manga_widgets.dart';
import 'package:anikumo/pages/manga/manga_categories_page.dart' show MangaCategoryArgs;
import 'package:anikumo/services/gap29/gap29_system.dart';
import 'package:anikumo/services/manga/js/js_manga_source.dart';
import 'package:anikumo/services/manga/manga_api.dart';
import 'package:anikumo/services/manga/manga_category_utils.dart';
import 'package:anikumo/services/manga/manga_perf_utils.dart';
import 'package:anikumo/services/manga/manga_image_pipeline.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:anikumo/services/manga/manga_search_utils.dart';
import 'package:anikumo/services/manga/manga_source.dart';
import 'package:anikumo/services/manga/manga_sources.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/utils/error_message.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// 探索 tab — browse manga catalogues. Batch 37: this used
/// to follow ONLY the active source (behind a hardcoded
/// "MangaDex" label, which confused everyone). Now every
/// installed source gets a chip and the grid switches freely
/// between them; the selection is local to this tab and does
/// not change the zone's active source.
class MangaExploreTab extends StatefulWidget {
  const MangaExploreTab({super.key});

  @override
  State<MangaExploreTab> createState() => _MangaExploreTabState();
}

class _MangaExploreTabState extends State<MangaExploreTab> {
  String? _sourceId;

  /// Batch 47: sources whose grid failed in this session
  /// sink to the end of the chip row, badged 不可用, until
  /// one of their loads succeeds again — the fold-away the
  /// novel home got in batch 46, in chip form.
  final Set<String> _failedIds = {};

  // B417: category chips for the selected source — 全部
  // browse had no category entry at all.
  List<MangaTag> _tags = const [];
  String _tagsForId = '';

  void _loadTags(MangaSource source) {
    if (_tagsForId == source.id) return;
    _tagsForId = source.id;
    source.tags().timeout(const Duration(seconds: 20)).then((tags) {
      if (mounted && _tagsForId == source.id) {
        setState(() => _tags = tags);
      }
    }).catchError((_) {});
  }

  void _onGridAvailability(String sourceId, bool ok) {
    if (ok) {
      if (_failedIds.remove(sourceId) && mounted) setState(() {});
    } else {
      if (_failedIds.add(sourceId) && mounted) setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _sourceId = MangaSources.activeOrNull()?.id ?? '';
    MangaSources.revision.addListener(_onRevision);
  }

  @override
  void dispose() {
    MangaSources.revision.removeListener(_onRevision);
    super.dispose();
  }

  void _onRevision() {
    if (!mounted) return;
    // Keep the local selection while it still exists; the
    // grid itself does not reload on global source changes.
    final all = MangaSources.all();
    if (!all.any((s) => s.id == _sourceId)) {
      setState(() => _sourceId = MangaSources.activeOrNull()?.id ?? '');
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Batch 59: with no imported sources there is nothing
    // to explore — show the import prompt instead of
    // dereferencing an active source that does not exist.
    if (MangaSources.all().isEmpty) {
      return SafeArea(
        bottom: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  AnikumoIcons.extension_off_rounded,
                  size: 44,
                  color: theme.colorScheme.outline,
                ),
                const SizedBox(height: 14),
                Text(
                  S.t('还没有漫画源'),
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  S.t('用你自己的 URL 链接导入 JS 源后即可探索。'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => context.pushNamed('/manga/sources'),
                  icon: const Icon(AnikumoIcons.add_link_rounded, size: 18),
                  label: Text(S.t('去导入漫画源')),
                ),
              ],
            ),
          ),
        ),
      );
    }
    // Batch 47: pinned first, failed sources last.
    final pinnedFirst = MangaSources.sortForDisplay(MangaSources.all());
    final all = [
      for (final s in pinnedFirst)
        if (!_failedIds.contains(s.id)) s,
      for (final s in pinnedFirst)
        if (_failedIds.contains(s.id)) s,
    ];
    final activeId = MangaSources.activeOrNull()?.id ?? '';
    final selected = all.firstWhere(
      (s) => s.id == _sourceId,
      orElse: () => MangaSources.active(),
    );
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 24,
                  decoration: BoxDecoration(
                    gradient: VioletGlass.gradient,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  S.t('探索'),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView.separated(
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: all.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final source = all[index];
                final isSelected = source.id == selected.id;
                final failed = _failedIds.contains(source.id);
                return ChoiceChip(
                  avatar: failed
                      ? Icon(
                          AnikumoIcons.cloud_off,
                          size: 14,
                          color: theme.colorScheme.error,
                        )
                      : null,
                  label: Text(
                    failed
                        ? S.f('{} · 不可用', [source.name])
                        : source.id == activeId
                            ? S.f('{} · 当前源', [source.name])
                            : source.name,
                  ),
                  selected: isSelected,
                  onSelected: (_) =>
                      setState(() => _sourceId = source.id),
                );
              },
            ),
          ),
          Builder(builder: (context) {
            _loadTags(selected);
            if (_tags.isEmpty) return const SizedBox.shrink();
            return SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(S.t('全部')),
                      selected: true,
                      onSelected: (_) {},
                    ),
                  ),
                  for (final tag in _tags.take(60))
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        label: Text(tag.name),
                        onPressed: () => context.pushNamed(
                          '/manga/category',
                          arguments:
                              MangaCategoryArgs(source: selected, tag: tag),
                        ),
                      ),
                    ),
                ],
              ),
            );
          }),
          Expanded(
            child: MangaSourceGrid(
              key: ValueKey('explore-${selected.id}'),
              source: selected,
              onAvailability: _onGridAvailability,
            ),
          ),
        ],
      ),
    );
  }
}

/// The full-catalogue page for ONE source — where the home
/// sections' 「更多」 lands. Same paged grid as the explore
/// tab, bound to a fixed source.
class MangaSourcePage extends StatelessWidget {
  const MangaSourcePage({super.key, required this.sourceId});

  final String sourceId;

  @override
  Widget build(BuildContext context) {
    final source = MangaSources.byId(sourceId);
    if (source == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(S.t('这个源已经不存在了'))),
      );
    }
    final isActive = MangaSources.activeOrNull()?.id == source.id;
    return Scaffold(
      appBar: AppBar(
        title: Text(source.name),
        actions: [
          if (!isActive)
            TextButton(
              onPressed: () => MangaSources.setActive(source.id),
              child: Text(S.t('切换到此源')),
            ),
        ],
      ),
      body: MangaSourceGrid(source: source),
    );
  }
}

/// Paged popular grid for one source: disk snapshot first,
/// then network; failures surface the real reason with a
/// retry when the grid is empty (batch 27's rule, kept).
class MangaSourceGrid extends StatefulWidget {
  const MangaSourceGrid({super.key, required this.source, this.onAvailability});

  final MangaSource source;

  /// Batch 47: reports the first load's verdict (false =
  /// failed with nothing to show) so the explore tab can
  /// sink a dead source's chip to the end of the row.
  final void Function(String sourceId, bool ok)? onAvailability;

  @override
  State<MangaSourceGrid> createState() => _MangaSourceGridState();
}

class _MangaSourceGridState extends State<MangaSourceGrid> {
  static const _pageSize = 24;
  final List<MangaItem> _items = [];
  final ScrollController _scrollController = ScrollController();
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  // Batch 188: two consecutive dud pages end the list,
  // not one (see MangaEndOfList).
  final _endOfList = MangaEndOfList();
  bool _loadMoreFailed = false;
  String? _errorText;

  /// Batch 198: the raw first-page error, kept alongside its
  /// friendly text so the empty state can offer the
  /// verification flow when the failure was a wall.
  Object? _lastLoadError;

  String? get _verificationUrl {
    if (!MangaVerification.isVerificationError(_lastLoadError)) return null;
    final source = widget.source;
    if (source is JsBackedMangaSource) {
      final url = source.declaredUrl;
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  /// Batch 90: the next page to fetch, tracked explicitly.
  /// Deriving it from the item count broke whenever a
  /// source's own page size differed from ours (a 20-per-page
  /// source landed back on page 1 and repeated itself).
  int _nextPage = 2;

  // Batch 348a: refresh/load-more race guard (see _loadMore).
  int _loadGen = 0;
  final Set<String> _warmedCovers = {};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    final snap = MangaApi.popularSnapshot(
      widget.source,
      limit: _pageSize,
    );
    if (snap != null) {
      // Batch 90: even the instant snapshot paint is
      // shuffled — every entry into explore looks fresh.
      _items.addAll(shuffledMangaItems(snap.items));
      _loading = false;
    }
    _loadFirst();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  /// Batch 90: approaching the bottom loads the next page
  /// automatically — no manual 「加载更多」 tap.
  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 800) {
      _loadMore();
    }
  }

  Future<void> _loadFirst({bool fresh = false}) async {
    final gen = ++_loadGen;
    // Batch 198: MangaKit sources stream explore sections —
    // paint each section as it lands instead of holding the
    // whole grid on a skeleton until the slowest section
    // returns. When anything streamed, the final list merges
    // in section order (no shuffle jump at the end).
    var streamed = false;
    try {
      final items = await MangaApi.fetchPopularFor(
        widget.source,
        limit: _pageSize,
        fresh: fresh,
        onSectionItems: (sectionItems) {
          if (!mounted || gen != _loadGen) return;
          setState(() {
            // First streamed section replaces whatever a
            // previous load left on screen.
            if (!streamed) _items.clear();
            streamed = true;
            final known = _items.map((e) => e.storageKey).toSet();
            _items.addAll([
              for (final item in sectionItems)
                if (known.add(item.storageKey)) item,
            ]);
            _loading = false;
          });
        },
      );
      if (!mounted || gen != _loadGen) return;
      setState(() {
        // Batch 90: shuffled on entry and on every manual
        // refresh — the catalogue order is the site's, the
        // discovery order is ours.
        if (streamed) {
          final known = _items.map((e) => e.storageKey).toSet();
          _items.addAll([
            for (final item in items)
              if (known.add(item.storageKey)) item,
          ]);
        } else {
          _items
            ..clear()
            ..addAll(shuffledMangaItems(items));
        }
        _loading = false;
        _errorText = null;
        _lastLoadError = null;
        _nextPage = 2;
        _endOfList.reset();
        _loadMoreFailed = false;
        // Only an EMPTY first page proves there is nothing
        // more; a short page is just the source's page size.
        _hasMore = items.isNotEmpty;
      });
      widget.onAvailability?.call(widget.source.id, true);
      _prefetchCovers();
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
        _lastLoadError = e;
        if (_items.isEmpty) _errorText = friendlyError(e);
      });
      if (_items.isEmpty) {
        widget.onAvailability?.call(widget.source.id, false);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    // Batch 348a: a refresh during this fetch reset _nextPage to
    // 2; appending the stale page and incrementing skipped page 2
    // of the refreshed list. Discard pages from before a refresh.
    final gen = _loadGen;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    try {
      final items = await MangaApi.fetchPopularFor(
        widget.source,
        limit: _pageSize,
        page: _nextPage,
      );
      if (!mounted || gen != _loadGen) return;
      final additions = mergeMangaPageAdditions(_items, items);
      _prefetchCovers(additions);
      setState(() {
        _items.addAll(shuffledMangaItems(additions));
        _hasMore = _endOfList.record(addedNew: additions.isNotEmpty);
        _nextPage++;
      });
    } catch (_) {
      // Keep what's on screen; the footer offers the retry
      // and scrolling away/back re-triggers the auto-load.
      if (mounted) setState(() => _loadMoreFailed = true);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// B410: warm the next screenful of covers (bytes +
  /// decode at grid width) while the user reads the
  /// current one, so scrolling lands on painted covers.
  void _prefetchCovers([List<MangaItem>? from]) {
    if (!mounted) return;
    final urls = mangaCoverPrefetchUrls(
      (from ?? _items).map((e) => e.coverUrl),
      alreadyWarmed: _warmedCovers,
      limit: 12,
    );
    _warmedCovers.addAll(urls);
    if (_warmedCovers.length > 400) {
      _warmedCovers.removeAll(_warmedCovers.take(200).toList());
    }
    for (final url in urls) {
      precacheImage(
        CachedNetworkImageProvider(
          url,
          cacheManager: mangaCoverCacheManager,
          maxWidth: 360,
        ),
        context,
      ).ignore();
    }
  }

  bool get _footerVisible =>
      _hasMore ||
      _loadingMore ||
      _loadMoreFailed ||
      _items.length >= _pageSize;

  Widget _footer(ThemeData theme) => MangaListFooter(
        loadingMore: _loadingMore,
        loadMoreFailed: _loadMoreFailed,
        hasMore: _hasMore,
        count: _items.length,
        onRetry: _loadMore,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // B414: tablet/foldable breakpoints widen the grid
    // beyond the phone column setting on large screens.
    final settingColumns = GStorage.getSetting(SettingsKeys.mangaGridColumns);
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 600
        ? tabletLayout(width).columns.clamp(settingColumns, 8)
        : settingColumns;
    if (_loading) {
      return MangaSkeletonGrid(
        columns: columns,
        stage: MangaLoadStage.connect,
        sourceName: widget.source.name,
        onCancel: () => setState(() {
          _loadGen++;
          _loading = false;
          if (_items.isEmpty) _errorText = S.t('已取消加载');
        }),
      );
    }
    if (_items.isEmpty) {
      // Batch 97: the empty/failed state joins the refresh
      // system too — it used to be the one part of this page
      // a pull could not reach (no scrollable at all), and
      // its retry button did not bypass the TTL memo.
      return LayoutBuilder(
        builder: (context, constraints) => RefreshIndicator(
          onRefresh: () => _loadFirst(fresh: true),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: SizedBox(
              height: constraints.maxHeight,
              child: GeneralEmptyState(
                icon: AnikumoIcons.cloud_off_rounded,
                title: _errorText != null ? S.t('加载失败') : S.t('这个源暂时没有内容'),
                actions: [
                  if (_errorText != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(32, 0, 32, 4),
                      child: Text(
                        _errorText!,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  if (_verificationUrl != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: MangaVerificationButton(
                        url: _verificationUrl!,
                        onSolved: () => _loadFirst(fresh: true),
                      ),
                    ),
                  FilledButton.tonal(
                    onPressed: () {
                      setState(() {
                        _loading = true;
                        _errorText = null;
                      });
                      _loadFirst(fresh: true);
                    },
                    child: Text(S.t('重试')),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return RefreshIndicator(
      // Batch 90: a manual refresh bypasses the TTL memo,
      // so it is a real refresh (and reshuffles on arrival).
      onRefresh: () => _loadFirst(fresh: true),
      child: GridView.builder(
        controller: _scrollController,
        // Batch 97: with fewer items than a screenful the
        // grid is not scrollable under the default physics,
        // and the pull gesture silently does nothing — one
        // of the "部分不刷新" cases.
        physics: const AlwaysScrollableScrollPhysics(),
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
        padding: const EdgeInsets.fromLTRB(
          StyleString.pagePadding,
          8,
          StyleString.pagePadding,
          StyleString.sectionSpace,
        ),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 14,
          crossAxisSpacing: 12,
          childAspectRatio: 0.52,
        ),
        itemCount: _items.length + (_footerVisible ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == _items.length) {
            return Center(child: _footer(theme));
          }
          final item = _items[index];
          return MangaRailCard(
            // B409 perf: stable identity so scrolling /
            // pagination reuses card elements (and their
            // decoded covers) instead of rebuilding.
            key: ValueKey(item.storageKey),
            item: item,
            width: double.infinity,
            onTap: () => context.pushNamed(
              '/manga/detail',
              arguments: item,
            ),
          );
        },
      ),
    );
  }
}
