import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_modular/flutter_modular.dart';

import '../../models/novel_item.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import '../../services/novel/novel_source.dart';
import '../../services/novel/novel_sources.dart';
import '../../utils/error_message.dart';
import 'novel_widgets.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// Args for the /novel/category route.
typedef NovelCategoryArgs = ({
  String sourceId,
  NovelExploreCategory category,
});

/// Explore tab: the active source's categories as chips
/// over a paging grid.
class NovelExploreTab extends StatefulWidget {
  const NovelExploreTab({super.key});

  @override
  State<NovelExploreTab> createState() => _NovelExploreTabState();
}

class _NovelExploreTabState extends State<NovelExploreTab> {
  int _categoryIndex = 0;

  @override
  void initState() {
    super.initState();
    NovelSources.revision.addListener(_onRevision);
    NovelSource.kindsRevision.addListener(_onRevision);
    // Batch 173: kick off dynamic category resolution
    // for the active source (idempotent).
    NovelSources.activeOrNull()?.ensureExploreKinds();
  }

  @override
  void dispose() {
    NovelSources.revision.removeListener(_onRevision);
    NovelSource.kindsRevision.removeListener(_onRevision);
    super.dispose();
  }

  void _onRevision() {
    NovelSources.activeOrNull()?.ensureExploreKinds();
    if (mounted) setState(() => _categoryIndex = 0);
  }

  @override
  Widget build(BuildContext context) {
    final source = NovelSources.activeOrNull();
    if (source == null) {
      // Batch 59: no sources imported yet — an import
      // prompt, not an endless spinner.
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(S.t('还没有书源。到「书源」页签用你自己的 URL 链接导入后即可探索。')),
        ),
      );
    }
    // Batch 173: script-declared categories resolve
    // asynchronously — while they are in flight the
    // static reading is bogus, so show a spinner instead.
    if (source.hasDynamicExplore && !source.exploreKindsResolved) {
      return SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NovelSectionHeader(title: S.f('探索 · {}', [source.name])),
            const Expanded(child: Center(child: CircularProgressIndicator())),
          ],
        ),
      );
    }
    final categories = source.exploreCategories;
    // Fetchable categories in declared order; group
    // headers render as labels in the strip below.
    final items = [
      for (final c in categories)
        if (!c.isHeader) c,
    ];
    final selectedIndex =
        items.isEmpty ? 0 : _categoryIndex.clamp(0, items.length - 1);
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NovelSectionHeader(title: S.f('探索 · {}', [source.name])),
          if (items.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(S.t('这个源没有发现分类，用搜索找书吧')),
                ),
              ),
            )
          else ...[
            SizedBox(
              height: 40,
              child: ListView.separated(
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: categories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final category = categories[index];
                  if (category.isHeader) {
                    return Center(
                      child: Text(
                        category.title,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    );
                  }
                  final itemIndex = items.indexOf(category);
                  return ChoiceChip(
                    label: Text(category.title),
                    selected: itemIndex == selectedIndex,
                    onSelected: (_) =>
                        setState(() => _categoryIndex = itemIndex),
                  );
                },
              ),
            ),
            Expanded(
              child: NovelBookGrid(
                key: ValueKey(
                  'explore-${source.id}-${items[selectedIndex].url}',
                ),
                source: source,
                category: items[selectedIndex],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The /novel/category page: one source category as a grid.
class NovelCategoryPage extends StatelessWidget {
  const NovelCategoryPage({super.key, required this.args});

  final NovelCategoryArgs args;

  @override
  Widget build(BuildContext context) {
    final source = NovelSources.byId(args.sourceId);
    return Scaffold(
      appBar: AppBar(title: Text(args.category.title)),
      body: source == null
          ? GeneralEmptyState(
              icon: AnikumoIcons.find_in_page_outlined,
              title: S.t('书源不存在'),
            )
          : NovelBookGrid(source: source, category: args.category),
    );
  }
}

/// A paging book grid for one (source, category) with the
/// batch-27 failure contract: errors surface with a reason
/// and a retry; a failed load-more keeps what's on screen.
class NovelBookGrid extends StatefulWidget {
  const NovelBookGrid({
    super.key,
    required this.source,
    required this.category,
  });

  final NovelSource source;
  final NovelExploreCategory category;

  @override
  State<NovelBookGrid> createState() => _NovelBookGridState();
}

class _NovelBookGridState extends State<NovelBookGrid> {
  final List<NovelItem> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _errorText;
  int _page = 1;
  // Batch 348a: refresh/load-more race guard (see _loadMore).
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    _loadFirst();
  }

  Future<void> _loadFirst() async {
    final gen = ++_loadGen;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final items = await widget.source.explore(widget.category, page: 1);
      if (!mounted || gen != _loadGen) return;
      setState(() {
        final seen = <String>{};
        _items
          ..clear()
          ..addAll([
            for (final item in items)
              if (seen.add(item.storageKey)) item,
          ]);
        _page = 1;
        _loading = false;
        _hasMore = items.isNotEmpty;
      });
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
        _errorText = friendlyError(e);
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    // Batch 348a: a refresh landing while this page is in flight
    // reset _page to 1; appending the stale page then duplicated
    // entries and skipped page 2. Discard stale pages, and dedupe
    // overlapping pages from the source.
    final gen = _loadGen;
    setState(() => _loadingMore = true);
    try {
      final items = await widget.source.explore(
        widget.category,
        page: _page + 1,
      );
      if (!mounted || gen != _loadGen) return;
      setState(() {
        final seen = {for (final item in _items) item.storageKey};
        _items.addAll([
          for (final item in items)
            if (seen.add(item.storageKey)) item,
        ]);
        _page++;
        _hasMore = items.isNotEmpty;
      });
    } catch (_) {
      // Keep what's on screen; scrolling can retry.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      if (_errorText != null) {
        return NovelErrorState(message: _errorText!, onRetry: _loadFirst);
      }
      return GeneralEmptyState(
        icon: AnikumoIcons.inbox_rounded,
        title: S.t('这个分类暂时没有内容'),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.pixels >=
            notification.metrics.maxScrollExtent - 400) {
          _loadMore();
        }
        return false;
      },
      child: RefreshIndicator(
        onRefresh: _loadFirst,
        child: GridView.builder(
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          // Batch 73: columns follow the width (same
          // 3/5/6 ladder as the cross-search grids) — the
          // fixed 3-across layout turned landscape into
          // three oversized cards.
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: () {
              final width = MediaQuery.sizeOf(context).width;
              return width < 600 ? 3 : (width < 900 ? 5 : 6);
            }(),
            mainAxisSpacing: 16,
            crossAxisSpacing: 12,
            childAspectRatio: 0.52,
          ),
          itemCount: _items.length,
          itemBuilder: (context, index) => NovelRailCard(
            item: _items[index],
            width: double.infinity,
          ),
        ),
      ),
    );
  }
}


/// The /novel/source page (batch 37): one source's whole
/// catalogue at a glance — every explore category as its own
/// rail. Where the home sections' 「更多」 lands; the home
/// section itself only ever shows the selected category.
class NovelSourcePage extends StatelessWidget {
  const NovelSourcePage({super.key, required this.sourceId});

  final String sourceId;

  @override
  Widget build(BuildContext context) {
    // Batch 173: rebuild when dynamic categories land.
    return ValueListenableBuilder<int>(
      valueListenable: NovelSource.kindsRevision,
      builder: (context, _, _) => _buildPage(context),
    );
  }

  Widget _buildPage(BuildContext context) {
    final source = NovelSources.byId(sourceId);
    if (source == null) {
      return Scaffold(
        appBar: AppBar(),
        body: GeneralEmptyState(
          icon: AnikumoIcons.find_in_page_outlined,
          title: S.t('书源不存在'),
        ),
      );
    }
    source.ensureExploreKinds();
    final isActive = NovelSources.activeOrNull()?.id == source.id;
    final categories = source.exploreCategories;
    return Scaffold(
      appBar: AppBar(
        title: Text(source.name),
        actions: [
          if (!isActive)
            TextButton(
              onPressed: () => NovelSources.setActive(source.id),
              child: Text(S.t('切换到此源')),
            ),
        ],
      ),
      body: (source.hasDynamicExplore && !source.exploreKindsResolved)
          ? const Center(child: CircularProgressIndicator())
          : categories.isEmpty
              ? GeneralEmptyState(
                  icon: AnikumoIcons.explore_off_rounded,
                  title: S.t('这个源没有发现分类，用搜索找书吧'),
                )
              : ListView.builder(
                  scrollCacheExtent: const ScrollCacheExtent.pixels(700),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: categories.length,
                  itemBuilder: (context, index) {
                    final category = categories[index];
                    if (category.isHeader) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                        child: Text(
                          category.title,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      );
                    }
                    return _NovelCategoryRail(
                      source: source,
                      category: category,
                    );
                  },
                ),
    );
  }
}

/// One category rail on the source hub page: loads page 1
/// independently; failures stay local to the rail.
class _NovelCategoryRail extends StatefulWidget {
  const _NovelCategoryRail({required this.source, required this.category});

  final NovelSource source;
  final NovelExploreCategory category;

  @override
  State<_NovelCategoryRail> createState() => _NovelCategoryRailState();
}

class _NovelCategoryRailState extends State<_NovelCategoryRail> {
  List<NovelItem>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await widget.source.explore(widget.category);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NovelSectionHeader(
          title: widget.category.title,
          trailing: TextButton(
            onPressed: () => context.pushNamed(
              '/novel/category',
              arguments: (
                sourceId: widget.source.id,
                category: widget.category,
              ),
            ),
            child: Text(S.t('全部')),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    setState(() => _error = null);
                    _load();
                  },
                  child: Text(S.t('重试')),
                ),
              ],
            ),
          )
        else if (_items == null)
          const SizedBox(
            height: 120,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_items!.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(S.t('这个分类暂时没有内容')),
          )
        else
          SizedBox(
            height: 218,
            child: ListView.separated(
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _items!.length.clamp(0, 14),
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) =>
                  NovelRailCard(item: _items![index]),
            ),
          ),
      ],
    );
  }
}
