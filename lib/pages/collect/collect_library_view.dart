import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/widget/state_presentation.dart';
import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/bean/widget/anikumo_menu.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/collect/collect_layout.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/pages/collect/collect_library_query.dart';
import 'package:anikumo/services/collect/watch_progress.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/tv_big_screen.dart';
import 'package:anikumo/services/ui/wide_layout.dart';

part 'collect_library_card.dart';
part 'collect_library_controls.dart';

const _collectCategories = <CollectType?>[
  null,
  CollectType.watching,
  CollectType.planToWatch,
  CollectType.watched,
  CollectType.onHold,
  CollectType.abandoned,
];

class CollectLibraryView extends StatefulWidget {
  const CollectLibraryView({
    super.key,
    required this.entries,
    required this.showRating,
    required this.onOpen,
    required this.onChangeType,
    required this.canEdit,
    required this.layout,
    required this.onLayoutChanged,
    this.selectionMode = false,
    this.selectedIds = const {},
    this.onToggleSelect,
    this.onLongPressItem,
    this.watchedById = const {},
  });

  final List<CollectedBangumi> entries;

  /// Batch 286 (#22): bangumi id → furthest episode
  /// reached, for the cards' progress line. Empty when
  /// the host has no history data to offer.
  final Map<int, int> watchedById;
  final bool showRating;
  final ValueChanged<BangumiItem> onOpen;
  final void Function(BangumiItem, CollectType) onChangeType;
  final bool Function(BangumiItem) canEdit;
  final CollectLayout layout;
  final ValueChanged<CollectLayout> onLayoutChanged;

  /// Batch 283 (#22): multi-select mode, owned by the
  /// page. In selection mode a tap toggles instead of
  /// opening; outside it a long press asks the page to
  /// enter the mode with that item selected.
  final bool selectionMode;
  final Set<int> selectedIds;
  final ValueChanged<BangumiItem>? onToggleSelect;
  final ValueChanged<BangumiItem>? onLongPressItem;

  @override
  State<CollectLibraryView> createState() => _CollectLibraryViewState();
}

class _CollectLibraryViewState extends State<CollectLibraryView>
    with TickerProviderStateMixin {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _libraryFocus = FocusNode();
  // Keep tab animations alive when the category scroll view is replaced.
  final _categoriesKey = GlobalKey();
  late TabController _tabController;
  bool? _disableAnimations;
  final _scrollControllers = {
    for (final type in _collectCategories) type: ScrollController(),
  };
  PageStorageBucket _resultsStorage = PageStorageBucket();
  CollectSort _sort = CollectSort.recentlyChanged;
  // Batch 306 (#26): two-pane list + detail preview on
  // wide windows / unfolded foldables. Tapping a card
  // previews it in the detail pane; the pane's button
  // opens the real detail page. Narrow keeps tap-to-open.
  BangumiItem? _previewItem;
  bool _twoPaneActive = false;
  String _query = '';
  bool _searchExpanded = false;

  // The tapped tab while a tap animates, otherwise the dominant page so swipes
  // update mid-gesture. Tab switches rebuild nothing but its listeners.
  final _selectedType = ValueNotifier<CollectType?>(CollectType.watching);

  @override
  void initState() {
    super.initState();
    _selectedType.addListener(_libraryFocus.requestFocus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (_disableAnimations == disableAnimations) return;
    if (_disableAnimations != null) {
      _tabController.dispose();
    }
    _disableAnimations = disableAnimations;
    _tabController =
        TabController(
            length: _collectCategories.length,
            initialIndex: _collectCategories.indexOf(_selectedType.value),
            animationDuration: disableAnimations ? Duration.zero : null,
            vsync: this,
          )
          ..addListener(_syncSelectedType)
          ..animation!.addListener(_syncSelectedType);
  }

  void _syncSelectedType() {
    final index = _tabController.indexIsChanging
        ? _tabController.index
        : _tabController.animation!.value.round().clamp(
            0,
            _collectCategories.length - 1,
          );
    _selectedType.value = _collectCategories[index];
  }

  @override
  void didUpdateWidget(covariant CollectLibraryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layout != widget.layout) _resetResults();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _selectedType.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    _libraryFocus.dispose();
    for (final controller in _scrollControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _resetResults() {
    // Reset saved offsets for unmounted categories too.
    _resultsStorage = PageStorageBucket();
    for (final controller in _scrollControllers.values) {
      if (controller.hasClients) controller.jumpTo(0);
    }
  }

  void _focusSearch() {
    final controller = _scrollControllers[_selectedType.value]!;
    if (controller.hasClients) controller.jumpTo(0);
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _libraryFocus.requestFocus();
    _searchController.clear();
    setState(() {
      _searchExpanded = false;
      _query = '';
      _resetResults();
    });
  }

  void _search(String value) {
    setState(() {
      _query = value;
      _resetResults();
    });
  }

  @override
  Widget build(BuildContext context) {
    final query = CollectLibraryQuery(widget.entries, _query);
    final platform = Theme.of(context).platform;
    final mobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
      },
      child: Focus(
        focusNode: _libraryFocus,
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 600;
            final media = MediaQuery.of(context);
            _twoPaneActive = shouldUseTwoPane(
              width: constraints.maxWidth,
              hinge: verticalHingeBounds(media.displayFeatures, media.size),
            );
            final paged =
                mobile &&
                !_twoPaneActive &&
                MediaQuery.orientationOf(context) == Orientation.portrait &&
                constraints.maxHeight > 320;
            final width = constraints.maxWidth.clamp(0.0, 1560.0);
            final inset =
                (constraints.maxWidth - width) / 2 + (compact ? 16.0 : 32.0);
            final header = _header(query, compact: compact);
            return PageStorage(
              bucket: _resultsStorage,
              child: paged
                  ? Column(
                      children: [
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: inset),
                          child: header,
                        ),
                        Expanded(
                          child: TabBarView(
                            controller: _tabController,
                            children: [
                              for (final type in _collectCategories)
                                ValueListenableBuilder(
                                  valueListenable: _selectedType,
                                  builder: (context, selected, child) =>
                                      HeroMode(
                                        enabled: type == selected,
                                        child: child!,
                                      ),
                                  child: _results(query, type, inset: inset),
                                ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : ValueListenableBuilder(
                      valueListenable: _selectedType,
                      builder: (context, selected, _) => AdaptiveTwoPane(
                        list: _results(
                          query,
                          selected,
                          inset: inset,
                          header: header,
                        ),
                        detail: _previewPane(),
                      ),
                    ),
            );
          },
        ),
      ),
    );
  }

  Widget _header(CollectLibraryQuery query, {required bool compact}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _CollectCategories(
                key: _categoriesKey,
                controller: _tabController,
                selected: _selectedType,
                count: query.count,
              ),
            ),
            if (!compact)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 16),
                child: _countLabel(query),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            if (!compact)
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: _searchBar(),
                  ),
                ),
              )
            else
              Expanded(child: _countLabel(query)),
            const SizedBox(width: 12),
            _CollectSortMenu(
              value: _sort,
              showLabel: !compact,
              onChanged: (value) => setState(() {
                _sort = value;
                _resetResults();
              }),
            ),
            if (compact)
              IconButton(
                tooltip: _searchExpanded ? S.t('收起搜索') : S.t('搜索收藏'),
                isSelected: _searchExpanded,
                selectedIcon: const Icon(AnikumoIcons.search_off_rounded),
                icon: const Icon(AnikumoIcons.search_rounded),
                onPressed: _searchExpanded ? _closeSearch : _focusSearch,
              ),
            const SizedBox(width: 8),
            _CollectLayoutSwitch(
              value: widget.layout,
              onChanged: widget.onLayoutChanged,
            ),
          ],
        ),
        if (compact && _searchExpanded) ...[
          const SizedBox(height: 12),
          _searchBar(),
        ],
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _countLabel(CollectLibraryQuery query) => ValueListenableBuilder(
    valueListenable: _selectedType,
    builder: (context, selected, _) => Text(
      S.f('{} 部', [query.count(selected)]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _searchBar() => Semantics(
    label: S.t('搜索收藏'),
    child: SearchBar(
      controller: _searchController,
      focusNode: _searchFocus,
      leading: const Icon(AnikumoIcons.search_rounded, size: 22),
      trailing: [
        if (_query.isNotEmpty)
          IconButton(
            tooltip: S.t('清除搜索'),
            onPressed: () {
              _searchController.clear();
              _search('');
            },
            icon: const Icon(AnikumoIcons.close_rounded),
          ),
      ],
      elevation: const WidgetStatePropertyAll(0),
      backgroundColor: WidgetStatePropertyAll(
        Theme.of(context).colorScheme.surfaceContainerLow,
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16),
      ),
      constraints: const BoxConstraints(minHeight: 48),
      onChanged: _search,
      onSubmitted: (_) => _libraryFocus.requestFocus(),
    ),
  );

  Widget _results(
    CollectLibraryQuery query,
    CollectType? type, {
    required double inset,
    Widget? header,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final entries = query.results(type, _sort);
        final contentWidth = constraints.maxWidth - inset * 2;
        // Batch 72: slivers are built imperatively. The previous
        // collection-if/else chain was a trap: in a collection
        // literal, the trailing `else` of
        // `else if (type == null) for (...) if (...) ...[...]`
        // binds to the INNER `if`, not the outer chain — the
        // per-status pages got NO sliver at all (blank tab) and
        // the grouped "all" page re-appended the full list once
        // per non-matching status (the same entry rendered up to
        // five times while every count said 1).
        final slivers = <Widget>[
          if (header != null)
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              sliver: SliverToBoxAdapter(child: header),
            ),
        ];
        if (entries.isEmpty) {
          slivers.add(
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: _emptyState(query.count(null), type: type),
              ),
            ),
          );
        } else if (type == null) {
          // Batch 44: the 全部 tab is grouped by status — a group
          // head (status + count) over each non-empty status
          // block, in category order. Sorting within a block
          // follows the active sort, exactly as the flat list did.
          for (final groupType in const [
            CollectType.watching,
            CollectType.planToWatch,
            CollectType.watched,
            CollectType.onHold,
            CollectType.abandoned,
          ]) {
            final groupEntries = entries
                .where((entry) => entry.type == groupType.value)
                .toList();
            if (groupEntries.isEmpty) continue;
            slivers.add(
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 8, inset, 10),
                sliver: SliverToBoxAdapter(
                  child: _groupHeader(groupType, groupEntries.length),
                ),
              ),
            );
            slivers.add(
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, inset, 18),
                sliver: widget.layout == CollectLayout.cards
                    ? _grid(groupEntries, contentWidth, type: groupType)
                    : _list(groupEntries, contentWidth),
              ),
            );
          }
        } else {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                inset,
                0,
                inset,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: widget.layout == CollectLayout.cards
                  ? _grid(entries, contentWidth, type: type)
                  : _list(entries, contentWidth),
            ),
          );
        }
        return ScrollbarTheme(
          data: ScrollbarTheme.of(context).copyWith(crossAxisMargin: 0),
          child: CustomScrollView(
            key: PageStorageKey('collect-results-${type?.value ?? 'all'}'),
            controller: _scrollControllers[type],
            semanticChildCount: entries.length,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: slivers,
          ),
        );
      },
    );
  }

  Widget _groupHeader(CollectType groupType, int count) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(
          S.t(groupType.label),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          S.f('{} 部', [count]),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            height: 1,
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ],
    );
  }

  Widget _list(List<CollectedBangumi> entries, double contentWidth) {
    const spacing = 12.0;
    final textScale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      double.infinity,
    );
    final minWidth = 300 + 160 * (textScale - 1);
    final preferredWidth = 400 + 160 * (textScale - 1);
    final maxColumns = ((contentWidth + spacing) / (minWidth + spacing))
        .floor()
        .clamp(1, 12);
    final columns = ((contentWidth + spacing) / (preferredWidth + spacing))
        .ceil()
        .clamp(1, maxColumns);

    Widget tile(int index) => IndexedSemantics(
      index: index,
      child: _CollectListTile(
        key: ValueKey('collect-${entries[index].bangumiItem.id}'),
        entry: entries[index],
        progress: watchProgressFor(
          totalEpisodes: entries[index].bangumiItem.totalEpisodes,
          watchedEpisodes:
              widget.watchedById[entries[index].bangumiItem.id] ?? 0,
        ),
        showRating: widget.showRating,
        onOpen: () => _activate(entries[index].bangumiItem),
        onLongPress: () => _longPress(entries[index].bangumiItem),
        selected: widget.selectionMode
            ? widget.selectedIds.contains(entries[index].bangumiItem.id)
            : null,
        onChangeType: _changeTypeFor(entries[index]),
      ),
    );

    return SliverList.builder(
      itemCount: (entries.length + columns - 1) ~/ columns,
      addSemanticIndexes: false,
      itemBuilder: (context, row) {
        final first = row * columns;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: columns == 1
              ? tile(first)
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: spacing,
                    children: [
                      for (var column = 0; column < columns; column++)
                        Expanded(
                          child: first + column < entries.length
                              ? tile(first + column)
                              : const SizedBox(),
                        ),
                    ],
                  ),
                ),
        );
      },
    );
  }

  ValueChanged<CollectType>? _changeTypeFor(CollectedBangumi entry) =>
      widget.canEdit(entry.bangumiItem)
      ? (type) => widget.onChangeType(entry.bangumiItem, type)
      : null;

  Widget _grid(
    List<CollectedBangumi> entries,
    double contentWidth, {
    required CollectType? type,
  }) {
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final spacing = portrait ? (contentWidth < 600 ? 8.0 : 12.0) : 16.0;
    final scaler = MediaQuery.textScalerOf(context);
    final textScale = (scaler.scale(14) / 14).clamp(1.0, double.infinity);
    // B320 #1: TV big-screen mode uses a denser tile floor.
    final collectBigScreen = readSettingOrDefault(SettingsKeys.tvBigScreenMode);
    final baseMinWidth = contentWidth < 600
        ? 136.0
        : bigScreenMinTileWidth(enabled: collectBigScreen);
    final minWidth = baseMinWidth + 32 * (textScale - 1);
    // Batch 284 (#30): at 600dp and up the column count
    // follows the width by formula in BOTH orientations —
    // a portrait tablet no longer sits on the phone's
    // fixed 3 columns.
    final baseColumns = contentWidth >= 600
        ? ((contentWidth + spacing) / (minWidth + spacing)).floor().clamp(3, 8)
        : portrait
        ? 3
        : ((contentWidth + spacing) / (minWidth + spacing)).floor().clamp(1, 6);
    final columns = contentWidth >= 600 && collectBigScreen
        ? ((contentWidth + spacing) / (minWidth + spacing)).floor().clamp(3, 10)
        : baseColumns;
    final width = (contentWidth - spacing * (columns - 1)) / columns;
    return SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: spacing,
        mainAxisSpacing: portrait ? 12 : spacing,
        mainAxisExtent: _CollectPosterCard.extent(
          width,
          scaler,
          showRating: widget.showRating,
          showStatus: type == null,
        ),
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) => _CollectPosterCard(
        key: ValueKey('collect-${entries[index].bangumiItem.id}'),
        entry: entries[index],
        progress: watchProgressFor(
          totalEpisodes: entries[index].bangumiItem.totalEpisodes,
          watchedEpisodes:
              widget.watchedById[entries[index].bangumiItem.id] ?? 0,
        ),
        showRating: widget.showRating,
        showStatus: type == null,
        onOpen: () => _activate(entries[index].bangumiItem),
        onLongPress: () => _longPress(entries[index].bangumiItem),
        selected: widget.selectionMode
            ? widget.selectedIds.contains(entries[index].bangumiItem.id)
            : null,
        onChangeType: _changeTypeFor(entries[index]),
      ),
    );
  }

  /// Batch 283 (#22): in selection mode activation
  /// toggles; otherwise it opens, as before.
  void _activate(BangumiItem item) {
    if (widget.selectionMode) {
      widget.onToggleSelect?.call(item);
    } else if (_twoPaneActive) {
      setState(() => _previewItem = item);
    } else {
      widget.onOpen(item);
    }
  }

  /// Batch 306 (#26): detail pane for the two-pane
  /// layout — cover, meta and summary of the tapped
  /// entry, with the button that opens the full page.
  Widget _previewPane() {
    final item = _previewItem;
    final theme = Theme.of(context);
    if (item == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            S.t('点左侧作品在这里预览'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
    final watched = widget.watchedById[item.id];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: LayoutBuilder(
                builder: (context, constraints) => NetworkImgLayer(
                  src: item.images['large'] ?? item.images['common'] ?? '',
                  fallbackSrc: item.images['medium'],
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(title, style: theme.textTheme.headlineSmall),
          if (item.name.isNotEmpty && item.name != title) ...[
            const SizedBox(height: 4),
            Text(
              item.name,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.showRating && item.ratingScore > 0)
                Chip(label: Text('${item.ratingScore}')),
              if (item.airDate.isNotEmpty) Chip(label: Text(item.airDate)),
              if (watched != null && watched > 0)
                Chip(label: Text(S.f('看到第 {} 集', [watched]))),
              for (final tag in item.tags.take(6))
                Chip(
                  label: Text(
                    tag.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
          if (item.summary.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(item.summary, style: theme.textTheme.bodyMedium),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () => widget.onOpen(item),
            icon: const Icon(Icons.open_in_new_rounded),
            label: Text(S.t('查看详情')),
          ),
        ],
      ),
    );
  }

  void _longPress(BangumiItem item) {
    if (widget.selectionMode) {
      widget.onToggleSelect?.call(item);
    } else {
      widget.onLongPressItem?.call(item);
    }
  }

  Widget _emptyState(int matchCount, {required CollectType? type}) {
    final searching = _query.trim().isNotEmpty;
    final String title;

    if (searching) {
      title = matchCount > 0 ? S.t('当前分类没有匹配的番剧') : S.t('没有找到匹配的番剧');
    } else if (matchCount == 0) {
      title = S.t('还没有收藏的番剧');
    } else {
      title = switch (type) {
        CollectType.watching => S.t('还没有在追的番剧'),
        CollectType.planToWatch => S.t('还没有想看的番剧'),
        CollectType.watched => S.t('还没有看过的番剧'),
        CollectType.onHold => S.t('没有搁置的番剧'),
        CollectType.abandoned => S.t('没有弃追的番剧'),
        _ => S.t('还没有收藏的番剧'),
      };
    }
    return GeneralEmptyState(
      icon: searching
          ? AnikumoIcons.search_off_rounded
          : AnikumoIcons.video_library_outlined,
      // B376: empty library guides to discovery instead
      // of a bare title.
      title: !searching && matchCount == 0
          ? S.t('还没有收藏的番剧，去发现页挑一部追起来吧')
          : title,
      actions: [
        if (!searching)
          StateActionButton(
            onPressed: () => context.pushNamed('/tab/discover/'),
            text: S.t('去发现'),
          ),
      ],
    );
  }
}
