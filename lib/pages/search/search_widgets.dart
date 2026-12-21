part of 'search_page.dart';

const _searchSortLabels = {
  'heat': '热度',
  'rank': '排名',
  'score': '评分',
  'match': '匹配',
};

String _sortLabel(String sort) => S.t(_searchSortLabels[sort] ?? '热度');

String _filterSummary(SearchFilterState state) => [
      ...state.tags,
      if (state.season.isNotEmpty) state.season,
      if (state.season.isEmpty && state.dateRange != null)
        S.f('{} 至 {}', [state.dateRange!.start, state.dateRange!.end]),
      if (state.scoreRange?.isValid == true)
        S.f('评分 {}', [state.scoreRange!.toToken()]),
      if (state.rankRange?.isValid == true)
        S.f('排名 {}', [state.rankRange!.toToken()]),
      if (state.weekdays.isNotEmpty)
        state.weekdays.map((day) => S.t('周${'一二三四五六日'[day - 1]}')).join(S.t('、')),
    ].join(' · ');

String _readableQuery(String query) {
  final state = SearchParser(query).toFilterState();
  final summary = _filterSummary(state);
  return [
    if (state.keyword.isNotEmpty) state.keyword,
    if (state.id.isNotEmpty) S.f('条目 {}', [state.id]),
    if (summary.isNotEmpty) summary,
    if (state.sort != 'heat') S.f('{}排序', [_sortLabel(state.sort)]),
  ].join(' · ');
}

class _SearchSortMenu extends StatelessWidget {
  const _SearchSortMenu({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnikumoMenuButton(
      animated: true,
      menuChildren: [
        for (final sort in _searchSortLabels.entries)
          AnikumoMenuItem(
            label: S.f('按{}排序', [S.t(sort.value)]),
            selected: sort.key == value,
            onPressed: () => onChanged(sort.key),
          ),
      ],
      builder: (context, toggle) => Tooltip(
        message: S.t('排序方式'),
        child: TextButton.icon(
          onPressed: toggle,
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.onSurfaceVariant,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          ),
          iconAlignment: IconAlignment.end,
          icon: const Icon(AnikumoIcons.keyboard_arrow_down_rounded, size: 20),
          label: Text(_sortLabel(value)),
        ),
      ),
    );
  }
}

class _SearchResultGrid extends StatelessWidget {
  const _SearchResultGrid({
    required this.items,
    required this.width,
    required this.showRating,
  });

  final List<BangumiItem> items;
  final double width;
  final bool showRating;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final titleStyle = textTheme.titleSmall!
        .copyWith(fontWeight: FontWeight.w600, height: 1.4);

    double textHeight(String text, TextStyle style) {
      // Measure with nonlinear accessibility scaling.
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout();
      final height = painter.height.ceilToDouble();
      painter.dispose();
      return height;
    }

    final titleHeight = textHeight('番剧\n番剧', titleStyle);
    final metadataHeight = math.max(_SearchResultCard.ratingIconSize,
        textHeight('0.0 0000', textTheme.labelMedium!));
    final columns = math.max(2, (width / 180).floor());
    final cardWidth = (width - (columns - 1) * 12) / columns;

    return SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 12,
          mainAxisSpacing: 20,
          mainAxisExtent: cardWidth / _SearchResultCard.coverAspectRatio +
              titleHeight +
              metadataHeight +
              _SearchResultCard.titleSpacing +
              _SearchResultCard.metadataSpacing +
              6),
      itemCount: items.length,
      itemBuilder: (_, index) => _SearchResultCard(
          item: items[index],
          showRating: showRating,
          titleHeight: titleHeight,
          titleStyle: titleStyle),
    );
  }
}

class _SearchResultCard extends StatelessWidget {
  const _SearchResultCard({
    required this.item,
    required this.showRating,
    required this.titleHeight,
    required this.titleStyle,
  });

  static const coverAspectRatio = 0.7;
  static const titleSpacing = 10.0;
  static const metadataSpacing = 4.0;
  static const ratingIconSize = 14.0;

  final BangumiItem item;
  final bool showRating;
  final double titleHeight;
  final TextStyle titleStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
    final year = item.airDate.length >= 4 ? item.airDate.substring(0, 4) : '';
    return Material(
      type: MaterialType.transparency,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
          onTap: () {
            if (TapDebouncer.accept('info:${item.id}')) {
              context.pushNamed('/info/', arguments: item);
            }
          },
          // Batch 305 (#23): long-press adds to comparison.
          onLongPress: () =>
              addToCompare(context, compareEntryForAnime(item)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: coverAspectRatio,
                  child: LayoutBuilder(
                      builder: (_, constraints) => NetworkImgLayer(
                            src: item.images['large'] ??
                                item.images['common'] ??
                                '',
                            width: constraints.maxWidth,
                            height: constraints.maxHeight,
                          )),
                )),
            const SizedBox(height: titleSpacing),
            SizedBox(
                height: titleHeight,
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                )),
            const SizedBox(height: metadataSpacing),
            Row(children: [
              if (showRating && item.ratingScore > 0) ...[
                Icon(AnikumoIcons.star_rounded,
                    size: ratingIconSize, color: theme.colorScheme.primary),
                const SizedBox(width: 3),
                Text(item.ratingScore.toStringAsFixed(1),
                    style: theme.textTheme.labelMedium),
                const SizedBox(width: 10),
              ],
              Expanded(
                  child: Text(year,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant))),
            ]),
          ])),
    );
  }
}

class _SearchLoadingState extends StatelessWidget {
  const _SearchLoadingState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Batch 110: skeleton cover blocks in the result
    // geometry instead of a lone spinner.
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(children: [
          Semantics(
              liveRegion: true,
              child: Text(S.t('正在搜索番剧'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700))),
          const SizedBox(height: 20),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 16,
              crossAxisSpacing: 12,
              childAspectRatio: 0.52,
            ),
            itemCount: 9,
            itemBuilder: (context, index) => const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: VioletSkeleton(radius: 14)),
                SizedBox(height: 6),
                VioletSkeleton(height: 10, radius: 5),
                SizedBox(height: 4),
                VioletSkeleton(height: 10, width: 44, radius: 5),
              ],
            ),
          ),
        ]));
  }
}
