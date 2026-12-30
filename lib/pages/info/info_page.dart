import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:window_manager/window_manager.dart';

import 'package:anikumo/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:anikumo/bean/card/bangumi_info_card.dart';
import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/collect_button.dart';
import 'package:anikumo/bean/widget/embedded_native_control_area.dart';
import 'package:anikumo/modules/bangumi/bangumi_interest.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/services/collect/local_ratings.dart';
import 'package:anikumo/pages/compare/compare_entries.dart';
import 'package:anikumo/pages/info/episode_director_sheet.dart';
import 'package:anikumo/pages/info/episode_recap_sheet.dart';
import 'package:anikumo/pages/info/theme_songs_sheet.dart';
import 'package:anikumo/pages/info/info_actions_menu.dart';
import 'package:anikumo/pages/info/info_controller.dart';
import 'package:anikumo/pages/info/info_tabview.dart';
import 'package:anikumo/pages/info/rating_review_dialog.dart';
import 'package:anikumo/pages/info/source_sheet.dart';
import 'package:anikumo/pages/video/video_playback_args.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/mini_player_session.dart';
import 'package:anikumo/services/player/watch_history_lookup.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/platform/desktop_window_config.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

class InfoPage extends StatefulWidget {
  const InfoPage({
    super.key,
    required this.inputBangumiItem,
    required this.infoController,
    required this.pluginsController,
  });

  final BangumiItem inputBangumiItem;
  final InfoController infoController;
  final PluginsController pluginsController;

  @override
  State<InfoPage> createState() => _InfoPageState();
}

class _InfoPageState extends State<InfoPage>
    with SingleTickerProviderStateMixin {
  static const List<String> _infoTabs = <String>[
    '概览',
    // Batch 128: 选集 sits beside 概览 (the user's placement).
    // Batch 149: it is a real content tab now (the embedded
    // episode picker), no longer an action in disguise.
    '选集',
    '吐槽',
    '角色',
    '关联',
    '制作人员',
  ];

  /// The 选集 tab's index in [_infoTabs].
  static const int _episodeTabIndex = 1;
  // Batch 51: was 600ms — with the API TTL cache most
  // entries resolve faster than that, and the floor itself
  // became the perceived entry delay. 250ms still prevents
  // a one-frame skeleton flash.
  static const Duration _minimumBangumiInfoLoadingDuration = Duration(
    milliseconds: 250,
  );

  InfoController get infoController => widget.infoController;
  late final TabController infoTabController;
  late final bool showRating;

  bool commentsIsLoading = false;
  bool charactersIsLoading = false;
  bool commentsQueryTimeout = false;
  bool commentsHasLoaded = false;
  bool charactersQueryTimeout = false;
  bool charactersIsEmpty = false;
  bool staffIsLoading = false;
  bool staffQueryTimeout = false;
  bool staffIsEmpty = false;
  bool _showBangumiInfoSkeleton = false;
  // B347: rating entry awaits a collect sync before the
  // dialog opens; a second tap duplicated both.
  bool _openingReviewEditor = false;

  bool get _isShowingBangumiInfoSkeleton =>
      infoController.isLoading || _showBangumiInfoSkeleton;

  bool _needsBangumiInfoRefresh(BangumiItem bangumiItem) {
    final votesCount = bangumiItem.votesCount;
    final missingVoteDistribution =
        votesCount.isEmpty || bangumiItem.votes <= 0 || votesCount.length < 10;
    return bangumiItem.summary == '' || missingVoteDistribution;
  }

  Future<void> loadCharacters() async {
    if (charactersIsLoading) return;
    setState(() {
      charactersIsLoading = true;
      charactersQueryTimeout = false;
      charactersIsEmpty = false;
    });
    try {
      await infoController.queryBangumiCharactersByID(
        infoController.bangumiItem.id,
      );
      if (mounted) {
        setState(() {
          charactersIsLoading = false;
          if (infoController.characterList.isEmpty) {
            charactersIsEmpty = true;
          }
        });
      }
    } catch (e) {
      AnikumoLogger().e('InfoPage: failed to load characters', error: e);
      if (mounted) {
        setState(() {
          charactersIsLoading = false;
          charactersQueryTimeout = true;
        });
      }
    }
  }

  Future<void> loadStaff() async {
    if (staffIsLoading) return;
    setState(() {
      staffIsLoading = true;
      staffQueryTimeout = false;
      staffIsEmpty = false;
    });
    try {
      await infoController.queryBangumiStaffsByID(
        infoController.bangumiItem.id,
      );
      if (mounted) {
        setState(() {
          staffIsLoading = false;
          if (infoController.staffList.isEmpty) {
            staffIsEmpty = true;
          }
        });
      }
    } catch (e) {
      AnikumoLogger().e('InfoPage: failed to load staff', error: e);
      if (mounted) {
        setState(() {
          staffIsLoading = false;
          staffQueryTimeout = true;
        });
      }
    }
  }

  Future<void> loadRelations() async {
    try {
      await infoController.queryBangumiRelationsByID(
        infoController.bangumiItem.id,
      );
    } catch (e) {
      AnikumoLogger().e('InfoPage: failed to load relations', error: e);
    }
  }

  Future<void> loadMoreComments({bool loadMore = false}) async {
    if (commentsIsLoading) return;
    setState(() {
      commentsIsLoading = true;
      commentsQueryTimeout = false;
    });
    try {
      await infoController.queryBangumiCommentsByID(
        infoController.bangumiItem.id,
        refresh: !loadMore,
      );
      if (mounted) {
        setState(() {
          commentsIsLoading = false;
          commentsHasLoaded = true;
        });
      }
    } catch (e) {
      AnikumoLogger().e('InfoPage: failed to load comments', error: e);
      if (mounted) {
        setState(() {
          commentsIsLoading = false;
          commentsQueryTimeout = true;
        });
      }
    }
  }

  Future<void> _openReviewEditor() async {
    if (_openingReviewEditor) return;
    _openingReviewEditor = true;
    try {
      await _openReviewEditorOnce();
    } finally {
      _openingReviewEditor = false;
    }
  }

  Future<void> _openReviewEditorOnce() async {
    final token = GStorage.getSetting(
      SettingsKeys.bangumiAccessToken,
    ).toString().trim();
    // Batch 288 (#19): the editor no longer hard-blocks
    // without a token or a collection. No token → the
    // review is kept locally and labelled as unsynced;
    // not collected → rating collects the item first
    // with the default type 看过 (a rating implies the
    // work was watched), pushed to Bangumi in the
    // connected flow and kept on-device in the local
    // one.
    final localOnly = token.isEmpty;
    var localType = infoController.collectController.getCollectType(
      infoController.bangumiItem,
    );
    if (localType == 0) {
      localType = CollectType.watched.value;
      if (!localOnly) {
        await infoController.collectController.addCollect(
          infoController.bangumiItem,
          type: localType,
        );
        if (!mounted) return;
      }
    }
    final item = infoController.bangumiItem;
    // A locally kept rating (interest is not persisted)
    // re-seeds the editor so it opens on the user's
    // existing score instead of a blank default.
    if ((item.interest?.rate ?? 0) == 0) {
      final localRate = LocalRatings.rateOf(item.id);
      if (localRate > 0) {
        item.interest = BangumiInterest.mergeLocalSubmission(
          previous: item.interest,
          rate: localRate,
          comment: item.interest?.comment ?? '',
          tags: item.interest?.tags ?? const [],
        );
      }
    }
    final editing = item.interest?.hasReviewContent ?? false;
    final effectiveType = localType;
    final submitted = await AnikumoDialog.show<bool>(
      immersive: true,
      context: context,
      builder: (context) => RatingReviewDialog(
        bangumiItem: item,
        localOnly: localOnly,
        onSubmit: (review) => localOnly
            ? infoController.rateBangumiLocalOnly(
                review,
                localType: effectiveType,
              )
            : infoController.rateBangumi(review, localType: effectiveType),
      ),
    );
    if (submitted == true && mounted) {
      setState(() {});
      AnikumoDialog.showToast(
        context: context,
        message: localOnly
            ? S.t('已保存到本地，未同步到 Bangumi')
            : editing
            ? S.t('吐槽已更新')
            : S.t('吐槽已发表'),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    infoController.bangumiItem = widget.inputBangumiItem;
    infoController.characterList.clear();
    infoController.clearComments();
    infoController.staffList.clear();
    infoController.clearRelations();
    infoController.pluginSearchResponseList.clear();
    if (_needsBangumiInfoRefresh(infoController.bangumiItem)) {
      _showBangumiInfoSkeleton = true;
      _loadBangumiInfo();
    }
    infoTabController = TabController(length: _infoTabs.length, vsync: this);
    showRating = GStorage.getSetting(SettingsKeys.showRating);
    infoTabController.addListener(onInfoTabChanged);
  }

  void onInfoTabChanged() {
    final index = infoTabController.index;
    if (index == 1) {
      onCommentsTabSelected();
    }
    if (index == 2 &&
        infoController.characterList.isEmpty &&
        !charactersIsLoading &&
        !charactersIsEmpty &&
        !charactersQueryTimeout) {
      loadCharacters();
    }
    if (index == 3 && infoController.canLoadRelations) {
      loadRelations();
    }
    if (index == 4 &&
        infoController.staffList.isEmpty &&
        !staffIsLoading &&
        !staffIsEmpty &&
        !staffQueryTimeout) {
      loadStaff();
    }
  }

  Future<void> onCommentsTabSelected() async {
    final interest = infoController.bangumiItem.interest;
    final token = GStorage.getSetting(
      SettingsKeys.bangumiAccessToken,
    ).toString().trim();
    if (interest != null && token.isNotEmpty) {
      final updated = await infoController.fillInterestUserProfileIfNeeded();
      if (!mounted) return;
      if (updated) {
        setState(() {});
      }
    }
    if (infoController.commentsList.isEmpty &&
        !commentsIsLoading &&
        !commentsHasLoaded &&
        !commentsQueryTimeout) {
      loadMoreComments();
    }
  }

  @override
  void dispose() {
    infoTabController.removeListener(onInfoTabChanged);
    infoController.characterList.clear();
    infoController.clearComments();
    infoController.staffList.clear();
    infoController.clearRelations();
    infoController.pluginSearchResponseList.clear();
    infoTabController.dispose();
    super.dispose();
  }

  Future<void> _loadBangumiInfo() async {
    final loadingStartedAt = DateTime.now();
    try {
      // Attach metadata without replacing rendered image URLs.
      await infoController.queryBangumiInfoByID(
        infoController.bangumiItem.id,
        type: 'attach',
      );
    } catch (e) {
      AnikumoLogger().e(
        'InfoPage: failed to query bangumi info by ID',
        error: e,
      );
    } finally {
      if (mounted) {
        await _waitForMinimumBangumiInfoLoadingDuration(loadingStartedAt);
      }
      if (mounted) {
        setState(() {
          _showBangumiInfoSkeleton = false;
        });
      }
    }
  }

  void _startWatching() {
    // Batch 116: the mini player is already playing THIS anime —
    // go straight back into it. No source picking, no line
    // picking: the session's live pair is the choice.
    final session = MiniPlayerSession.instance;
    final sessionArgs = session.args;
    if (session.hasSession &&
        sessionArgs is OnlineVideoPlaybackArgs &&
        sessionArgs.bangumiItem.id == infoController.bangumiItem.id) {
      context.pushNamed('/video/', arguments: sessionArgs);
      return;
    }
    if (!_ensurePlugins()) return;
    showAdaptiveBottomSheet<void>(
      immersive: true,
      context: context,
      maxHeightFactor: 0.88,
      builder: (_) => SourceSheet(infoController: infoController),
    );
  }

  bool _ensurePlugins() {
    if (widget.pluginsController.pluginList.isNotEmpty) return true;
    AnikumoDialog.showToast(
      message: S.t('还没有规则，无法开始观看'),
      showActionButton: true,
      actionLabel: S.t('添加规则'),
      onActionPressed: () {
        if (mounted) context.pushNamed('/settings/plugin/');
      },
      duration: const Duration(seconds: 4),
    );
    return false;
  }

  Future<void> _waitForMinimumBangumiInfoLoadingDuration(
    DateTime loadingStartedAt,
  ) async {
    final elapsed = DateTime.now().difference(loadingStartedAt);
    final remaining = _minimumBangumiInfoLoadingDuration - elapsed;
    if (remaining > Duration.zero) {
      await Future.delayed(remaining);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showWindowButton = DesktopWindowConfig.showWindowButton;
    final topOffset = Platform.isMacOS && showWindowButton ? 22.0 : 0.0;
    // Batch 292: scheme-1 immersive reskin, scoped to
    // this page's subtree (same derivation as the home).
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        body: NestedScrollView(
          headerSliverBuilder: (BuildContext context, bool innerBoxIsScrolled) {
            return <Widget>[
              SliverOverlapAbsorber(
                handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                  context,
                ),
                sliver: SliverAppBar.medium(
                  backgroundColor: ImmersivePalette.background,
                  surfaceTintColor: Colors.transparent,
                  foregroundColor: ImmersivePalette.ink,
                  title: EmbeddedNativeControlArea(
                    child: dtb.DragToMoveArea(
                      child: Container(
                        width: double.infinity,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          infoController.bangumiItem.nameCn == ''
                              ? infoController.bangumiItem.name
                              : infoController.bangumiItem.nameCn,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  automaticallyImplyLeading: false,
                  scrolledUnderElevation: 0.0,
                  leading: EmbeddedNativeControlArea(
                    child: ImmersiveIconBackdrop(
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: S.t('返回'),
                        onPressed: () => context.maybePop(),
                        icon: Icon(AnikumoIcons.arrow_back),
                      ),
                    ),
                  ),
                  actions: [
                    if (innerBoxIsScrolled)
                      EmbeddedNativeControlArea(
                        child: CollectButton(
                          bangumiItem: infoController.bangumiItem,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    // Batch 303 (#5): 前情提要, bounded by
                    // the watched episode count.
                    EmbeddedNativeControlArea(
                      child: ImmersiveIconBackdrop(
                        child: IconButton(
                          tooltip: S.t('前情提要'),
                          onPressed: () => EpisodeRecapSheet.show(
                            context,
                            bangumiItem: infoController.bangumiItem,
                            watchedEpisodes:
                                latestOnlineHistory(
                                  GStorage.histories.values,
                                  infoController.bangumiItem.id,
                                )?.lastWatchEpisode ??
                                0,
                          ),
                          icon: const Icon(AnikumoIcons.history_rounded),
                          style: IconButton.styleFrom(
                            foregroundColor: ImmersivePalette.ink,
                          ),
                        ),
                      ),
                    ),
                    // B328 (#19): AI 选集导演.
                    EmbeddedNativeControlArea(
                      child: ImmersiveIconBackdrop(
                        child: IconButton(
                          tooltip: S.t('AI 选集导演'),
                          onPressed: () => EpisodeDirectorSheet.show(
                            context,
                            bangumiItem: infoController.bangumiItem,
                            watchedEpisodes:
                                latestOnlineHistory(
                                  GStorage.histories.values,
                                  infoController.bangumiItem.id,
                                )?.lastWatchEpisode ??
                                0,
                          ),
                          icon: const Icon(AnikumoIcons.movie_filter_rounded),
                          style: IconButton.styleFrom(
                            foregroundColor: ImmersivePalette.ink,
                          ),
                        ),
                      ),
                    ),
                    // Batch 311 (#10): OP/ED theme songs + 识曲.
                    EmbeddedNativeControlArea(
                      child: ImmersiveIconBackdrop(
                        child: IconButton(
                          tooltip: S.t('主题曲'),
                          onPressed: () => ThemeSongsSheet.show(
                            context,
                            bangumiItem: infoController.bangumiItem,
                          ),
                          icon: const Icon(AnikumoIcons.music_note_rounded),
                          style: IconButton.styleFrom(
                            foregroundColor: ImmersivePalette.ink,
                          ),
                        ),
                      ),
                    ),
                    // Batch 305 (#23): add to comparison.
                    EmbeddedNativeControlArea(
                      child: ImmersiveIconBackdrop(
                        child: IconButton(
                          tooltip: S.t('加入对比'),
                          onPressed: () => addToCompare(
                            context,
                            compareEntryForAnime(infoController.bangumiItem),
                          ),
                          icon: const Icon(AnikumoIcons.balance_rounded),
                          style: IconButton.styleFrom(
                            foregroundColor: ImmersivePalette.ink,
                          ),
                        ),
                      ),
                    ),
                    EmbeddedNativeControlArea(
                      child: ImmersiveIconBackdrop(
                        child: InfoActionsMenu(
                          bangumiItem: infoController.bangumiItem,
                        ),
                      ),
                    ),
                    if (isDesktop() && !showWindowButton)
                      CloseButton(onPressed: () => windowManager.close()),
                    SizedBox(width: 8),
                  ],
                  toolbarHeight: kToolbarHeight + topOffset,
                  stretch: true,
                  centerTitle: false,
                  // Batch 292: taller hero so the full-bleed
                  // cover owns the first screen (was 308).
                  expandedHeight:
                      immersiveDetailHeroHeight(
                        MediaQuery.sizeOf(context).width,
                      ) +
                      kTextTabBarHeight +
                      topOffset,
                  collapsedHeight:
                      kTextTabBarHeight +
                      kToolbarHeight +
                      MediaQuery.paddingOf(context).top +
                      topOffset,
                  flexibleSpace: FlexibleSpaceBar(
                    collapseMode: CollapseMode.pin,
                    background: Observer(
                      builder: (context) {
                        final showBangumiInfoSkeleton =
                            _isShowingBangumiInfoSkeleton;
                        return Stack(
                          children: [
                            if (!showBangumiInfoSkeleton)
                              Positioned.fill(
                                bottom: kTextTabBarHeight,
                                child: IgnorePointer(
                                  child: _InfoHeaderBackground(
                                    imageUrl:
                                        infoController
                                            .bangumiItem
                                            .images['large'] ??
                                        '',
                                  ),
                                ),
                              ),
                            SafeArea(
                              bottom: false,
                              child: EmbeddedNativeControlArea(
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      kToolbarHeight,
                                      16,
                                      0,
                                    ),
                                    child: BangumiInfoCardV(
                                      bangumiItem: infoController.bangumiItem,
                                      isLoading: showBangumiInfoSkeleton,
                                      showRating: showRating,
                                      onRate: _openReviewEditor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  forceElevated: innerBoxIsScrolled,
                  bottom: TabBar(
                    controller: infoTabController,
                    isScrollable: true,
                    tabAlignment: TabAlignment.center,
                    dividerHeight: 0,
                    labelColor: ImmersivePalette.accent,
                    unselectedLabelColor: ImmersivePalette.muted,
                    indicatorColor: ImmersivePalette.accent,
                    tabs: _infoTabs
                        .map((name) => Tab(text: S.t(name)))
                        .toList(),
                    // Batch 149: no onTap interception anymore —
                    // 选集 is a real tab whose content (the
                    // embedded episode picker) switches in place
                    // below, like every other tab.
                  ),
                ),
              ),
            ];
          },
          body: Observer(
            builder: (context) {
              final showBangumiInfoSkeleton = _isShowingBangumiInfoSkeleton;
              return InfoTabView(
                tabController: infoTabController,
                bangumiItem: infoController.bangumiItem,
                commentsQueryTimeout: commentsQueryTimeout,
                commentsHasLoaded: commentsHasLoaded,
                charactersQueryTimeout: charactersQueryTimeout,
                charactersIsEmpty: charactersIsEmpty,
                staffQueryTimeout: staffQueryTimeout,
                staffIsEmpty: staffIsEmpty,
                loadMoreComments: loadMoreComments,
                loadCharacters: loadCharacters,
                loadStaff: loadStaff,
                commentsList: infoController.commentsList.toList(
                  growable: false,
                ),
                commentsIsLoading: commentsIsLoading,
                onWriteReview: _openReviewEditor,
                infoController: infoController,
                episodeTabIndex: _episodeTabIndex,
                hasPlugins: widget.pluginsController.pluginList.isNotEmpty,
                characterList: infoController.characterList,
                staffList: infoController.staffList,
                relationList: infoController.relationList,
                relationsIsLoading: infoController.relationsIsLoading,
                relationsQueryTimeout: infoController.relationsQueryTimeout,
                relationsHasLoaded: infoController.relationsHasLoaded,
                loadRelations: loadRelations,
                isLoading: showBangumiInfoSkeleton,
              );
            },
          ),
        ),
        // Batch 128: 选集 moved beside 概览 in the tab strip —
        // the floating button is back to just 开始观看.
        // Batch 292: it is the immersive primary action —
        // accent pill, labelled by watch history
        // （继续播放 第N集 / 立即播放）; the tap flow
        // (mini-player re-entry, source sheet) is unchanged.
        floatingActionButton: Builder(
          builder: (context) {
            final record = latestOnlineHistory(
              GStorage.histories.values,
              infoController.bangumiItem.id,
            );
            final episode = record?.lastWatchEpisode ?? 0;
            final label =
                immersiveDetailAction(episode) ==
                    ImmersiveHeroAction.resumeEpisode
                ? S.f('继续播放 第{}集', [episode])
                : S.t('立即播放');
            return FloatingActionButton.extended(
              tooltip: label,
              onPressed: _startWatching,
              backgroundColor: ImmersivePalette.accent,
              foregroundColor: ImmersivePalette.onAccent,
              label: Text(label),
              icon: const Icon(AnikumoIcons.play_arrow_rounded),
            );
          },
        ),
      ),
    );
  }
}

/// Batch 292: scheme-1 detail hero — the cover runs
/// full-bleed (no blur) under a bottom gradient into
/// the immersive background, with a top scrim so the
/// toolbar stays legible over bright artwork. The
/// info card (poster + meta + actions) overlays it.
class _InfoHeaderBackground extends StatelessWidget {
  const _InfoHeaderBackground({required this.imageUrl});

  final String imageUrl;

  @override
  Widget build(BuildContext context) {
    if (imageUrl.isEmpty) {
      return const ColoredBox(color: ImmersivePalette.background);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (width <= 0 || height <= 0) {
          return const SizedBox.shrink();
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: NetworkImgLayer(
                src: imageUrl,
                width: width,
                height: height,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
              ),
            ),
            // B340: near-opaque scrim behind the whole
            // title/metadata band (device screenshot:
            // bright cover washed the text out).
            const Positioned.fill(
              child: ImmersiveDetailScrim(
                topOpacity: 0.80,
                midOpacity: 0.66,
                bottomOpacity: 0.98,
                midStop: 0.40,
                bottomStart: 0.68,
              ),
            ),
          ],
        );
      },
    );
  }
}
