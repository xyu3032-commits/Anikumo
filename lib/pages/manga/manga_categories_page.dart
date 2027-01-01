import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:anikumo/bean/theme/violet_glass.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/pages/manga/manga_loading_widgets.dart';
import 'package:anikumo/pages/manga/manga_widgets.dart';
import 'package:anikumo/services/manga/manga_category_utils.dart';
import 'package:anikumo/services/manga/manga_engine_extras.dart';
import 'package:anikumo/services/manga/manga_load_governor.dart';
import 'package:anikumo/services/manga/manga_search_utils.dart';
import 'package:anikumo/services/manga/manga_source.dart';
import 'package:anikumo/services/manga/manga_sources.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/utils/error_message.dart';

/// 分类 tab — MangaDex tags grouped the way the source groups them
/// （题材 / 主题 / 形式 / 内容）, Venera's Categories page shape.
class MangaCategoriesTab extends StatefulWidget {
  const MangaCategoriesTab({super.key});

  @override
  State<MangaCategoriesTab> createState() => _MangaCategoriesTabState();
}

class _MangaCategoriesTabState extends State<MangaCategoriesTab> {
  // Batch 14: categories from EVERY source at once, grouped by
  // source (then by the source's own tag groups), so rich
  // category sets （恋爱 / 后宫 / 热血 …) are all reachable from
  // this one page.
  Map<String, List<MangaTag>> _tagsBySource = const {};
  bool _loading = true;
  // B403: sources whose full tag list the user expanded
  // past the virtualization window.
  final Set<String> _expandedSources = {};
  String _tagQuery = '';

  @override
  void initState() {
    super.initState();
    _load();
    MangaSources.revision.addListener(_load);
  }

  @override
  void dispose() {
    MangaSources.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final sources = MangaSources.all();
    // B403: category loads go through the shared limiter
    // (was an unbounded Future.wait over every source).
    final results = await MangaConcurrencyLimiter(3).mapAll([
      for (final source in sources)
        () => source
            .tags()
            .timeout(const Duration(seconds: 20))
            .catchError((_) => const <MangaTag>[]),
    ]);
    if (!mounted) return;
    setState(() {
      _tagsBySource = {
        for (var i = 0; i < sources.length; i++) sources[i].id: results[i],
      };
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sources = MangaSources.all();
    final activeId = MangaSources.activeOrNull()?.id ?? '';
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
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
                  S.t('分类'),
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              onChanged: (v) => setState(() => _tagQuery = v),
              decoration: InputDecoration(
                hintText: S.t('搜索分类标签'),
                prefixIcon: const Icon(Icons.search, size: 20),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? MangaSkeletonGrid(
                    columns:
                        GStorage.getSetting(SettingsKeys.mangaGridColumns),
                    stage: MangaLoadStage.parse,
                  )
                : ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
                    padding: const EdgeInsets.fromLTRB(
                      StyleString.pagePadding,
                      4,
                      StyleString.pagePadding,
                      StyleString.sectionSpace,
                    ),
                    children: [
                      for (final source in sources) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 18, bottom: 2),
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  source.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (source.id == activeId)
                                Chip(
                                  label: Text(S.t('当前源')),
                                  visualDensity: VisualDensity.compact,
                                  side: BorderSide.none,
                                  backgroundColor:
                                      theme.colorScheme.secondaryContainer,
                                )
                              else
                                TextButton(
                                  onPressed: () =>
                                      MangaSources.setActive(source.id),
                                  child: Text(S.t('切换到此源')),
                                ),
                            ],
                          ),
                        ),
                        ..._sourceGroups(context, source),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  List<Widget> _sourceGroups(BuildContext context, MangaSource source) {
    final theme = Theme.of(context);
    final tags = _tagsBySource[source.id] ?? const <MangaTag>[];
    if (tags.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            S.t('该源没有分类列表'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ];
    }
    var visible = filterMangaTags(tags, _tagQuery);
    // B403: virtualization window — a source with thousands
    // of tags used to build every chip in the ListView
    // children. Render the window (96 + 24 overscan) and
    // offer expand-all; searching bypasses the cap so a
    // matched tag is never hidden behind it.
    final window = mangaVirtualWindow(
      total: visible.length,
      firstVisible: 0,
      visibleCount: 96,
      overscan: 24,
    );
    final capped = _tagQuery.trim().isEmpty &&
        !_expandedSources.contains(source.id) &&
        window.end < visible.length;
    if (capped) visible = visible.sublist(window.start, window.end);
    if (visible.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            S.t('没有匹配的分类标签'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ];
    }
    return [
      for (final group in groupMangaTags(visible)) ...[
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 8),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 14,
                decoration: BoxDecoration(
                  gradient: VioletGlass.gradient,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                S.f('{}（{}）', [group.label, group.tags.length]),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in group.tags)
              ActionChip(
                label: Text(
                  tag.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: () => context.pushNamed(
                  '/manga/category',
                  arguments: MangaCategoryArgs(source: source, tag: tag),
                ),
              ),
          ],
        ),
      ],
      if (capped)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: OutlinedButton(
            onPressed: () =>
                setState(() => _expandedSources.add(source.id)),
            child: Text(S.f('展开全部 {} 个结果', [tags.length])),
          ),
        ),
    ];
  }
}

/// Route arguments for a category browse: the tag plus the
/// source it belongs to (categories are per-source).
class MangaCategoryArgs {
  const MangaCategoryArgs({required this.source, required this.tag});

  final MangaSource source;
  final MangaTag tag;
}

/// All manga carrying one tag, paged.
class MangaCategoryPage extends StatefulWidget {
  const MangaCategoryPage({super.key, required this.args});

  final MangaCategoryArgs args;

  MangaTag get tag => args.tag;

  @override
  State<MangaCategoryPage> createState() => _MangaCategoryPageState();
}

class _MangaCategoryPageState extends State<MangaCategoryPage> {
  static const _pageSize = 24;
  final List<MangaItem> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  // Batch 188: two consecutive dud pages end the list,
  // not one (see MangaEndOfList).
  final _endOfList = MangaEndOfList();
  bool _loadMoreFailed = false;
  String? _errorText;

  /// Batch 90: explicit next-page counter — the same
  /// false-end fix as the explore grid (a short page is the
  /// source's page size, not the end of the listing).
  int _nextPage = 2;

  // Batch 348a: refresh/load-more race guard (see _loadMore).
  int _loadGen = 0;

  // B401: sort + status filter over loaded items, persisted.
  MangaItemSort _sort = MangaItemSort.source;
  String _statusFilter = '';

  List<MangaItem> get _displayed => sortMangaItems(
        MangaItemFilter(
          statuses: _statusFilter.isEmpty ? const {} : {_statusFilter},
        ).apply(_items),
        _sort,
      );

  @override
  void initState() {
    super.initState();
    try {
      final savedSort = GStorage.getSetting(SettingsKeys.mangaCategorySort);
      _sort = MangaItemSort.values.firstWhere(
        (v) => v.name == savedSort,
        orElse: () => MangaItemSort.source,
      );
      _statusFilter =
          GStorage.getSetting(SettingsKeys.mangaCategoryStatusFilter);
    } catch (_) {}
    _loadFirst();
  }

  // Batch 27: same missing-failure-path fix as the explore
  // tab — a throwing byTag left this page spinning forever.
  // Batch 95: and a hard 30 s cap — a byTag queued behind a
  // wedged engine call (per-source serialization; the
  // engine's own cap starts only at the head of the queue)
  // otherwise spins for minutes on some tags. A timeout
  // lands in the same error state as a throw, with retry.
  Future<void> _loadFirst() async {
    final gen = ++_loadGen;
    try {
      final items = await widget.args.source
          .byTag(widget.tag.id,
              tagName: widget.tag.name,
              limit: _pageSize,
              itemType: widget.tag.itemType)
          .timeout(const Duration(seconds: 30));
      if (!mounted || gen != _loadGen) return;
      setState(() {
        final seen = <String>{};
        _items
          ..clear()
          ..addAll([
            for (final item in items)
              if (seen.add(item.storageKey)) item,
          ]);
        _loading = false;
        _errorText = null;
        _nextPage = 2;
        _endOfList.reset();
        _loadMoreFailed = false;
        _hasMore = items.isNotEmpty;
      });
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
        if (_items.isEmpty) _errorText = friendlyError(e);
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    // Batch 348a: discard a page fetched before a refresh reset
    // _nextPage (appending it skipped the refreshed page 2).
    final gen = _loadGen;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    try {
      final items = await widget.args.source
          .byTag(
            widget.tag.id,
            tagName: widget.tag.name,
            limit: _pageSize,
            page: _nextPage,
            itemType: widget.tag.itemType,
          )
          .timeout(const Duration(seconds: 30));
      if (!mounted || gen != _loadGen) return;
      final additions = mergeMangaPageAdditions(_items, items);
      setState(() {
        _items.addAll(additions);
        _hasMore = _endOfList.record(addedNew: additions.isNotEmpty);
        _nextPage++;
      });
    } catch (_) {
      // Keep what's on screen; the footer offers the retry.
      if (mounted) setState(() => _loadMoreFailed = true);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final columns = GStorage.getSetting(SettingsKeys.mangaGridColumns);
    final displayed = _displayed;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.tag.displayName),
        actions: [
          PopupMenuButton<MangaItemSort>(
            icon: const Icon(Icons.sort),
            tooltip: S.t('排序'),
            initialValue: _sort,
            onSelected: (sort) {
              setState(() => _sort = sort);
              GStorage.putSetting(
                SettingsKeys.mangaCategorySort,
                sort.name,
              );
            },
            itemBuilder: (context) => [
              for (final (sort, label) in [
                (MangaItemSort.source, S.t('源站顺序')),
                (MangaItemSort.titleAsc, S.t('标题 A-Z')),
                (MangaItemSort.titleDesc, S.t('标题 Z-A')),
                (MangaItemSort.yearDesc, S.t('年份新到旧')),
                (MangaItemSort.yearAsc, S.t('年份旧到新')),
                (MangaItemSort.authorAsc, S.t('作者 A-Z')),
              ])
                PopupMenuItem(value: sort, child: Text(label)),
            ],
          ),
        ],
      ),
      body: _loading
          ? MangaSkeletonGrid(
              columns: columns,
              stage: MangaLoadStage.connect,
              sourceName: widget.args.source.name,
              onCancel: () => setState(() {
                _loadGen++;
                _loading = false;
                if (_items.isEmpty) _errorText = S.t('已取消加载');
              }),
            )
          : _items.isEmpty && _errorText != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(32, 0, 32, 12),
                        child: Text(
                          _errorText!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _loading = true;
                            _errorText = null;
                          });
                          _loadFirst();
                        },
                        child: Text(S.t('加载失败，点这里重试')),
                      ),
                    ],
                  ),
                )
              : _items.isEmpty
              ? Center(child: Text(S.t('这个分类下暂时没有漫画')))
              : Column(
                  children: [
                    SizedBox(
                      height: 44,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          for (final (value, label) in [
                            ('', S.t('全部状态')),
                            ('ongoing', S.t('连载中')),
                            ('completed', S.t('已完结')),
                            ('hiatus', S.t('休刊')),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(label),
                                selected: _statusFilter == value,
                                onSelected: (_) {
                                  setState(() => _statusFilter = value);
                                  GStorage.putSetting(
                                    SettingsKeys.mangaCategoryStatusFilter,
                                    value,
                                  );
                                },
                              ),
                            ),
                          if (_statusFilter.isNotEmpty)
                            Center(
                              child: Text(
                                S.f('筛选后 {} 部', [displayed.length]),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: displayed.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(S.t('筛选后没有漫画')),
                                  if (_hasMore) ...[
                                    const SizedBox(height: 10),
                                    OutlinedButton(
                                      onPressed:
                                          _loadingMore ? null : _loadMore,
                                      child: Text(_loadingMore
                                          ? S.t('正在加载更多…')
                                          : S.t('加载更多继续找')),
                                    ),
                                  ],
                                ],
                              ),
                            )
                          : NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    // Batch 16: prefetch the next page before the
                    // end (was a manual button only).
                    if (_hasMore &&
                        !_loadingMore &&
                        notification.metrics.pixels >=
                            notification.metrics.maxScrollExtent - 320) {
                      _loadMore();
                    }
                    return false;
                  },
                  child: GridView.builder(
                  scrollCacheExtent: const ScrollCacheExtent.pixels(500),
                  padding: const EdgeInsets.fromLTRB(
                    StyleString.pagePadding,
                    12,
                    StyleString.pagePadding,
                    StyleString.sectionSpace,
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.52,
                  ),
                  itemCount: displayed.length +
                      ((_hasMore ||
                              _loadingMore ||
                              _loadMoreFailed ||
                              _items.length >= _pageSize)
                          ? 1
                          : 0),
                  itemBuilder: (context, index) {
                    if (index == displayed.length) {
                      return Center(
                        child: MangaListFooter(
                          loadingMore: _loadingMore,
                          loadMoreFailed: _loadMoreFailed,
                          hasMore: _hasMore,
                          count: _items.length,
                          onRetry: _loadMore,
                        ),
                      );
                    }
                    final item = displayed[index];
                    return MangaRailCard(
                      item: item,
                      width: double.infinity,
                      onTap: () => context.pushNamed(
                        '/manga/detail',
                        arguments: item,
                      ),
                    );
                  },
                  ),
                ),
                    ),
                  ],
                ),
    );
  }
}
