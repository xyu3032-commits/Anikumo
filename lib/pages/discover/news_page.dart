import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/loading_indicator.dart';
import 'package:anikumo/pages/discover/news_sheets.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/news/rss_feed.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/constants.dart';

/// Batch 326 (#15): 应用内资讯 — aggregates RSS/Atom feeds
/// the user subscribes to by pasting URLs. No built-in
/// sources and no market; fetch failures shown per source.
class NewsPage extends StatefulWidget {
  const NewsPage({super.key});

  @override
  State<NewsPage> createState() => _NewsPageState();
}

class _NewsPageState extends State<NewsPage> {
  List<NewsSource> _sources = const [];
  List<NewsItem> _items = const [];
  final Map<String, String> _errors = {};
  bool _loading = false;
  String? _filterUrl;

  @override
  void initState() {
    super.initState();
    try {
      _sources = decodeNewsSources(
        GStorage.getSetting(SettingsKeys.newsSourcesJson),
      );
    } catch (_) {
      _sources = const [];
    }
    if (_sources.isNotEmpty) unawaited(_refresh());
  }

  Future<void> _persist() async {
    try {
      await GStorage.putSetting(
        SettingsKeys.newsSourcesJson,
        encodeNewsSources(_sources),
      );
    } catch (_) {}
  }

  Future<void> _refresh() async {
    if (_loading || _sources.isEmpty) return;
    setState(() => _loading = true);
    final groups = <List<NewsItem>>[];
    final errors = <String, String>{};
    await Future.wait([
      for (final source in _sources)
        () async {
          try {
            final response = await http
                .get(
                  Uri.parse(source.url),
                  headers: const {
                    'User-Agent': 'Anikumo/1.4 RSS reader',
                    'Accept':
                        'application/rss+xml, application/atom+xml, text/xml, */*',
                  },
                )
                .timeout(const Duration(seconds: 20));
            if (response.statusCode < 200 || response.statusCode >= 300) {
              errors[source.url] = S.f('拉取失败（HTTP {}）', [response.statusCode]);
              return;
            }
            final body = utf8.decode(response.bodyBytes, allowMalformed: true);
            final parsed = parseFeed(
              body,
              sourceName: source.name,
              sourceUrl: source.url,
            );
            if (parsed.items.isEmpty) {
              errors[source.url] = S.t('未解析到资讯条目');
              return;
            }
            groups.add(parsed.items);
          } catch (_) {
            errors[source.url] = S.t('拉取失败，请检查地址或网络');
          }
        }(),
    ]);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _items = mergeNewsItems(groups);
      _errors
        ..clear()
        ..addAll(errors);
    });
  }

  Future<void> _addSource() async {
    final input = await showAddNewsSourceDialog(context);
    if (input == null || !mounted) return;
    final next = addNewsSource(_sources, name: input.name, url: input.url);
    if (next == null) {
      AnikumoDialog.showToast(context: context, message: S.t('地址无效或已订阅'));
      return;
    }
    setState(() => _sources = next);
    await _persist();
    unawaited(_refresh());
  }

  Future<void> _manageSources() async {
    await showManageNewsSourcesSheet(
      context,
      sources: _sources,
      errors: _errors,
      onDelete: (source) async {
        setState(() {
          _sources = [
            for (final s in _sources)
              if (s.url != source.url) s,
          ];
          if (_filterUrl == source.url) _filterUrl = null;
        });
        await _persist();
      },
    );
    if (!mounted) return;
    if (_sources.isEmpty) {
      setState(() {
        _items = const [];
        _errors.clear();
      });
    } else {
      unawaited(_refresh());
    }
  }

  String _sourceLabel(NewsSource source) =>
      source.name.isNotEmpty ? source.name : Uri.parse(source.url).host;

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('资讯'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    final visible = _filterUrl == null
        ? _items
        : [
            for (final item in _items)
              if (item.sourceUrl == _filterUrl) item,
          ];
    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('资讯')),
        actions: [
          IconButton(
            tooltip: S.t('刷新'),
            icon: const Icon(AnikumoIcons.refresh_rounded),
            onPressed: _loading ? null : _refresh,
          ),
          IconButton(
            tooltip: S.t('添加资讯源'),
            icon: const Icon(AnikumoIcons.add_rounded),
            onPressed: _addSource,
          ),
        ],
      ),
      body: _sources.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(S.t('还没有订阅资讯源'), style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      S.t('添加你自己的 RSS / Atom 地址后，这里会聚合最新资讯。'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _addSource,
                      child: Text(S.t('添加资讯源')),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(
                    StyleString.pagePadding,
                    8,
                    StyleString.pagePadding,
                    4,
                  ),
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: Text(S.t('全部')),
                        selected: _filterUrl == null,
                        onSelected: (_) => setState(() => _filterUrl = null),
                      ),
                      for (final source in _sources) ...[
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text(_sourceLabel(source)),
                          selected: _filterUrl == source.url,
                          onSelected: (_) =>
                              setState(() => _filterUrl = source.url),
                        ),
                      ],
                      const SizedBox(width: 8),
                      ActionChip(
                        label: Text(S.t('管理资讯源')),
                        onPressed: _manageSources,
                      ),
                    ],
                  ),
                ),
                if (_errors.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      StyleString.pagePadding,
                      4,
                      StyleString.pagePadding,
                      0,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        [
                          for (final source in _sources)
                            if (_errors[source.url] != null)
                              '${_sourceLabel(source)}：${_errors[source.url]}',
                        ].join('\n'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: _loading && _items.isEmpty
                      ? const Center(child: LoadingIndicator())
                      : visible.isEmpty
                      ? Center(child: Text(S.t('暂无资讯')))
                      : RefreshIndicator(
                          onRefresh: _refresh,
                          child: ListView.separated(
                            padding: const EdgeInsets.fromLTRB(
                              StyleString.pagePadding,
                              8,
                              StyleString.pagePadding,
                              StyleString.sectionSpace,
                            ),
                            itemCount: visible.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final item = visible[index];
                              return Card(
                                elevation: 0,
                                margin: EdgeInsets.zero,
                                child: ListTile(
                                  title: Text(
                                    item.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    [
                                      newsMetaLine(item),
                                      if (item.summary.isNotEmpty) item.summary,
                                    ].join('\n'),
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () => showNewsItemSheet(context, item),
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
