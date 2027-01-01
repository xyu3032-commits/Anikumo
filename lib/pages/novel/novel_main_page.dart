import 'novel_fonts_page.dart';
import 'novel_highlights_page.dart';
import 'novel_vocabulary_page.dart';
import 'novel_purification_page.dart';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:flutter/material.dart';
import 'package:anikumo/navigation.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:anikumo/utils/error_message.dart';
import 'package:anikumo/services/ui/capsule_dock.dart';
import 'package:anikumo/bean/widget/zone_switcher.dart';
import 'package:anikumo/pages/profile/user_center.dart';
import 'package:anikumo/pages/settings/language_setting_tile.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/bean/widget/violet_components.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';

import '../../models/novel_item.dart';
import 'novel_cabinets_page.dart';
import '../../services/novel/novel_features.dart';
import '../../services/novel/novel_auto_update.dart';
import '../../services/novel/novel_reader_layout.dart';
import '../../services/novel/novel_reader_themes.dart';
import '../../services/novel/novel_library.dart';
import '../../services/novel/moyuan_host.dart';
import '../../services/novel/novel_source.dart';
import '../../services/novel/novel_sources.dart';
import '../../services/privacy/app_lock.dart';
import '../../services/privacy/privacy_space.dart';
import '../../services/ui/app_extras.dart';
import 'package:anikumo/bean/theme/violet_glass.dart';
import '../../services/storage/storage.dart';
import '../../services/reader_chrome_prefs.dart';
import 'novel_explore_tab.dart';
import 'novel_sources_tab.dart';
import 'novel_title_import_sheet.dart';
import 'novel_widgets.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/utils/title_text.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/pages/popular/immersive_home_widgets.dart';

/// The 小说专区 shell: five tabs over a cross-fading stack
/// (same construction as the manga zone — lazy mount, no
/// TickerMode, state and scroll survive switches).
class NovelMainPage extends StatefulWidget {
  const NovelMainPage({super.key});

  @override
  State<NovelMainPage> createState() => _NovelMainPageState();
}

class _NovelMainPageState extends State<NovelMainPage> with RouteAware {
  @override
  void initState() {
    super.initState();
    // Batch 192: warm the novel engine shortly after the
    // zone's first frame settles — the first search used
    // to pay the whole engine startup on the tap itself.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Batch 235 （追书自动更新 pack): zone-entry trigger,
      // throttled inside.
      NovelAutoUpdate.maybeCheck();
      Future<void>.delayed(const Duration(milliseconds: 400), () async {
        try {
          await MoyuanHost.instance.ensureStarted();
          await MoyuanHost.instance.syncSourcesIfChanged();
        } catch (_) {
          // Warm-up is best-effort; real calls retry.
        }
      });
    });
  }

  // B379 （中）: returning from a detail / reader route
  // rebuilds the shell so the home tab re-reads the
  // continue-reading progress it loads in build.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void>) {
      rootRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPopNext() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    rootRouteObserver.unsubscribe(this);
    super.dispose();
  }

  int _index = 0;
  final Set<int> _visited = {0};

  late final _tabs = const [
    NovelHomeTab(),
    NovelFavoritesTab(),
    // Batch 124: the cabinets tab, mirroring the manga zone.
    NovelCabinetsTab(),
    NovelExploreTab(),
    NovelSourcesTab(),
    NovelSettingsTab(),
  ];

  @override
  Widget build(BuildContext context) {
    // Batch 302: same immersive poster-flow treatment
    // as the anime zone.
    return PopScope(
      // B348b: back on a non-home tab returns to the zone
      // home first (like the anime shell); only home exits
      // the zone. Before, one back press left the zone.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          setState(() {
            _index = 0;
            _visited.add(0);
          });
        }
      },
      child: Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        // Batch 309: long-press draggable capsule dock,
        // shared with the other zone shells.
        child: CapsuleDockHost(
          items: [
            CapsuleDockItem(
              label: '首页',
              icon: (sel) => Icon(
                sel ? AnikumoIcons.home : AnikumoIcons.home_outlined,
                size: 20,
                color: sel
                    ? ImmersivePalette.accent
                    : Colors.white.withValues(alpha: 0.62),
              ),
            ),
            CapsuleDockItem(
              label: '收藏',
              icon: (sel) => Icon(
                sel ? AnikumoIcons.bookmark : AnikumoIcons.bookmark_outline,
                size: 20,
                color: sel
                    ? ImmersivePalette.accent
                    : Colors.white.withValues(alpha: 0.62),
              ),
            ),
            CapsuleDockItem(
              label: '书柜',
              icon: (sel) => Icon(
                sel
                    ? AnikumoIcons.auto_stories
                    : AnikumoIcons.auto_stories_outlined,
                size: 20,
                color: sel
                    ? ImmersivePalette.accent
                    : Colors.white.withValues(alpha: 0.62),
              ),
            ),
            CapsuleDockItem(
              label: '探索',
              icon: (sel) => Icon(
                sel ? AnikumoIcons.explore : AnikumoIcons.explore_outlined,
                size: 20,
                color: sel
                    ? ImmersivePalette.accent
                    : Colors.white.withValues(alpha: 0.62),
              ),
            ),
            CapsuleDockItem(
              label: '书源',
              icon: (sel) => Icon(
                sel
                    ? AnikumoIcons.library_books
                    : AnikumoIcons.library_books_outlined,
                size: 20,
                color: sel
                    ? ImmersivePalette.accent
                    : Colors.white.withValues(alpha: 0.62),
              ),
            ),
            CapsuleDockItem(
              label: '设置',
              icon: (sel) => Icon(
                sel ? AnikumoIcons.settings : AnikumoIcons.settings_outlined,
                size: 20,
                color: sel
                    ? ImmersivePalette.accent
                    : Colors.white.withValues(alpha: 0.62),
              ),
            ),
          ],
          selectedIndex: _index,
          onSelected: (index) {
            HapticFeedback.selectionClick();
            setState(() {
              _index = index;
              _visited.add(index);
            });
          },
          child: Scaffold(
            backgroundColor: ImmersivePalette.background,
            // Batch 260: the user center sits in a fixed
            // app-bar strip — the same always-fixed masthead
            // arrangement as the anime/film zones. Two floating
            // placements (stack overlay, then the FAB slot)
            // both read as "following the scroll" on device;
            // an app bar cannot move, by construction.
            appBar: AppBar(
              toolbarHeight: 46,
              elevation: 0,
              scrolledUnderElevation: 0,
              automaticallyImplyLeading: false,
              actions: const [UserCenterAvatarButton(), SizedBox(width: 6)],
            ),
            body: Stack(
              children: [
                for (var i = 0; i < _tabs.length; i++)
                  if (!_visited.contains(i))
                    const SizedBox.shrink()
                  else
                    IgnorePointer(
                      ignoring: i != _index,
                      child: Opacity(
                        opacity: i == _index ? 1 : 0,
                        // Batch 49 (was 32): the tab switch used to
                        // fade this cached layer over 220ms; on the
                        // user's device the full-screen blend still
                        // read as a hitch, so switching is instant
                        // now. The RepaintBoundary stays.
                        child: RepaintBoundary(child: _tabs[i]),
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Home: continue reading, favorites, and one explore
/// section per source that declares categories.
class NovelHomeTab extends StatefulWidget {
  const NovelHomeTab({super.key});

  @override
  State<NovelHomeTab> createState() => _NovelHomeTabState();
}

class _NovelHomeTabState extends State<NovelHomeTab> {
  @override
  void initState() {
    super.initState();
    NovelSources.revision.addListener(_onRevision);
    PrivacySpace.revision.addListener(_onRevision);
    PrivacyGate.guestRevision.addListener(_onRevision);
  }

  @override
  void dispose() {
    NovelSources.revision.removeListener(_onRevision);
    PrivacySpace.revision.removeListener(_onRevision);
    PrivacyGate.guestRevision.removeListener(_onRevision);
    super.dispose();
  }

  void _onRevision() {
    if (mounted) setState(() {});
  }

  Widget _immersiveHero(
    List<NovelProgress> progress,
    List<NovelItem> favorites,
    bool hasSources,
  ) {
    // Batch 308: prefer an entry with a real poster;
    // poster-less heroes degrade to a compact card.
    final pick = immersiveHeroChoice(
      continueCovers: [for (final e in progress) e.item.coverUrl],
      hotCovers: [for (final item in favorites) item.coverUrl],
    );
    if (pick.continueIndex >= 0) {
      final entry = progress[pick.continueIndex];
      return ImmersiveHero(
        title: cleanTitleText(entry.item.title),
        coverUrl: entry.item.coverUrl,
        kicker: S.t('继续阅读'),
        meta: entry.chapterTitle,
        actionLabel: S.t('继续阅读'),
        onPrimary: () => openNovelDetail(context, entry.item),
        currentZone: AppZone.novel,
      );
    }
    if (pick.hotIndex >= 0) {
      final item = favorites[pick.hotIndex];
      return ImmersiveHero(
        title: cleanTitleText(item.title),
        coverUrl: item.coverUrl,
        kicker: S.t('我的收藏'),
        meta: item.author,
        actionLabel: S.t('开始阅读'),
        onPrimary: () => openNovelDetail(context, item),
        currentZone: AppZone.novel,
      );
    }
    return hasSources ? const _NovelFeaturedBanner() : const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // B375: hero / rails must not surface hidden or
    // guest-hidden novels.
    final hidden = PrivacySpace.hiddenChecker();
    final progress = PrivacyGate.guestMode
        ? const <NovelProgress>[]
        : NovelLibraryStore.loadProgressList()
              .where((e) => !hidden('novel:${e.item.storageKey}'))
              .toList();
    final favorites = PrivacyGate.guestMode
        ? const <NovelItem>[]
        : NovelLibraryStore.loadFavorites()
              .where((n) => !hidden('novel:${n.storageKey}'))
              .toList();
    final sources = NovelSources.all();
    return SafeArea(
      bottom: false,
      child: ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Row(
              children: [
                // Batch 32: an explicit way back to the anime
                // zone (the zones are pushed routes; users
                // asked for a visible exit, not just system
                // back).
                IconButton(
                  tooltip: S.t('返回动漫区'),
                  icon: const Icon(AnikumoIcons.arrow_back_rounded),
                  onPressed: () => context.pop(),
                ),
                // Batch 131: the zone's own title is the
                // switcher entry (with the swap glyph as its
                // affordance), same idea as the anime zone's
                // ANIME mark.
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () =>
                        showZoneSwitcher(context, current: AppZone.novel),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          S.t('小说'),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          AnikumoIcons.unfold_more_rounded,
                          size: 17,
                          color: theme.colorScheme.outline,
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: S.t('搜索小说'),
                  icon: const Icon(AnikumoIcons.search),
                  onPressed: () => context.pushNamed('/novel/search'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: VioletSearchPill(
              hint: S.t('搜索小说'),
              onTap: () => context.pushNamed('/novel/search'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              S.f('当前源 {}', [
                sources.isEmpty ? '—' : NovelSources.active().name,
              ]),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ),
          // Batch 42: the swipeable featured carousel the
          // manga home has had since batch 38 — the novel
          // home gets the same top slot, fed by the active
          // source's first explore category.
          // Batch 302 immersive hero: continue first,
          // else favorites head, else featured banner.
          _immersiveHero(progress, favorites, sources.isNotEmpty),
          if (progress.isNotEmpty) ...[
            NovelSectionHeader(title: S.t('继续阅读')),
            SizedBox(
              height: 218,
              child: ListView.separated(
                scrollCacheExtent: const ScrollCacheExtent.pixels(700),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: progress.length.clamp(0, 12),
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) =>
                    NovelRailCard(item: progress[index].item),
              ),
            ),
          ],
          if (favorites.isNotEmpty) ...[
            NovelSectionHeader(title: S.t('我的收藏')),
            SizedBox(
              height: 218,
              child: ListView.separated(
                scrollCacheExtent: const ScrollCacheExtent.pixels(700),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: favorites.length.clamp(0, 12),
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) =>
                    NovelRailCard(item: favorites[index]),
              ),
            ),
          ],
          // Batch 46: pinned sources first; dead sources'
          // sections hide themselves (see _SourceSection) —
          // counted here for the slim hint below.
          for (final source in NovelSources.sortForDisplay(sources))
            if (source.exploreCategories.isNotEmpty)
              _SourceSection(
                key: ValueKey('novel-section-${source.id}'),
                source: source,
              ),
          // Batch 65: sources without explore categories
          // (search-only sources — common in real bundles)
          // used to be completely ABSENT from the home, so
          // the page looked like it only had the handful of
          // sources that declare explore sections. They get
          // a slim presence row instead: name + a way in.
          for (final source in NovelSources.sortForDisplay(sources))
            if (source.exploreCategories.isEmpty &&
                !NovelSources.isDead(source.id))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
                child: Row(
                  children: [
                    Icon(
                      AnikumoIcons.menu_book_outlined,
                      size: 18,
                      color: theme.colorScheme.outline,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        S.f('{} · 该源没有发现分类，用搜索找书', [source.name]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: () => context.pushNamed(
                        '/novel/source',
                        arguments: source.id,
                      ),
                      child: Text(S.t('进入')),
                    ),
                  ],
                ),
              ),
          if (sources.any((s) => NovelSources.isDead(s.id)))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                S.f('已隐藏 {} 个失效书源（在「书源」页可清理或等待自动恢复）', [
                  sources.where((s) => NovelSources.isDead(s.id)).length,
                ]),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            ),
          // Batch 61: zero sources used to render an endless
          // spinner here (the batch-59 pass fixed the explore
          // tab but missed the home tab — the user's screenshot
          // showed this page spinning forever). Show the import
          // prompt instead, same wording family as explore.
          if (sources.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 56, 24, 32),
              child: GeneralEmptyState(
                icon: AnikumoIcons.menu_book_outlined,
                title: S.t('还没有书源'),
                actions: [
                  Text(
                    S.t(
                      '到下方「书源」页签，用你自己的 URL 链接导入后，'
                      '这里就会有书看了',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One source's explore section on the home tab: category
/// chips + a horizontal rail, loading independently with
/// its own failure state (batch-27 pattern).
/// Batch 52: shared gate for home-section explore loads.
/// With dozens of sources installed, every section that
/// scrolls into the cache extent used to start its fetch at
/// once — a burst of network + JS evaluation + cover
/// decodes that stutters the whole zone while scrolling.
/// At most three section loads run at a time now; the rest
/// queue in build order (roughly scroll order). A section
/// load is also capped at 20s so dead sources cannot hold
/// a gate slot hostage — a timeout is a soft error (retry
/// row), never a dead-source strike.
/// Batch 65: concurrency 3 → 5 and a session cache below —
/// with many sources installed, later sections waited
/// behind two or three 20s timeouts and the home looked
/// stuck on the first three sources.
class _SectionLoadGate {
  _SectionLoadGate._();

  static int _inFlight = 0;
  static final List<Completer<void>> _waiters = [];

  static Future<void> acquire() {
    if (_inFlight < 5) {
      _inFlight++;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _waiters.add(completer);
    return completer.future;
  }

  static void release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    } else if (_inFlight > 0) {
      _inFlight--;
    }
  }
}

/// Batch 65: session cache for home explore fetches. The
/// featured banner and the active source's section used to
/// fetch the SAME first category independently, and every
/// home rebuild re-fetched everything — on slow JS sources
/// the home felt permanently "loading". One in-flight
/// future per (source, category) is shared, and successful
/// results are reused for two minutes. Failures are not
/// cached (the section retry path must really retry).
class _HomeExploreCache {
  _HomeExploreCache._();

  static final Map<String, Future<List<NovelItem>>> _pending = {};
  static final Map<String, (DateTime, List<NovelItem>)> _done = {};

  static Future<List<NovelItem>> fetch(
    NovelSource source,
    NovelExploreCategory category,
  ) {
    final key = '${source.id}|${category.title}|${category.url}';
    final hit = _done[key];
    // Batch 260: the freshness window matches the manga
    // home's SWR (10 min) — at 2 min, ordinary zone
    // round-trips kept expiring it and every re-entry
    // re-fetched every section through the JS engine.
    if (hit != null &&
        DateTime.now().difference(hit.$1) < const Duration(minutes: 10)) {
      return Future.value(hit.$2);
    }
    final running = _pending[key];
    if (running != null) return running;
    // Batch 202: the whenComplete action must NOT be an
    // expression body returning _pending.remove(key) —
    // remove() returns the stored future, which IS the
    // whenComplete result being built here, so the
    // future would await ITSELF and never complete.
    // That self-deadlock wedged every cold home section:
    // the fetch finished and _done was populated, but
    // awaiting callers only ever saw their own 20s
    // timeout, while cache hits (retries) and direct
    // calls (the category page) worked — the user's
    // "must tap 全部 to load" bug.
    final future = source
        .explore(category)
        .then((items) {
          // B376: cap the session cache (expired entries
          // were never dropped, so a long session browsing
          // many sources/categories grew it without bound).
          _done.remove(key);
          _done[key] = (DateTime.now(), items);
          while (_done.length > 64) {
            _done.remove(_done.keys.first);
          }
          return items;
        })
        .whenComplete(() {
          _pending.remove(key);
        });
    _pending[key] = future;
    return future;
  }
}

class _SourceSection extends StatefulWidget {
  const _SourceSection({super.key, required this.source});

  final NovelSource source;

  @override
  State<_SourceSection> createState() => _SourceSectionState();
}

class _SourceSectionState extends State<_SourceSection> {
  int _categoryIndex = 0;

  /// Batch 46: a failed section collapses to one slim row
  /// (name + reason + retry / expand) instead of the tall
  /// header + chips + error block. Expanding restores the
  /// full section so other categories stay reachable.
  bool _userExpanded = false;

  /// Batch 36: category switching used to reload the whole
  /// section on every tap — spinner replaced the rail, no
  /// caching, and a slow earlier load could land after a
  /// later tap and show the wrong category's books. Now:
  /// results are cached per category (switching back is
  /// instant), switching keeps the current rail on screen
  /// while the new category loads (thin progress line), and
  /// completions only touch the visible rail when their
  /// category is still the selected one — taps can fly.
  final Map<int, List<NovelItem>> _cache = {};
  final Map<int, String> _errors = {};
  final Set<int> _inFlight = {};
  List<NovelItem> _items = const [];

  /// Batch 173: fetchable categories only — group header
  /// kinds carry no URL and are skipped on this surface.
  List<NovelExploreCategory> get _itemsOnly => [
    for (final c in widget.source.exploreCategories)
      if (!c.isHeader) c,
  ];

  @override
  void initState() {
    super.initState();
    // Batch 173: script-declared categories resolve
    // asynchronously; restart clean once they land.
    widget.source.ensureExploreKinds();
    NovelSource.kindsRevision.addListener(_onKindsResolved);
    _ensure(0);
  }

  @override
  void dispose() {
    NovelSource.kindsRevision.removeListener(_onKindsResolved);
    super.dispose();
  }

  void _onKindsResolved() {
    if (!mounted || !widget.source.exploreKindsResolved) return;
    _cache.clear();
    _errors.clear();
    _inFlight.clear();
    _items = const [];
    _categoryIndex = 0;
    setState(() {});
    _ensure(0);
  }

  Future<void> _ensure(int index) async {
    if (!widget.source.exploreKindsResolved) return;
    if (_cache.containsKey(index) || _inFlight.contains(index)) {
      return;
    }
    final categories = _itemsOnly;
    if (index < 0 || index >= categories.length) return;
    _inFlight.add(index);
    if (mounted) setState(() {});
    await _SectionLoadGate.acquire();
    try {
      final items = await _HomeExploreCache.fetch(
        widget.source,
        categories[index],
      ).timeout(const Duration(seconds: 20));
      _cache[index] = items;
      _errors.remove(index);
      if (index == _categoryIndex) _items = items;
      // Batch 42: a source that answers again is not dead.
      if (NovelSources.isDead(widget.source.id)) {
        NovelSources.clearDead(widget.source.id);
      }
    } catch (e) {
      _errors[index] = friendlyError(e);
      // Batch 42/46: hard failures (dead domain, site
      // refusal 4xx/5xx, TLS/socket death) are recorded —
      // the sources tab badges the source, the home tab
      // hides it, and auto-delete may remove it after a
      // second strike. Timeouts never mark.
      if (NovelSources.isHardDeadError(e.toString())) {
        NovelSources.recordDead(widget.source.id);
      }
    } finally {
      _SectionLoadGate.release();
      _inFlight.remove(index);
      if (mounted) setState(() {});
    }
  }

  void _select(int index) {
    if (index == _categoryIndex) return;
    setState(() {
      _categoryIndex = index;
      final cached = _cache[index];
      if (cached != null) _items = cached;
    });
    _ensure(index);
  }

  void _retry() {
    _errors.remove(_categoryIndex);
    _cache.remove(_categoryIndex);
    setState(() {});
    _ensure(_categoryIndex);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categories = _itemsOnly;
    final selectedError = _errors[_categoryIndex];
    final loadingSelected = _inFlight.contains(_categoryIndex);
    final selectedLoaded = _cache.containsKey(_categoryIndex);
    // Batch 46: dead sources hide from the home tab
    // entirely (they stay visible, badged, in 书源).
    if (NovelSources.isDead(widget.source.id)) {
      return const SizedBox.shrink();
    }
    // Batch 173: dynamic categories still resolving —
    // a slim loading row instead of fetching the bogus
    // static entry.
    if (!widget.source.exploreKindsResolved) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NovelSectionHeader(title: widget.source.name),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        ],
      );
    }
    // Batch 46: failed with nothing to show -> one slim
    // collapsed row until the user expands it.
    if (selectedError != null && _items.isEmpty && !_userExpanded) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(
          children: [
            Icon(
              AnikumoIcons.cloud_off_outlined,
              size: 18,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(width: 8),
            Text(
              widget.source.name,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                selectedError,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
            TextButton(onPressed: _retry, child: Text(S.t('重试'))),
            IconButton(
              tooltip: S.t('展开'),
              icon: const Icon(AnikumoIcons.expand_more),
              onPressed: () => setState(() => _userExpanded = true),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NovelSectionHeader(
          title: widget.source.name,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => context.pushNamed(
                  '/novel/source',
                  arguments: widget.source.id,
                ),
                child: Text(S.t('更多')),
              ),
              TextButton(
                onPressed: categories.isEmpty
                    ? null
                    : () => context.pushNamed(
                        '/novel/category',
                        arguments: (
                          sourceId: widget.source.id,
                          category:
                              categories[_categoryIndex.clamp(
                                0,
                                categories.length - 1,
                              )],
                        ),
                      ),
                child: Text(S.t('全部')),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollCacheExtent: const ScrollCacheExtent.pixels(700),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: categories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) => ChoiceChip(
              label: Text(categories[index].title),
              selected: index == _categoryIndex,
              onSelected: (_) => _select(index),
            ),
          ),
        ),
        if (loadingSelected)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        const SizedBox(height: 8),
        if (selectedError != null && _items.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    selectedError,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                TextButton(onPressed: _retry, child: Text(S.t('重试'))),
              ],
            ),
          )
        else if (_items.isEmpty && !selectedLoaded)
          const SizedBox(
            height: 120,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_items.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(S.t('这个分类暂时没有内容')),
          )
        else
          SizedBox(
            height: 218,
            child: ListView.separated(
              scrollCacheExtent: const ScrollCacheExtent.pixels(700),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _items.length.clamp(0, 14),
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) =>
                  NovelRailCard(item: _items[index]),
            ),
          ),
        if (selectedError != null && _items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    selectedError,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                TextButton(onPressed: _retry, child: Text(S.t('重试'))),
              ],
            ),
          ),
      ],
    );
  }
}

/// Favorites tab: the bookshelf + reading history.
class NovelFavoritesTab extends StatefulWidget {
  const NovelFavoritesTab({super.key});

  @override
  State<NovelFavoritesTab> createState() => _NovelFavoritesTabState();
}

class _NovelFavoritesTabState extends State<NovelFavoritesTab> {
  @override
  void initState() {
    super.initState();
    PrivacySpace.revision.addListener(_refresh);
    PrivacyGate.guestRevision.addListener(_refresh);
    // B425: favorite toggles in detail must reflect here.
    NovelLibraryStore.revision.addListener(_refresh);
  }

  @override
  void dispose() {
    PrivacySpace.revision.removeListener(_refresh);
    PrivacyGate.guestRevision.removeListener(_refresh);
    NovelLibraryStore.revision.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  /// Batch 98: browsing-history deletion for the novel
  /// zone — per-row delete and clear-all, both confirmed.
  Future<bool> _confirm(String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _deleteHistory(NovelProgress entry) async {
    if (!await _confirm(
      S.t('删除这条记录？'),
      S.f('将移除《{}》的阅读进度，此操作无法撤销。', [entry.item.title]),
    )) {
      return;
    }
    await NovelLibraryStore.removeProgress(entry.item.storageKey);
    if (!mounted) return;
    setState(() {});
    AnikumoDialog.showToast(message: S.t('已删除'));
  }

  Future<void> _clearHistory(int count) async {
    if (!await _confirm(
      S.t('清空全部阅读历史？'),
      S.f('将删除全部 {} 条小说阅读记录，包括隐私空间隐藏的条目，此操作无法撤销。', [count]),
    )) {
      return;
    }
    await NovelLibraryStore.clearProgress();
    if (!mounted) return;
    setState(() {});
    AnikumoDialog.showToast(message: S.t('阅读历史已清空'));
  }

  @override
  Widget build(BuildContext context) {
    // B375: hidden novels out of both shelf and history;
    // guest mode hides the whole tab content.
    if (PrivacyGate.guestMode) {
      return SafeArea(child: Center(child: Text(S.t('访客模式下收藏已隐藏'))));
    }
    final hidden = PrivacySpace.hiddenChecker();
    final favorites = NovelLibraryStore.loadFavorites()
        .where((n) => !hidden('novel:${n.storageKey}'))
        .toList();
    final progress = NovelLibraryStore.loadProgressList()
        .where((e) => !hidden('novel:${e.item.storageKey}'))
        .toList();
    return SafeArea(
      bottom: false,
      child: ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // Batch 235 （追书自动更新 pack): pending update
          // notices above the shelf.
          StatefulBuilder(
            builder: (context, setLocal) {
              final pending = NovelAutoUpdate.pendingUpdates();
              if (pending.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: MaterialBanner(
                  content: Text(pending.join('；')),
                  leading: const Icon(AnikumoIcons.auto_awesome_rounded),
                  actions: [
                    TextButton(
                      onPressed: () async {
                        await NovelAutoUpdate.clearPending();
                        setLocal(() {});
                      },
                      child: Text(S.t('知道了')),
                    ),
                  ],
                ),
              );
            },
          ),
          NovelSectionHeader(
            title: S.t('我的收藏'),
            // Batch 280 (#13): title-list import, the
            // favorites tab's top-bar entry.
            trailing: IconButton(
              icon: const Icon(AnikumoIcons.upload_outlined),
              tooltip: S.t('导入清单'),
              onPressed: () => runNovelTitleImport(context),
            ),
          ),
          if (favorites.isEmpty)
            GeneralEmptyState(
              icon: AnikumoIcons.collections_bookmark_outlined,
              title: S.t('还没有收藏，去探索里找本书吧'),
              compact: true,
            )
          else
            for (final item in favorites) NovelBookTile(item: item),
          NovelSectionHeader(
            title: S.t('阅读历史'),
            trailing: progress.isEmpty
                ? null
                : TextButton(
                    onPressed: () => _clearHistory(progress.length),
                    child: Text(S.t('清空')),
                  ),
          ),
          if (progress.isEmpty)
            GeneralEmptyState(
              icon: AnikumoIcons.history_rounded,
              title: S.t('暂无阅读记录'),
              compact: true,
            )
          else
            for (final entry in progress)
              NovelBookTile(
                item: entry.item,
                subtitle: S.f('读到 {}', [entry.chapterTitle]),
                trailing: IconButton(
                  tooltip: S.t('删除记录'),
                  icon: const Icon(AnikumoIcons.delete_outline_rounded),
                  onPressed: () => _deleteHistory(entry),
                ),
              ),
        ],
      ),
    );
  }
}

/// Settings tab: reader preferences + honest engine scope.
class NovelSettingsTab extends StatefulWidget {
  const NovelSettingsTab({super.key});

  @override
  State<NovelSettingsTab> createState() => _NovelSettingsTabState();
}

class _NovelSettingsTabState extends State<NovelSettingsTab> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fontSize = GStorage.getSetting(SettingsKeys.novelFontSize);
    return SafeArea(
      bottom: false,
      child: ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const LanguageSettingTile(),
          // B367 (#4): inbox alert switch for novel updates.
          // It only takes effect together with the legacy
          // 「小说追更通知」 switch (either off = no record).
          SwitchListTile(
            secondary: const Icon(Icons.notifications_rounded),
            title: Text(S.t('小说追更提醒')),
            subtitle: Text(
              S.t('收藏小说有新章节时写入通知中心'),
              style: theme.textTheme.bodySmall,
            ),
            value: GStorage.getSetting(SettingsKeys.novelUpdateAlertEnabled),
            onChanged: (value) async {
              await GStorage.putSetting(
                SettingsKeys.novelUpdateAlertEnabled,
                value,
              );
              if (mounted) setState(() {});
            },
          ),
          NovelSectionHeader(title: S.t('阅读设置')),
          ListTile(
            title: Text(S.t('小说正文字体')),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const NovelFontsPage()),
            ),
          ),
          ListTile(
            title: Text(S.t('小说净化规则')),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const NovelPurificationPage(),
              ),
            ),
          ),
          ListTile(
            title: Text(S.t('划线摘抄')),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const NovelHighlightsPage(),
              ),
            ),
          ),
          ListTile(
            title: Text(S.t('生词本')),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const NovelVocabularyPage(),
              ),
            ),
          ),
          ListTile(
            title: Text(S.t('正文字号')),
            subtitle: Text('${fontSize.toStringAsFixed(0)} px'),
          ),
          Slider(
            value: fontSize,
            min: 14,
            max: 24,
            divisions: 10,
            onChanged: (value) async {
              await GStorage.putSetting(SettingsKeys.novelFontSize, value);
              if (mounted) setState(() {});
            },
          ),
          // Batch 289 (#6): line height / paragraph
          // spacing overrides. Unset follows the reader
          // theme preset (or the built-in defaults);
          // dragging a slider pins the override.
          Builder(
            builder: (context) {
              final lineHeightOverride = GStorage.getSetting(
                SettingsKeys.novelLineHeight,
              );
              final spacingOverride = GStorage.getSetting(
                SettingsKeys.novelParagraphSpacing,
              );
              final presetLineHeight =
                  (NovelFeatures.isInstalled(NovelFeatures.readerThemesId)
                      ? NovelReaderTheme.byId(
                          GStorage.getSetting(SettingsKeys.novelReaderTheme),
                        )?.lineHeight
                      : null) ??
                  1.75;
              final lineHeight = effectiveNovelLineHeight(
                override: lineHeightOverride,
                preset: presetLineHeight,
              );
              final spacing = effectiveNovelParagraphSpacing(spacingOverride);
              final anyCustom =
                  novelLineHeightIsCustom(lineHeightOverride) ||
                  novelParagraphSpacingIsCustom(spacingOverride);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    title: Text(S.t('行距')),
                    subtitle: Text(
                      novelLineHeightIsCustom(lineHeightOverride)
                          ? lineHeight.toStringAsFixed(2)
                          : S.t('默认跟随阅读主题'),
                    ),
                  ),
                  Slider(
                    value: lineHeight,
                    min: kNovelLineHeightMin,
                    max: kNovelLineHeightMax,
                    divisions: 16,
                    onChanged: (value) async {
                      await GStorage.putSetting(
                        SettingsKeys.novelLineHeight,
                        value,
                      );
                      if (mounted) setState(() {});
                    },
                  ),
                  ListTile(
                    title: Text(S.t('段距')),
                    subtitle: Text('${spacing.toStringAsFixed(0)} px'),
                  ),
                  Slider(
                    value: spacing,
                    min: kNovelParagraphSpacingMin,
                    max: kNovelParagraphSpacingMax,
                    divisions: 32,
                    onChanged: (value) async {
                      await GStorage.putSetting(
                        SettingsKeys.novelParagraphSpacing,
                        value,
                      );
                      if (mounted) setState(() {});
                    },
                  ),
                  if (anyCustom)
                    ListTile(
                      title: Text(S.t('恢复默认')),
                      subtitle: Text(S.t('行距与段距重新跟随预设')),
                      onTap: () async {
                        await GStorage.putSetting(
                          SettingsKeys.novelLineHeight,
                          kNovelLineHeightUnset,
                        );
                        await GStorage.putSetting(
                          SettingsKeys.novelParagraphSpacing,
                          kNovelParagraphSpacingUnset,
                        );
                        if (mounted) setState(() {});
                      },
                    ),
                ],
              );
            },
          ),
          // Batch 252: reader chrome auto-hide delay,
          // shared with the manga reader (0.5–5 s).
          ListTile(
            title: Text(S.t('界面自动隐藏')),
            subtitle: Text(
              S.f('{} 秒无操作后隐藏（漫画 / 小说阅读器共用）', [
                readerChromeHideSeconds().toStringAsFixed(1),
              ]),
            ),
          ),
          Slider(
            value: readerChromeHideSeconds(),
            min: kReaderChromeHideMinSeconds,
            max: kReaderChromeHideMaxSeconds,
            divisions: 45,
            onChanged: (value) async {
              await GStorage.putSetting(
                SettingsKeys.readerChromeHideSeconds,
                value,
              );
              if (mounted) setState(() {});
            },
          ),
          // Batch 235 （排版主题 pack): paper theme picker,
          // only while the pack is installed.
          if (NovelFeatures.isInstalled(NovelFeatures.readerThemesId))
            Builder(
              builder: (context) {
                final current = GStorage.getSetting(
                  SettingsKeys.novelReaderTheme,
                );
                return ListTile(
                  title: Text(S.t('阅读主题')),
                  subtitle: Text(
                    current.isEmpty
                        ? S.t('跟随应用')
                        : S.t(NovelReaderTheme.byId(current)?.name ?? '跟随应用'),
                  ),
                  trailing: const Icon(AnikumoIcons.chevron_right, size: 18),
                  onTap: () async {
                    final picked = await showDialog<String>(
                      context: context,
                      builder: (ctx) => SimpleDialog(
                        title: Text(S.t('阅读主题')),
                        children: [
                          for (final (value, label) in [
                            ('', '跟随应用'),
                            for (final t in NovelReaderTheme.themes)
                              (t.id, t.name),
                          ])
                            SimpleDialogOption(
                              onPressed: () => Navigator.pop(ctx, value),
                              child: Text(S.t(label)),
                            ),
                        ],
                      ),
                    );
                    if (picked == null) return;
                    await GStorage.putSetting(
                      SettingsKeys.novelReaderTheme,
                      picked,
                    );
                    if (mounted) setState(() {});
                  },
                );
              },
            ),
          NovelSectionHeader(title: S.t('下载')),
          ListTile(
            leading: const Icon(AnikumoIcons.download_rounded),
            title: Text(S.t('下载管理')),
            subtitle: Text(S.t('已下载章节 · 离线阅读 · 占用空间')),
            trailing: const Icon(AnikumoIcons.chevron_right, size: 18),
            onTap: () => context.pushNamed('/novel/downloads'),
          ),
          NovelSectionHeader(title: S.t('扩展功能')),
          ListTile(
            leading: const Icon(AnikumoIcons.storefront_rounded),
            title: Text(S.t('功能仓库')),
            subtitle: Text(S.t('可选功能 · 按需安装或卸载')),
            trailing: const Icon(AnikumoIcons.chevron_right, size: 18),
            onTap: () => context.pushNamed('/novel/features'),
          ),
          ValueListenableBuilder<int>(
            valueListenable: NovelFeatures.revision,
            builder: (context, _, _) =>
                NovelFeatures.isInstalled(NovelFeatures.localBooksId)
                ? ListTile(
                    leading: const Icon(AnikumoIcons.library_books_rounded),
                    title: Text(S.t('本地书架')),
                    subtitle: Text(S.t('导入的 EPUB / TXT 书籍')),
                    trailing: const Icon(AnikumoIcons.chevron_right, size: 18),
                    onTap: () => context.pushNamed('/novel/local'),
                  )
                : const SizedBox.shrink(),
          ),
          NovelSectionHeader(title: S.t('书源引擎')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              S.t(
                '按书源规则运行：CSS 选择器、'
                'JSONPath、##替换、<js> 脚本与 java 桥（getElements/ajax/post/'
                'md5/base64 等）均已支持。标记为 webView 的图片章节会在阅读器里'
                '以网页模式打开（站点自己的页面出图）。暂不支持：XPath 规则、'
                '需要登录的源、GBK 编码页面。'
                '这类源会明确报错，不会假装加载。',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Batch 42: novel counterpart of the manga home's featured
/// banner — a swipeable carousel over the ACTIVE novel
/// source's first explore category (books with covers only).
/// Auto-advances every 5 s unless smooth mode is on; reloads
/// when the source set changes. A failed or cover-less feed
/// simply hides the banner (the sections below still work).
class _NovelFeaturedBanner extends StatefulWidget {
  const _NovelFeaturedBanner();

  @override
  State<_NovelFeaturedBanner> createState() => _NovelFeaturedBannerState();
}

class _NovelFeaturedBannerState extends State<_NovelFeaturedBanner> {
  final PageController _controller = PageController();
  List<NovelItem> _items = const [];
  int _page = 0;
  String _loadedFor = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    NovelSources.revision.addListener(_load);
    NovelSource.kindsRevision.addListener(_load);
  }

  @override
  void dispose() {
    NovelSources.revision.removeListener(_load);
    NovelSource.kindsRevision.removeListener(_load);
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final source = NovelSources.activeOrNull();
    if (source == null) return;
    // Batch 173: wait for script-declared categories
    // instead of fetching the bogus static entry.
    if (source.hasDynamicExplore && !source.exploreKindsResolved) {
      source.ensureExploreKinds();
      return;
    }
    final marker = '${source.id}|${source.exploreCategories.length}';
    if (marker == _loadedFor || source.exploreCategories.isEmpty) {
      return;
    }
    // Group headers carry no URL — the banner previews
    // the first fetchable category.
    final firstCategory = source.exploreCategories
        .where((c) => !c.isHeader)
        .firstOrNull;
    if (firstCategory == null) return;
    _loadedFor = marker;
    try {
      final items = await _HomeExploreCache.fetch(source, firstCategory);
      if (!mounted) return;
      final withCovers = [
        for (final item in items)
          if (item.coverUrl.isNotEmpty) item,
      ].take(5).toList();
      setState(() => _items = withCovers);
      _restartTimer();
    } catch (_) {
      // Banner is decorative; sections carry their own errors.
    }
  }

  void _restartTimer() {
    _timer?.cancel();
    if (SmoothMode.enabled || _items.length < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_controller.hasClients) return;
      // Batch 47: don't animate the carousel while another
      // route (reader / player) covers this page — wasted
      // frames on the GPU the foreground wants.
      if (ModalRoute.of(context)?.isCurrent != true) return;
      final next = (_page + 1) % _items.length;
      _controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        children: [
          SizedBox(
            height: 196,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: PageView.builder(
                controller: _controller,
                itemCount: _items.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (context, index) {
                  final item = _items[index];
                  return GestureDetector(
                    onTap: () => openNovelDetail(context, item),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        RepaintBoundary(
                          child: ImageFiltered(
                            imageFilter: ui.ImageFilter.blur(
                              sigmaX: 24,
                              sigmaY: 24,
                            ),
                            child: NovelCover(
                              url: item.coverUrl,
                              width: MediaQuery.sizeOf(context).width,
                              height: 196,
                              radius: 0,
                            ),
                          ),
                        ),
                        ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              NovelCover(
                                url: item.coverUrl,
                                width: 104,
                                height: 152,
                                radius: 14,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        gradient: VioletGlass.gradient,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        S.t('精选推荐'),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      item.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                    if (item.author.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        item.author,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: Colors.white70),
                                      ),
                                    ],
                                    if (item.lastChapter.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        S.f('最新章节：{}', [item.lastChapter]),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: Colors.white70),
                                      ),
                                    ],
                                    const Spacer(),
                                    FilledButton.icon(
                                      onPressed: () =>
                                          openNovelDetail(context, item),
                                      icon: const Icon(
                                        AnikumoIcons.menu_book_rounded,
                                        size: 18,
                                      ),
                                      label: Text(S.t('开始阅读')),
                                      style: FilledButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < _items.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == _page ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: i == _page
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
