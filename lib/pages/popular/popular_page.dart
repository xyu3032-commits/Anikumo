import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/widget/bangumi_mirror_error_widget.dart';
import 'package:anikumo/bean/widget/editorial_kit.dart';
import 'package:anikumo/bean/widget/fade_slide_in.dart';
import 'package:anikumo/bean/widget/anikumo_menu.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/pages/popular/popular_controller.dart';
import 'package:anikumo/bean/card/bangumi_card.dart';
import 'package:anikumo/services/anime/anime_auto_update.dart';
import 'package:anikumo/services/ui/app_extras.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/discover/cross_zone_widgets.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/home_sections.dart';

/// Batch 147: the back-to-top affordance appears only after
/// the feed has actually scrolled about a screenful — at the
/// top there is nowhere to go back to, and a permanently
/// visible button is pure clutter (user report).
bool popularShowBackToTop(double offset) => offset > 500;

class PopularPage extends StatefulWidget {
  const PopularPage({
    super.key,
    required this.controller,
  });

  final PopularController controller;

  @override
  State<PopularPage> createState() => _PopularPageState();
}

class _PopularPageState extends State<PopularPage> {
  late final ScrollController scrollController;
  PopularController get popularController => widget.controller;

  /// Batch 147: back-to-top visibility, driven by the scroll
  /// listener (only setState on an actual flip).
  bool _showBackToTop = false;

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
  }

  @override
  void dispose() {
    scrollController.removeListener(scrollListener);
    scrollController.dispose();
    super.dispose();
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
      AnikumoLogger()
          .i('PopularPageController: Fetching next recommendation batch');
      if (popularController.currentTag != '') {
        popularController.queryBangumiByTag();
      } else {
        popularController.queryBangumiByTrend();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Batch 289 (#23): the home sections render in the
    // user's configured order/visibility; the default
    // config reproduces the historical layout exactly
    // (continue rail, hero, ranking, feed).
    final sectionIds = visibleHomeSectionIds(
      GStorage.getSetting(SettingsKeys.homeSectionsJson),
    );
    return Scaffold(
      body: CustomScrollView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        controller: scrollController,
        slivers: [
          buildEditorialTitleBar(),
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
          SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                  StyleString.cardSpace, 0, StyleString.cardSpace, 0),
              sliver: Observer(builder: (_) {
                if (popularController.isTimeOut) {
                  return SliverMainAxisGroup(
                    slivers: [
                      // The continue rail is local data;
                      // it survives a feed timeout.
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
                    for (final id in sectionIds)
                      switch (id) {
                        kHomeSectionContinue => _continueRailSliver(),
                        kHomeSectionHero => _heroSliver(list),
                        kHomeSectionRanking => _rankingSliver(list),
                        _ => _feedSliver(raw, list),
                      },
                  ],
                );
              })),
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
            onPressed: () => scrollController.animateTo(0,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOut),
            child: const Icon(AnikumoIcons.arrow_upward),
          ),
        ),
      ),
    );
  }

  // Batch 15 (G7): hide titles matching the user's filter
  // keywords. Batch 44: shared by the grid and the new
  // spotlight/rank presentations of the same list.
  List<BangumiItem> _filtered(List<BangumiItem> rawList) {
    final filterKeywords = TitleFilterStore.loadKeywords();
    if (filterKeywords.isEmpty) return rawList;
    return [
      for (final item in rawList)
        if (!titleBlocked(
          item.nameCn.isNotEmpty ? item.nameCn : item.name,
          filterKeywords,
        ))
          item,
    ];
  }

  /// Batch 275 (#45): mixed continue rail across all
  /// four zones (renders nothing when empty). Batch
  /// 289 (#23): a home section like the others — the
  /// surrounding SliverPadding now supplies the
  /// horizontal inset it used to carry itself.
  Widget _continueRailSliver() {
    return const SliverToBoxAdapter(child: CrossZoneContinueRail());
  }

  /// Batch 44/70: the main visual — the whole Top 5,
  /// freely swipeable with wrap-around in both
  /// directions. Batch 289 (#23): its own home section.
  Widget _heroSliver(List<BangumiItem> list) {
    if (list.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final isTrend = popularController.currentTag == '';
    final top = list.take(5).toList();
    return SliverToBoxAdapter(
      child: EditorialHeroCarousel(
        items: top,
        kickerFor: (rank) => isTrend
            ? S.f('今日主视觉 · TOP {}', [rank + 1])
            : S.f('标签精选 · TOP {}', [rank + 1]),
        onTap: (item) => context.pushNamed(
          '/info/',
          arguments: item,
        ),
      ),
    );
  }

  /// Batch 44: the Top-5 rank strip under the hero.
  /// Batch 289 (#23): its own home section.
  Widget _rankingSliver(List<BangumiItem> list) {
    if (list.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final isTrend = popularController.currentTag == '';
    final top = list.take(5).toList();
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EditorialSectionHeader(
            index: '01',
            label: 'RANKING',
            title: isTrend ? S.t('本日榜单') : S.t('标签人气榜'),
            subtitle: isTrend ? S.t('大家正在追的五部') : S.t('这个标签里最热的五部'),
          ),
          for (var i = 0; i < top.length; i++)
            // Batch 123: the Top-5 rows cascade in with a 3D
            // perspective flip (the Hero cover flight below is
            // unaffected — it starts on tap, after the entrance).
            RankEntrance3D(
              index: i,
              child: EditorialRankRow(
                rank: i + 1,
                item: top[i],
                showDivider: i != top.length - 1,
                // Batch 115: rank rows fly their cover into the
                // detail page like every other cover entry; the
                // grid below disables its own hero for these five
                // so each tag stays unique on this page.
                enableHero: true,
                onTap: () => context.pushNamed(
                  '/info/',
                  arguments: top[i],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The full feed grid with its section header. Batch
  /// 289 (#23): its own home section. The header stays
  /// suppressed while the list is empty, exactly as
  /// when it rode inside the old spotlight sliver.
  Widget _feedSliver(List<BangumiItem> rawList, List<BangumiItem> list) {
    final isTrend = popularController.currentTag == '';
    return SliverMainAxisGroup(
      slivers: [
        if (list.isNotEmpty)
          SliverToBoxAdapter(
            child: EditorialSectionHeader(
              index: '02',
              label: isTrend ? 'TRENDING' : 'TAG FEED',
              title: isTrend ? S.t('热门番组') : popularController.currentTag,
              subtitle: S.t('继续向下，慢慢挑'),
            ),
          ),
        contentGrid(rawList),
      ],
    );
  }

  Widget contentGrid(List<BangumiItem> rawList) {
    final bangumiList = _filtered(rawList);
    // Batch 115: the spotlight rank rows above carry the hero
    // for the top five; the same items reappear in this grid and
    // must not duplicate the hero tag.
    final heroTakenIds = <int>{
      for (final item in bangumiList.take(5)) item.id,
    };
    int crossCount = 3;
    if (MediaQuery.sizeOf(context).width > LayoutBreakpoint.compact['width']!) {
      crossCount = 5;
    }
    if (MediaQuery.sizeOf(context).width > LayoutBreakpoint.medium['width']!) {
      crossCount = 6;
    }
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
        delegate: SliverChildBuilderDelegate(
          (BuildContext context, int index) {
            return bangumiList.isNotEmpty
                ? BangumiCardV(
                    bangumiItem: bangumiList[index],
                    enableHero:
                        !heroTakenIds.contains(bangumiList[index].id),
                  )
                : null;
          },
          childCount: bangumiList.isNotEmpty ? bangumiList.length : 10,
        ),
      ),
    );
  }

  /// Batch 44: the old collapsing SliverAppBar is gone (the
  /// shell masthead carries search/history/exit now). What
  /// remains in-page is the tag switch — the same menu with
  /// the same items and behavior, set as a large editorial
  /// title.
  Widget buildEditorialTitleBar() {
    final theme = Theme.of(context);
    return SliverToBoxAdapter(
      child: dtb.DragToMoveArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                S.t('POPULAR · 今日推荐'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.outline,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.4,
                ),
              ),
              const SizedBox(height: 4),
              Observer(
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
                      borderRadius: BorderRadius.circular(8),
                      onTap: toggle,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isTrend
                                ? S.t('热门番组')
                                : popularController.currentTag,
                            style: theme.textTheme.headlineMedium!
                                .copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            AnikumoIcons.keyboard_arrow_down,
                            size: 26,
                            color: theme.iconTheme.color,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _selectTag(String selected) async {
    if (!mounted || selected == popularController.currentTag) return;
    scrollController.animateTo(0,
        duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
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
