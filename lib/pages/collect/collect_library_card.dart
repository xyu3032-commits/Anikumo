part of 'collect_library_view.dart';

/// Batch 283 (#22): the multi-select check badge,
/// shared by the poster card and the list tile. Only
/// built while selection mode is on (selected != null
/// at the call sites).
Widget _selectionBadge(BuildContext context, bool selected) {
  final colors = Theme.of(context).colorScheme;
  return Container(
    width: 26,
    height: 26,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: selected
          ? colors.primary
          : colors.surface.withValues(alpha: 0.85),
      border: Border.all(
        color: selected ? colors.primary : colors.outline,
        width: 2,
      ),
    ),
    child: selected
        ? Icon(
            AnikumoIcons.check_rounded,
            size: 15,
            color: colors.onPrimary,
          )
        : null,
  );
}

/// Batch 286 (#22): the watch-progress line for a
/// collect card, or null when nothing has been watched.
/// The percent form only appears when a total episode
/// count is known; locally it never is (BangumiItem
/// carries none), so cards normally show 已看 N 集.
String? _progressLabel(WatchProgress progress) {
  if (progress.watchedEpisodes <= 0) return null;
  final percent = progress.percent;
  final total = progress.totalEpisodes;
  if (percent != null && total != null) {
    return S.f('已看 {} / {} 集 · {}%', [progress.watchedEpisodes, total, percent]);
  }
  return S.f('已看 {} 集', [progress.watchedEpisodes]);
}

class _CollectPosterCard extends StatelessWidget {
  const _CollectPosterCard({
    super.key,
    required this.entry,
    required this.progress,
    required this.showRating,
    required this.showStatus,
    required this.onOpen,
    required this.onChangeType,
    this.onLongPress,
    this.selected,
  });

  final CollectedBangumi entry;

  /// Batch 286 (#22): watch progress for this entry.
  final WatchProgress progress;
  final bool showRating;
  final bool showStatus;
  final VoidCallback onOpen;
  final ValueChanged<CollectType>? onChangeType;
  final VoidCallback? onLongPress;

  /// Null outside selection mode; otherwise whether
  /// this entry is in the batch selection.
  final bool? selected;

  static const _coverRatio = 0.65;
  static bool _isCompact(double width) => width < 160;
  static double _titleHeight(TextScaler scaler, {bool compact = false}) =>
      (scaler.scale(compact ? 13 : 14) * 2.7).ceilToDouble();
  static double _detailsHeight(TextScaler scaler) =>
      (scaler.scale(12) * 1.4).ceilToDouble();
  static double _statusHeight(TextScaler scaler) =>
      (scaler.scale(11) * 1.4).ceilToDouble();
  static bool _stackCompactActions(double width, TextScaler scaler,
          {required bool showRating, required bool showStatus}) =>
      (showRating && scaler.scale(12) * 2.5 > width - 56) ||
      (showStatus && scaler.scale(11) * 2 > width - 56);
  static double _compactActionsHeight(double width, TextScaler scaler,
      {required bool showRating, required bool showStatus}) {
    final detailsHeight = (showRating ? _detailsHeight(scaler) : 0.0) +
        (showStatus ? _statusHeight(scaler) : 0.0) +
        (showRating && showStatus ? 2.0 : 0.0);
    return _stackCompactActions(width, scaler,
            showRating: showRating, showStatus: showStatus)
        ? detailsHeight + 48
        : detailsHeight.clamp(48.0, double.infinity);
  }

  static double extent(double width, TextScaler scaler,
      {required bool showRating, required bool showStatus}) {
    final footerHeight = _isCompact(width)
        ? 12 +
            _titleHeight(scaler, compact: true) +
            _compactActionsHeight(width, scaler,
                showRating: showRating, showStatus: showStatus)
        : 16 +
            (_titleHeight(scaler) +
                    (showRating || showStatus ? 4 + _detailsHeight(scaler) : 0))
                .clamp(48.0, double.infinity);
    return width / _coverRatio + footerHeight;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final item = entry.bangumiItem;
    final title = CollectLibraryQuery.titleOf(entry);
    final year = DateTime.tryParse(item.airDate)?.year;
    final type = CollectType.fromValue(entry.type);
    final hasRating = showRating && item.ratingScore > 0;
    final showDetails = showStatus || showRating;
    final progressLabel = _progressLabel(progress);

    Widget detailLine(String value, {bool status = false}) => SizedBox(
          height: status ? _statusHeight(scaler) : _detailsHeight(scaler),
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: status ? 11 : 12,
              height: 1.4,
              color: colors.onSurfaceVariant,
            ),
          ),
        );

    return LayoutBuilder(builder: (context, constraints) {
      final compact = _isCompact(constraints.maxWidth);
      final titleBlock = ExcludeSemantics(
        child: SizedBox(
          height: _titleHeight(scaler, compact: compact),
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: compact ? 13 : 14,
              height: 1.35,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
      final detailsBlock = ExcludeSemantics(
        child: compact
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showRating)
                    detailLine(
                        hasRating ? item.ratingScore.toStringAsFixed(1) : ''),
                  if (showStatus) ...[
                    if (showRating) const SizedBox(height: 2),
                    detailLine(
                      [
                        S.t(type.label),
                        ?progressLabel,
                      ].join(' · '),
                      status: true,
                    ),
                  ],
                ],
              )
            : detailLine([
                if (hasRating) S.f('{} 分', [item.ratingScore.toStringAsFixed(1)]),
                if (showStatus) S.t(type.label),
                ?progressLabel,
              ].join(' · ')),
      );
      final menu = _CollectEntryMenu(entry: entry, onChanged: onChangeType);
      final footer = compact
          ? Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: titleBlock,
                  ),
                  SizedBox(
                    height: _compactActionsHeight(constraints.maxWidth, scaler,
                        showRating: showRating, showStatus: showStatus),
                    child: _stackCompactActions(constraints.maxWidth, scaler,
                            showRating: showRating, showStatus: showStatus)
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                child: detailsBlock,
                              ),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: menu,
                              ),
                            ],
                          )
                        : Padding(
                            padding: const EdgeInsetsDirectional.only(start: 8),
                            child: Row(
                              children: [Expanded(child: detailsBlock), menu],
                            ),
                          ),
                  ),
                ],
              ),
            )
          : Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 0, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        titleBlock,
                        if (showDetails) ...[
                          const SizedBox(height: 4),
                          detailsBlock,
                        ],
                      ],
                    ),
                  ),
                  menu,
                ],
              ),
            );

      return Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(compact ? 16 : 20),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          label: [
            title,
            S.t(type.label),
            if (year != null) S.f('{} 年', [year]),
            if (hasRating) S.f('{} 分', [item.ratingScore.toStringAsFixed(1)]),
            ?progressLabel,
          ].join('，'),
          child: InkWell(
            onTap: onOpen,
            onLongPress: onLongPress,
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ExcludeSemantics(
                      child: AspectRatio(
                        aspectRatio: _coverRatio,
                        child: _CollectCover(item: item),
                      ),
                    ),
                    Expanded(child: footer),
                  ],
                ),
                if (selected != null)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: _selectionBadge(context, selected!),
                  ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _CollectListTile extends StatelessWidget {
  const _CollectListTile({
    super.key,
    required this.entry,
    required this.progress,
    required this.showRating,
    required this.onOpen,
    required this.onChangeType,
    this.onLongPress,
    this.selected,
  });

  final CollectedBangumi entry;

  /// Batch 286 (#22): watch progress for this entry.
  final WatchProgress progress;
  final bool showRating;
  final VoidCallback onOpen;
  final ValueChanged<CollectType>? onChangeType;
  final VoidCallback? onLongPress;

  /// Null outside selection mode; otherwise whether
  /// this entry is in the batch selection.
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final item = entry.bangumiItem;
    final title = CollectLibraryQuery.titleOf(entry);
    final airDate = DateTime.tryParse(item.airDate);
    final metadata = [
      if (airDate != null) S.f('{} 年', [airDate.year]),
      if (showRating && item.ratingScore > 0)
        S.f('{} 分', [item.ratingScore.toStringAsFixed(1)]),
    ];
    final progressLabel = _progressLabel(progress);

    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Isolate menu focus and taps from card navigation.
          Positioned.fill(
            child: Semantics(
              button: true,
              label: [title, ...metadata].join('，'),
              child: InkWell(onTap: onOpen, onLongPress: onLongPress),
            ),
          ),
          if (selected != null)
            Positioned(
              top: 10,
              left: 10,
              child: _selectionBadge(context, selected!),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: IgnorePointer(
                    child: SizedBox(
                      width: 80,
                      height: 120,
                      child: _CollectCover(
                        item: item,
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(
                        child: IgnorePointer(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 76),
                            child: Padding(
                              padding: const EdgeInsets.only(top: 4, bottom: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      height: 1.35,
                                    ),
                                  ),
                                  if (metadata.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        metadata.join('  ·  '),
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  // Batch 286 (#22): progress
                                  // line, with a thin bar when
                                  // a percent is known.
                                  if (progressLabel != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            progressLabel,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                          if (progress.percent != null) ...[
                                            const SizedBox(height: 4),
                                            LinearProgressIndicator(
                                              value:
                                                  progress.percent! / 100,
                                              minHeight: 3,
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      _CollectEntryMenu(
                        entry: entry,
                        onChanged: onChangeType,
                        showStatusLabel: true,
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
  }
}

class _CollectCover extends StatelessWidget {
  const _CollectCover({
    required this.item,
    this.borderRadius,
  });
  final BangumiItem item;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => Hero(
          tag: item.id,
          transitionOnUserGestures: true,
          flightShuttleBuilder: NetworkImgLayer.heroFlightShuttleBuilder,
          child: NetworkImgLayer(
            src: item.images['large'] ?? item.images['common'] ?? '',
            fallbackSrc: item.images['medium'],
            width: constraints.maxWidth,
            height: constraints.maxHeight,
            borderRadius: borderRadius,
          ),
        ),
      );
}

class _CollectEntryMenu extends StatelessWidget {
  const _CollectEntryMenu({
    required this.entry,
    required this.onChanged,
    this.showStatusLabel = false,
  });
  final CollectedBangumi entry;
  final ValueChanged<CollectType>? onChanged;
  final bool showStatusLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final type = CollectType.fromValue(entry.type);
    final title = CollectLibraryQuery.titleOf(entry);
    return AnikumoMenuButton(
      enabled: onChanged != null,
      style: MenuStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(showStatusLabel ? 16 : 20),
        )),
      ),
      menuChildren: [
        for (final status
            in CollectType.values.where((type) => type.isCollected))
          AnikumoMenuItem(
            selected: status == type,
            onPressed: onChanged == null || status == type
                ? null
                : () => onChanged!(status),
            label: S.t(status.label),
          ),
        const Divider(indent: 16, endIndent: 16),
        AnikumoMenuItem(
          onPressed:
              onChanged == null ? null : () => onChanged!(CollectType.none),
          label: S.t('取消收藏'),
          destructive: true,
        ),
      ],
      builder: (context, toggle) {
        return showStatusLabel
            ? Tooltip(
                message: S.f('调整《{}》的观看状态', [title]),
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 12, 0),
                  ),
                  onPressed: toggle,
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(AnikumoIcons.expand_more_rounded, size: 18),
                  label: Text(S.t(type.label)),
                ),
              )
            : IconButton(
                tooltip: S.f('管理《{}》 · {}', [title, S.t(type.label)]),
                onPressed: toggle,
                style: IconButton.styleFrom(
                  foregroundColor: colors.onSurfaceVariant,
                  minimumSize: const Size(48, 48),
                  visualDensity: VisualDensity.standard,
                ),
                icon: const Icon(AnikumoIcons.more_horiz_rounded, size: 20),
              );
      },
    );
  }
}
