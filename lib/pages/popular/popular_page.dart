import 'package:anikumo/services/ui/tv_big_screen.dart';
import 'package:flutter/material.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/services/anime/random_recommendation.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/widget/bangumi_mirror_error_widget.dart';
import 'package:anikumo/bean/widget/anikumo_menu.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/pages/popular/immersive_home_widgets.dart';
import 'package:anikumo/pages/popular/popular_controller.dart';
import 'package:anikumo/bean/card/bangumi_card.dart';
import 'package:anikumo/services/anime/anime_auto_update.dart';
import 'package:anikumo/services/cross_zone/cross_zone_library.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/ui/app_extras.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/home_sections.dart';
import 'package:anikumo/pages/discover/taste_profile_page.dart';
import 'package:anikumo/services/recommend/taste_profile.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 147: the back-to-top affordance appears only after
/// the feed has actually scrolled about a screenful — at the
/// top there is nowhere to go back to, and a permanently
/// visible button is pure clutter (user report).
bool popularShowBackToTop(double offset) => offset > 500;

class PopularPage extends StatefulWidget {
  const PopularPage({super.key, required this.controller});

  final PopularController controller;

  @override
  State<PopularPage> createState() => _PopularPageState();
}

class _PopularPageState extends State<PopularPage> with RouteAware {
  late final ScrollController scrollController;
  PopularController get popularController => widget.controller;

  /// Batch 147: back-to-top visibility, driven by the scroll
  /// listener (only setState on an actual flip).
  bool _showBackToTop = false;

  /// Batch 290: cross-zone continue entries, loaded once
  /// here so the immersive hero and the continue rail
  /// share one read (the old rail loaded its own copy).
  List<ContinueEntry> _continueEntries = const [];

  // B416: _filtered/_tasteRailSliver ran on EVERY build
  // (keyword JSON decode + privacy state decode + taste
  // profile over all collectibles), and the Observer
  // rebuilds on any feed change. Memoize on the inputs
  // that can actually change the result.
  List<BangumiItem>? _filteredCache;
  Object? _filteredKey;
  List<BangumiItem>? _tasteCache;
  Object? _tasteKey;
  String _tasteSubtitle = '';

  @override
  void initState() {
    super.initState();
    scrollController = ScrollController(
      initialScrollOffset: popularController.scrollOffset,
    );
    scrollController.addListener(scrollListener);
    if (popularController.trendList.isEmpty) {
      popularController.queryBangumiByTrend();
    }
    // Batch 233 （追番自动更新 pack): opening the anime
    // home kicks a throttled update check.
    AnimeAutoUpdate.maybeCheck();
    _reloadContinue();
    PrivacySpace.revision.addListener(_onPrivacyChanged);
    PrivacyGate.guestRevision.addListener(_onPrivacyChanged);
  }

  void _reloadContinue() {
    CrossZoneLibrary.continueEntries().then((entries) {
      if (mounted) setState(() => _continueEntries = entries);
    });
  }

  void _onPrivacyChanged() {
    if (!mounted) return;
    setState(() {});
    _reloadContinue();
  }

  // B379 （中）: returning from a detail / player route
  // refreshes 继续观看 (loaded once in initState before).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void>) {
      rootRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPopNext() => _reloadContinue();

  @override
  void dispose() {
    rootRouteObserver.unsubscribe(this);
    PrivacySpace.revision.removeListener(_onPrivacyChanged);
    PrivacyGate.guestRevision.removeListener(_onPrivacyChanged);
    scrollController.removeListener(scrollListener);
    scrollController.dispose();
    super.dispose();
  }

  Future<void> _randomRecommendation() async {
    // B375: hidden works leave the random pool entirely,
    // both as collected entries and as popular candidates.
    final hidden = PrivacySpace.hiddenChecker();
    final collected = PrivacyGate.guestMode
        ? <Never>[]
        : GStorage.collectibles.values
            .where((c) => !hidden('anime:${c.bangumiItem.id}'))
            .toList();
    final pool = RandomRecommendation.pool(collected, [
      for (final item in [
        ...popularController.trendList,
        ...popularController.bangumiList,
      ])
        if (!hidden('anime:${item.id}')) item,
    ]);
    var picked = RandomRecommendation.pick(pool);
    final selected = await showDialog<BangumiItem>(
      context: context,
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: StatefulBuilder(
          builder: (context, update) {
            final item = picked;
            return AlertDialog(
              title: Text(S.t('随机来一个')),
              content: item == null
                  ? Text(S.t('推荐池为空，先收藏作品或加载热门'))
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.nameCn.isEmpty ? item.name : item.nameCn),
                        if (item.summary.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            item.summary,
                            maxLines: 5,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(S.t('取消')),
                ),
                if (item != null) ...[
                  TextButton(
                    onPressed: () => update(() {
                      picked = RandomRecommendation.pick(
                        pool,
                        previousId: item.id,
                      );
                    }),
                    child: Text(S.t('再随机一个')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, item),
                    child: Text(S.t('查看作品详情')),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
    if (selected != null && mounted) {
      context.pushNamed('/info/', arguments: selected);
    }
  }

  void scrollListener() {
    popularController.scrollOffset = scrollController.offset;
    // Batch 147: the back-to-top button shows only once the
    // feed has actually scrolled (it used to sit there even
    // at the very top, without any movement).
    final showTop = popularShowBackToTop(scrollController.offset);
    if (showTop != _showBackToTop && mounted) {
      setState(() => _showBackToTop = showTop);
    }
    if (scrollController.position.pixels >=
            scrollController.position.maxScrollExtent - 200 &&
        !popularController.isLoadingMore) {
      AnikumoLogger().i(
        'PopularPageController: Fetching next recommendation batch',
      );
      if (popularController.currentTag != '') {
        popularController.queryBangumiByTag();
      } else {
        popularController.queryBangumiByTrend();
      }
    }
  }

  /// Continue entries visible to the home: guest mode
  /// hides the rail (Batch 275), and the hero must not
  /// leak a continue title there either.
  List<ContinueEntry> get _visibleContinue =>
      PrivacyGate.guestMode ? const [] : _continueEntries;

  @override
  Widget build(BuildContext context) {
    // Batch 289 (#23) + Batch 290: the configured
    // section order/visibility maps onto the immersive
    // layout — hero pinned to the top, the rest as
    // horizontal rails in config order. The dark
    // palette is scoped to this page's subtree.
    final sectionIds = visibleHomeSectionIds(
      GStorage.getSetting(SettingsKeys.homeSectionsJson),
    );
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        body: CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          controller: scrollController,
          slivers: [
            SliverToBoxAdapter(
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _randomRecommendation,
                  icon: const Icon(Icons.shuffle_rounded),
                  label: Text(S.t('随机来一个')),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Observer(
                builder: (_) => AnimatedOpacity(
                  opacity: popularController.isLoadingMore ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 300),
                  child: popularController.isLoadingMore
                      ? const LinearProgressIndicator(minHeight: 4)
                      : const SizedBox(height: 4),
                ),
              ),
            ),
            Observer(
              builder: (_) {
                if (popularController.isTimeOut) {
                  return SliverMainAxisGroup(
                    slivers: [
                      // The continue data is local; the hero
                      // and rail survive a feed timeout.
                      if (immersiveHeroShown(sectionIds)) _heroSliver(const []),
                      if (sectionIds.contains(kHomeSectionContinue))
                        _continueRailSliver(),
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 400,
                          child: BangumiMirrorErrorWidget(
                            onRetry: () {
                              if (popularController.trendList.isEmpty) {
                                popularController.queryBangumiByTrend();
                              } else {
                                popularController.queryBangumiByTag();
                              }
                            },
                            onSettingsReturned: () {
                              if (mounted) {
                                setState(() {});
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  );
                }
                final raw = (popularController.currentTag == '')
                    ? popularController.trendList
                    : popularController.bangumiList;
                final list = _filtered(raw);
                return SliverMainAxisGroup(
                  slivers: [
                    if (immersiveHeroShown(sectionIds))
                      _heroSliver(list)
                    else
                      // Hero hidden by config: the tag
                      // switcher still needs a home.
                      SliverToBoxAdapter(child: _tagBar()),
                    for (final id in immersiveRailOrder(sectionIds))
                      switch (id) {
                        kHomeSectionContinue => _continueRailSliver(),
                        kHomeSectionRanking => _rankingSliver(list),
                        _ => _feedSliver(raw, list),
                      },
                    _tasteRailSliver(list),
                  ],
                );
              },
            ),
            // Batch 308: the shell reserves the capsule's
            // bottom space, so a plain tail spacer is
            // enough for the last cards to clear it.
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
        // Batch 147: shrunk away (and untappable) until the feed
        // has scrolled — see popularShowBackToTop.
        floatingActionButton: AnimatedScale(
          scale: _showBackToTop ? 1 : 0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: IgnorePointer(
            ignoring: !_showBackToTop,
            child: FloatingActionButton(
              tooltip: S.t('回到顶部'),
              onPressed: () => scrollController.animateTo(
                0,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOut,
              ),
              child: const Icon(AnikumoIcons.arrow_upward),
            ),
          ),
        ),
      ),
    );
  }

  // Batch 15 (G7): hide titles matching the user's filter
  // keywords. Batch 44: shared by the grid and the new
  // spotlight/rank presentations of the same list.
  List<BangumiItem> _filtered(List<BangumiItem> rawList) {
    final key = (
      identityHashCode(rawList),
      rawList.length,
      rawList.isEmpty ? 0 : rawList.first.id,
      rawList.isEmpty ? 0 : rawList.last.id,
      PrivacySpace.revision.value,
      PrivacyGate.guestRevision.value,
      GStorage.getSetting(SettingsKeys.titleFilterJson),
    );
    if (_filteredCache != null && _filteredKey == key) {
      return _filteredCache!;
    }
    final filterKeywords = TitleFilterStore.loadKeywords();
    // B375: the home recommendation pool (hero / ranking /
    // taste rail / feed all read this list) excludes
    // locked privacy-space works even when they trend.
    final hidden = PrivacySpace.hiddenChecker();
    final result = [
      for (final item in rawList)
        if (!hidden('anime:${item.id}') &&
            (filterKeywords.isEmpty ||
                !titleBlocked(
                  item.nameCn.isNotEmpty ? item.nameCn : item.name,
                  filterKeywords,
                )))
          item,
    ];
    _filteredCache = result;
    _filteredKey = key;
    return result;
  }

  /// Batch 290: the immersive hero. Source order per
  /// spec: first continue entry, else the trending
  /// (or tag) list's first title. Renders nothing
  /// while both are empty (first load / timeout with
  /// no local progress).
  Widget _heroSliver(List<BangumiItem> list) {
    // Batch 308: the anime hero takes only ANIME
    // continue entries (device screenshot: a manga
    // entry labelled 继续观看 with a 继续阅读 button);
    // the mixed list stays in the continue rail below.
    // Among them, prefer one with a real poster; with
    // none, the hero degrades to a compact text card.
    final entries = continueEntriesForZone(_visibleContinue, 'anime');
    final choice = immersiveHeroChoice(
      continueCovers: [for (final e in entries) e.coverUrl],
      hotCovers: [
        for (final item in list)
          item.images['large'] ?? item.images['common'] ?? '',
      ],
    );
    if (choice.continueIndex >= 0) {
      final entry = entries[choice.continueIndex];
      return SliverToBoxAdapter(
        child: ImmersiveHero(
          title: entry.title,
          coverUrl: entry.coverUrl,
          kicker: S.t('继续观看'),
          meta: entry.subtitle,
          actionLabel: entry.episode != null && entry.episode! > 0
              ? S.f('继续播放 第{}集', [entry.episode])
              : S.t('继续播放'),
          onPrimary: () => entry.open(context),
          collectItem: entry.bangumiItem,
          topTrailing: _tagChip(),
        ),
      );
    }
    if (choice.hotIndex < 0) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final item = list[choice.hotIndex];
    final isTrend = popularController.currentTag == '';
    final metaParts = <String>[
      if (item.airDate.isNotEmpty) item.airDate,
      if (item.ratingScore > 0) item.ratingScore.toStringAsFixed(1),
    ];
    return SliverToBoxAdapter(
      child: ImmersiveHero(
        title: immersiveItemTitle(item),
        coverUrl: item.images['large'] ?? '',
        fallbackCoverUrl: item.images['common'],
        kicker: isTrend
            ? S.f('今日主视觉 · TOP {}', [choice.hotIndex + 1])
            : S.f('标签精选 · TOP {}', [choice.hotIndex + 1]),
        meta: metaParts.join(' · '),
        actionLabel: S.t('立即播放'),
        onPrimary: () => context.pushNamed('/info/', arguments: item),
        collectItem: item,
        topTrailing: _tagChip(),
      ),
    );
  }

  /// Batch 290: mixed continue rail across all four
  /// zones as 16:9 cards (renders nothing when empty
  /// or in guest mode).
  Widget _continueRailSliver() {
    return SliverToBoxAdapter(
      child: ImmersiveContinueRail(entries: _visibleContinue),
    );
  }

  /// Batch 290: the Top-5 rank rail with oversized
  /// outlined numerals (was a vertical row list).
  Widget _rankingSliver(List<BangumiItem> list) {
    if (list.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final isTrend = popularController.currentTag == '';
    return SliverToBoxAdapter(
      child: ImmersiveRankingRail(
        items: list.take(5).toList(),
        title: isTrend ? S.t('本日榜单') : S.t('标签人气榜'),
        subtitle: isTrend ? S.t('大家正在追的五部') : S.t('这个标签里最热的五部'),
      ),
    );
  }

  /// B310 #7: taste-profile rail. Cold start falls back
  /// to the trending order and says so in the subtitle.
  Widget _tasteRailSliver(List<BangumiItem> list) {
    if (list.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    // B416: taste profile scans all collectibles; memoize
    // per feed identity (collect changes rarely, and a
    // stale rail until next feed change is invisible).
    final tasteKey = (
      identityHashCode(list),
      list.length,
      list.isEmpty ? 0 : list.first.id,
      GStorage.collectibles.length,
    );
    final List<BangumiItem> ranked;
    if (_tasteCache != null && _tasteKey == tasteKey) {
      ranked = _tasteCache!;
    } else {
      final profile = currentTasteProfile();
      ranked = profile.isCold
          ? list.take(12).toList()
          : rankByTaste(
              list,
              profile,
              tagsOf: (i) => [for (final t in i.tags) t.name],
              yearOf: (i) => int.tryParse(i.airDate.split('-').first),
            ).take(12).toList();
      final topTag =
          profile.topTags.isEmpty ? '' : profile.topTags.first.key;
      _tasteSubtitle = profile.isCold
          ? S.t('数据不足，热门兜底')
          : S.f('因为你喜欢 {}', [topTag]);
      _tasteCache = ranked;
      _tasteKey = tasteKey;
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ImmersiveSectionHeader(
            title: S.t('猜你喜欢'),
            subtitle: _tasteSubtitle,
          ),
        ),
        SliverToBoxAdapter(child: ImmersivePosterRail(items: ranked)),
      ],
    );
  }

  /// Batch 290: the feed section opens with a 2:3
  /// poster rail, then the full grid continues below
  /// so browsing and load-more keep their existing
  /// home. The header stays suppressed while the
  /// list is empty.
  Widget _feedSliver(List<BangumiItem> rawList, List<BangumiItem> list) {
    final isTrend = popularController.currentTag == '';
    return SliverMainAxisGroup(
      slivers: [
        if (list.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: ImmersiveSectionHeader(
              title: isTrend ? S.t('热门番组') : popularController.currentTag,
              subtitle: S.t('继续向下，慢慢挑'),
            ),
          ),
          SliverToBoxAdapter(
            child: ImmersivePosterRail(items: list.take(12).toList()),
          ),
        ],
        // Batch 302: the grid continues AFTER the rail's
        // titles instead of repeating them (device report).
        contentGrid(
          list.isEmpty ? rawList : immersiveFeedGridItems(list, 12),
          alreadyFiltered: list.isNotEmpty,
        ),
      ],
    );
  }

  Widget contentGrid(
    List<BangumiItem> rawList, {
    bool alreadyFiltered = false,
  }) {
    final bangumiList = alreadyFiltered ? rawList : _filtered(rawList);
    int crossCount = 3;
    final popularWidth = MediaQuery.sizeOf(context).width;
    if (popularWidth > LayoutBreakpoint.compact['width']!) {
      crossCount = 5;
    }
    if (popularWidth > LayoutBreakpoint.medium['width']!) {
      crossCount = 6;
    }
    // B320 #1: TV big-screen mode adapts columns to width.
    final popularBigScreen = readSettingOrDefault(SettingsKeys.tvBigScreenMode);
    crossCount = bigScreenGridColumns(
      popularWidth,
      enabled: popularBigScreen,
      fallback: crossCount,
    );
    return SliverPadding(
      padding: const EdgeInsets.all(8),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          // 行间距
          mainAxisSpacing: StyleString.cardSpace - 2,
          // 列间距
          crossAxisSpacing: StyleString.cardSpace,
          // 列数
          crossAxisCount: crossCount,
          mainAxisExtent:
              MediaQuery.of(context).size.width / crossCount / 0.65 +
              MediaQuery.textScalerOf(context).scale(32.0),
        ),
        delegate: SliverChildBuilderDelegate((BuildContext context, int index) {
          return bangumiList.isNotEmpty
              ? BangumiCardV(
                  // B416: stable key so load-more appends
                  // reuse existing card elements/bitmaps
                  // instead of rebuilding by position.
                  key: ValueKey('home-grid-${bangumiList[index].id}'),
                  bangumiItem: bangumiList[index],
                  // Batch 290: the rails carry no Hero,
                  // so grid covers own the flight tag.
                  enableHero: true,
                )
              : null;
        }, childCount: bangumiList.isNotEmpty ? bangumiList.length : 10),
      ),
    );
  }

  /// Batch 290: the tag switch (same menu, items and
  /// behavior as the old editorial title bar) as a
  /// glass chip overlaid on the hero.
  Widget _tagChip() {
    return Observer(
      builder: (_) {
        final bool isTrend = popularController.currentTag == '';
        return AnikumoMenuButton(
          animated: true,
          style: const MenuStyle(
            maximumSize: WidgetStatePropertyAll(Size(240, 350)),
          ),
          menuChildren: [
            for (final tag in ['', ...defaultAnimeTags])
              AnikumoMenuItem(
                label: tag.isEmpty ? S.t('热门番组') : tag,
                selected: tag == popularController.currentTag,
                onPressed: () => _selectTag(tag),
              ),
          ],
          builder: (context, toggle) => InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: toggle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0x59000000),
                border: Border.all(color: const Color(0x2EFFFFFF)),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isTrend ? S.t('热门番组') : popularController.currentTag,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(
                    AnikumoIcons.keyboard_arrow_down,
                    size: 16,
                    color: Colors.white,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Tag switcher row used only when the hero section
  /// is hidden by the user's section config.
  Widget _tagBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 2),
      child: Row(
        children: [
          Text(
            S.t('POPULAR · 今日推荐'),
            style: const TextStyle(
              color: ImmersivePalette.muted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 2.4,
            ),
          ),
          const Spacer(),
          _tagChip(),
        ],
      ),
    );
  }

  Future<void> _selectTag(String selected) async {
    if (!mounted || selected == popularController.currentTag) return;
    scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
    popularController.setCurrentTag(selected);
    if (selected.isEmpty) {
      popularController.clearBangumiList();
      if (popularController.trendList.isEmpty) {
        await popularController.queryBangumiByTrend();
      }
    } else {
      await popularController.queryBangumiByTag(type: 'init');
    }
  }
}
