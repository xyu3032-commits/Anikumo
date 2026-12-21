import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../bean/dialog/dialog.dart';
import '../../bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import '../../services/novel/moyuan_rss.dart';
import '../../services/novel/rss_engine.dart' show RssArticle;
import '../../services/novel/rss_sources.dart';
import '../../utils/error_message.dart';

/// Batch 167: subscription (RSS-format) source pages — an
/// article list per source (with category chips when the
/// source declares a sortUrl) and a plain-text reader for
/// articles whose source carries a content rule. Articles
/// without a content rule, and rule-less directory
/// sources, open in the browser instead: that mirrors how
/// the original apps treat them (as web pages).

class RssReaderArgs {
  const RssReaderArgs({required this.sourceId, required this.article});

  final String sourceId;
  final RssArticle article;
}

Future<void> openRssExternal(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return;
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok) {
    AnikumoDialog.showToast(message: S.t('打不开这个链接'));
  }
}

/// B347: the JS host call behind these futures has no
/// deadline of its own — a wedged source left the page on
/// an endless spinner with no error and no way out short
/// of leaving. Bound every load; TimeoutException maps to
/// the friendly timeout line via [friendlyError].
const _rssLoadTimeout = Duration(seconds: 30);

/// B347: shared error state — friendly message (never the
/// raw exception) plus a retry that actually reloads.
Widget _rssErrorState(Object error, VoidCallback onRetry) {
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(friendlyError(error), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.tonal(onPressed: onRetry, child: Text(S.t('重试'))),
        ],
      ),
    ),
  );
}

class RssArticlesPage extends StatefulWidget {
  const RssArticlesPage({super.key, required this.sourceId});

  final String sourceId;

  @override
  State<RssArticlesPage> createState() => _RssArticlesPageState();
}

class _RssArticlesPageState extends State<RssArticlesPage> {
  late final RssSourceDef? _def;
  List<(String, String)> _categories = const [];
  String? _categoryUrl;
  Future<List<RssArticle>>? _articlesFuture;
  Object? _categoriesError;

  @override
  void initState() {
    super.initState();
    _def = RssSources.byId(widget.sourceId);
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    final def = _def;
    if (def == null) return;
    try {
      final categories = await MoyuanRssEngine.categories(
        def,
      ).timeout(_rssLoadTimeout);
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _categoryUrl = categories.isEmpty ? def.url : categories.first.$2;
        _articlesFuture = MoyuanRssEngine.articles(
          def,
          _categoryUrl!,
        ).timeout(_rssLoadTimeout);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _categoriesError = e);
    }
  }

  void _selectCategory(String url) {
    final def = _def;
    if (def == null || url == _categoryUrl) return;
    setState(() {
      _categoryUrl = url;
      _articlesFuture = MoyuanRssEngine.articles(
        def,
        url,
      ).timeout(_rssLoadTimeout);
    });
  }

  void _retryArticles() {
    final def = _def;
    final url = _categoryUrl;
    if (def == null || url == null) return;
    setState(() {
      _articlesFuture = MoyuanRssEngine.articles(
        def,
        url,
      ).timeout(_rssLoadTimeout);
    });
  }

  void _retryCategories() {
    setState(() => _categoriesError = null);
    _loadCategories();
  }

  void _openArticle(RssArticle article) {
    final def = _def;
    if (def == null) return;
    if (article.link.isEmpty) return;
    if (def.ruleContent.isNotEmpty) {
      context.pushNamed(
        '/novel/rss-reader',
        arguments: RssReaderArgs(sourceId: def.id, article: article),
      );
    } else {
      openRssExternal(article.link);
    }
  }

  @override
  Widget build(BuildContext context) {
    final def = _def;
    if (def == null) {
      return Scaffold(
        appBar: AppBar(title: Text(S.t('订阅源'))),
        body: Center(child: Text(S.t('这个订阅源已不存在'))),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(def.name, maxLines: 1)),
      body: Column(
        children: [
          if (_categories.length > 1)
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final (name, url) in _categories)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: ChoiceChip(
                        label: Text(name),
                        selected: url == _categoryUrl,
                        onSelected: (_) => _selectCategory(url),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(child: _buildList(def)),
        ],
      ),
    );
  }

  Widget _buildList(RssSourceDef def) {
    if (_categoriesError != null) {
      return _rssErrorState(_categoriesError!, _retryCategories);
    }
    final future = _articlesFuture;
    if (future == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return FutureBuilder<List<RssArticle>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _rssErrorState(snapshot.error!, _retryArticles);
        }
        final articles = snapshot.data ?? const [];
        if (articles.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    S.t('没有取到文章（源站无结果，或这个源需要登录）'),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: _retryArticles,
                  child: Text(S.t('重试')),
                ),
              ],
            ),
          );
        }
        return ListView.separated(
          itemCount: articles.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final article = articles[index];
            return ListTile(
              leading: article.image.isEmpty
                  ? const Icon(AnikumoIcons.description_outlined)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.network(
                        article.image,
                        width: 56,
                        height: 56,
                        cacheWidth:
                            (56 * MediaQuery.devicePixelRatioOf(context))
                                .round(),
                        fit: BoxFit.cover,
                        loadingBuilder: (context, child, progress) =>
                            progress == null
                            ? child
                            : ColoredBox(
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                child: const SizedBox(width: 56, height: 56),
                              ),
                        errorBuilder: (_, _, _) =>
                            const Icon(AnikumoIcons.description_outlined),
                      ),
                    ),
              title: Text(
                article.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle:
                  (article.pubDate.isNotEmpty || article.description.isNotEmpty)
                  ? Text(
                      [
                        if (article.pubDate.isNotEmpty) article.pubDate,
                        if (article.description.isNotEmpty) article.description,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
              trailing: def.ruleContent.isEmpty
                  ? const Icon(AnikumoIcons.open_in_new_rounded)
                  : null,
              onTap: () => _openArticle(article),
            );
          },
        );
      },
    );
  }
}

class RssReaderPage extends StatefulWidget {
  const RssReaderPage({super.key, required this.args});

  final RssReaderArgs args;

  @override
  State<RssReaderPage> createState() => _RssReaderPageState();
}

class _RssReaderPageState extends State<RssReaderPage> {
  // B347: cached so rebuilds don't refetch, and retry can
  // replace it; previously the future was created in build
  // (every rebuild restarted the load) with a raw-error
  // dead end.
  late Future<List<String>?> _contentFuture = _load();

  RssReaderArgs get args => widget.args;

  Future<List<String>?> _load() {
    final def = RssSources.byId(args.sourceId);
    if (def == null) return Future.value(null);
    return MoyuanRssEngine.contentParagraphs(
      def,
      args.article,
    ).timeout(_rssLoadTimeout);
  }

  void _retry() => setState(() => _contentFuture = _load());

  @override
  Widget build(BuildContext context) {
    final def = RssSources.byId(args.sourceId);
    return Scaffold(
      appBar: AppBar(
        title: Text(args.article.title, maxLines: 1),
        actions: [
          IconButton(
            icon: const Icon(AnikumoIcons.open_in_new_rounded),
            tooltip: S.t('打开原文'),
            onPressed: () => openRssExternal(args.article.link),
          ),
        ],
      ),
      body: def == null
          ? Center(child: Text(S.t('这个订阅源已不存在')))
          : FutureBuilder<List<String>?>(
              future: _contentFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return _rssErrorState(snapshot.error!, _retry);
                }
                final paragraphs = snapshot.data;
                if (paragraphs == null || paragraphs.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(S.t('没有取到正文')),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                          onPressed: _retry,
                          child: Text(S.t('重试')),
                        ),
                      ],
                    ),
                  );
                }
                return ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                  children: [
                    SelectableText(
                      args.article.title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (args.article.pubDate.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        args.article.pubDate,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 16),
                    for (final paragraph in paragraphs) ...[
                      SelectableText(
                        paragraph,
                        style: Theme.of(
                          context,
                        ).textTheme.bodyLarge?.copyWith(height: 1.7),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                );
              },
            ),
    );
  }
}
