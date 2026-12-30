import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/local_media/local_video_posters.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/format.dart';

class LocalPosterWall extends StatefulWidget {
  const LocalPosterWall({
    super.key,
    required this.groups,
    required this.scraper,
    required this.onOpen,
  });
  final List<LocalPosterGroup> groups;
  final LocalPosterScraper scraper;
  final ValueChanged<LocalPosterGroup> onOpen;

  @override
  State<LocalPosterWall> createState() => _LocalPosterWallState();
}

class _LocalPosterWallState extends State<LocalPosterWall> {
  @override
  Widget build(BuildContext context) => GridView.builder(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 185,
      childAspectRatio: .57,
      crossAxisSpacing: 10,
      mainAxisSpacing: 10,
    ),
    itemCount: widget.groups.length,
    itemBuilder: (context, index) {
      final group = widget.groups[index];
      return FutureBuilder<LocalPosterMatch?>(
        future: widget.scraper.lookup(group),
        builder: (context, _) {
          final match = widget.scraper.cache.get(group.key);
          return Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => widget.onOpen(group),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _Poster(match?.poster)),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          S.f('{} 个视频', [group.episodes.length]),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

class _Poster extends StatelessWidget {
  const _Poster(this.url);
  final String? url;

  @override
  Widget build(BuildContext context) {
    const placeholder = ColoredBox(
      color: ImmersivePalette.soft,
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          color: ImmersivePalette.muted,
          size: 32,
        ),
      ),
    );
    final uri = Uri.tryParse(url ?? '');
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      return placeholder;
    }
    return CachedNetworkImage(
      imageUrl: uri.toString(),
      // B348b: poster-wall grid decode cap (scraped posters
      // can be full-size).
      memCacheWidth: 360,
      fit: BoxFit.cover,
      placeholder: (_, _) => placeholder,
      errorWidget: (_, _, _) => placeholder,
    );
  }
}

class LocalPosterEpisodesPage extends StatefulWidget {
  const LocalPosterEpisodesPage({
    super.key,
    required this.group,
    required this.scraper,
    required this.store,
  });
  final LocalPosterGroup group;
  final LocalPosterScraper scraper;
  final LocalVideoLibraryStore store;

  @override
  State<LocalPosterEpisodesPage> createState() =>
      _LocalPosterEpisodesPageState();
}

class _LocalPosterEpisodesPageState extends State<LocalPosterEpisodesPage> {
  bool _busy = false;

  Future<void> _changeMatch({bool clear = false}) async {
    setState(() => _busy = true);
    try {
      final picked = clear
          ? null
          : await showDialog<LocalPosterMatch>(
              context: context,
              builder: (_) => _PosterSearchDialog(
                widget.group.title,
                widget.scraper.search,
              ),
            );
      if (clear || picked != null) {
        await widget.scraper.setManually(widget.group, picked);
      }
    } catch (_) {
      if (mounted) AnikumoDialog.showToast(message: S.t('无法保存海报设置'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _play(LocalVideoEntry selected) async {
    if (selected.missing) {
      AnikumoDialog.showToast(message: S.t('文件已失效，可能已被删除或移动'));
      return;
    }
    final playable = [
      for (final episode in widget.group.episodes)
        if (!episode.entry.missing) episode.entry,
    ];
    await context.pushNamed(
      '/video/',
      arguments: buildLocalVideoArgs(
        entries: playable,
        startIndex: playable.indexOf(selected),
        store: widget.store,
        libraryTitle: widget.group.title,
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<LocalPosterMatch?>(
    future: widget.scraper.lookup(widget.group),
    builder: (context, snapshot) {
      final match = widget.scraper.cache.get(widget.group.key);
      return Scaffold(
        appBar: SysAppBar(title: Text(widget.group.title)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 90, height: 135, child: _Poster(match?.poster)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        match?.title ?? S.t('暂无匹配海报'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (match != null) ...[
                        Text(_matchSource(match)),
                        if (match.summary.trim().isNotEmpty)
                          Text(match.summary.trim()),
                      ] else if (snapshot.connectionState ==
                          ConnectionState.waiting)
                        const LinearProgressIndicator()
                      else
                        Text(S.t('自动匹配未找到确定的作品（可能同名多部），点下方手动匹配选择。')),
                    ],
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _changeMatch(),
                  child: Text(S.t('手动匹配海报')),
                ),
                TextButton(
                  onPressed: _busy || match == null
                      ? null
                      : () => _changeMatch(clear: true),
                  child: Text(S.t('清除海报匹配')),
                ),
              ],
            ),
            for (final episode in widget.group.episodes)
              Builder(
                builder: (context) {
                  final entry = episode.entry;
                  final parsed = episode.name;
                  final position =
                      widget.store.progressFor(entry.path)?.positionSeconds ??
                      entry.positionSeconds;
                  return ListTile(
                    onTap: () => _play(entry),
                    leading: const Icon(Icons.play_circle_outline),
                    title: Text(
                      parsed.episode == null
                          ? entry.title
                          : parsed.season == null
                          ? S.f('第 {} 集', [parsed.episode])
                          : S.f('第 {} 季 · 第 {} 集', [
                              parsed.season,
                              parsed.episode,
                            ]),
                    ),
                    subtitle: Text(
                      [
                        if (parsed.episode != null) entry.name,
                        if (entry.missing)
                          S.t('已失效')
                        else if (position > 0)
                          S.f('上次看到 {}', [
                            durationToString(Duration(seconds: position)),
                          ]),
                      ].join('\n'),
                    ),
                  );
                },
              ),
          ],
        ),
      );
    },
  );
}

String _matchSource(LocalPosterMatch match) => [
  switch (match.source) {
    LocalPosterSource.bangumi => 'Bangumi',
    LocalPosterSource.tmdb => 'TMDB',
    LocalPosterSource.custom => S.t('自填刮削源'),
  },
  if (match.year != null) '${match.year}',
].join(' · ');

class _PosterSearchDialog extends StatefulWidget {
  const _PosterSearchDialog(this.title, this.search);
  final String title;
  final Future<List<LocalPosterMatch>> Function(String) search;

  @override
  State<_PosterSearchDialog> createState() => _PosterSearchDialogState();
}

class _PosterSearchDialogState extends State<_PosterSearchDialog> {
  late final _query = TextEditingController(text: widget.title);
  List<LocalPosterMatch> _results = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (_busy || query.isEmpty) return;
    setState(() => _busy = true);
    List<LocalPosterMatch> results;
    try {
      results = await widget.search(query);
    } catch (_) {
      results = const [];
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _results = results;
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(S.t('手动匹配海报')),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _query,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              labelText: S.t('搜索'),
              suffixIcon: IconButton(
                onPressed: _busy ? null : _search,
                icon: const Icon(Icons.search),
                tooltip: S.t('搜索'),
              ),
            ),
          ),
          if (_busy)
            const LinearProgressIndicator()
          else if (_results.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(S.t('暂无匹配海报')),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _results.length,
                itemBuilder: (context, index) {
                  final match = _results[index];
                  return ListTile(
                    leading: SizedBox(
                      width: 28,
                      height: 42,
                      child: _Poster(match.poster),
                    ),
                    title: Text(match.title),
                    subtitle: Text(_matchSource(match)),
                    onTap: () => Navigator.pop(context, match),
                  );
                },
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(S.t('取消')),
      ),
    ],
  );
}
