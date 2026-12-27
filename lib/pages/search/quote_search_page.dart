import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/repositories/download_repository.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/history_playback_service.dart';
import 'package:anikumo/services/search/quote_search.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B355 (#26): 台词搜索 — search a line across the
/// local index (cached danmaku + subtitle files of
/// downloaded episodes + locally sent danmaku) and
/// jump straight to that second. Coverage is stated
/// on the page; nothing is fetched online.
class QuoteSearchPage extends StatefulWidget {
  const QuoteSearchPage({super.key});

  @override
  State<QuoteSearchPage> createState() => _QuoteSearchPageState();
}

class _QuoteSearchPageState extends State<QuoteSearchPage> {
  final _controller = TextEditingController();
  QuoteIndex? _index;
  List<QuoteEntry> _results = const [];
  bool _building = true;
  bool _searched = false;
  int? _openingId;

  @override
  void initState() {
    super.initState();
    _buildIndex();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _buildIndex() async {
    try {
      final records = inject<IDownloadRepository>().getAllRecords();
      final index = await QuoteSearchService.buildIndex(records);
      if (mounted) {
        setState(() {
          _index = index;
          _building = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _building = false);
    }
  }

  void _search() {
    final index = _index;
    if (index == null) return;
    setState(() {
      _searched = true;
      _results = searchQuotes(index.entries, _controller.text);
    });
  }

  Future<void> _open(QuoteEntry entry) async {
    if (_openingId != null) return;
    final history = GStorage.histories.values
        .where((h) => h.bangumiItem.id == entry.bangumiId)
        .firstOrNull;
    if (history == null) {
      AnikumoDialog.showToast(message: S.t('本地没有这部的播放记录，先去详情页选源播放一次'));
      return;
    }
    setState(() => _openingId = entry.bangumiId);
    try {
      final result = await inject<HistoryPlaybackService>().open(
        history,
        initialEpisode: entry.episodeNumber,
        initialOffsetSeconds: entry.seconds.round(),
      );
      if (!mounted) return;
      switch (result) {
        case HistoryPlaybackReady(:final args):
          context.pushNamed('/video/', arguments: args);
        case HistoryPlaybackUnavailable(:final reason):
          AnikumoDialog.showToast(message: reason);
      }
    } finally {
      if (mounted) setState(() => _openingId = null);
    }
  }

  String _sourceLabel(QuoteSource source) => switch (source) {
    QuoteSource.subtitle => S.t('字幕'),
    QuoteSource.danmaku => S.t('弹幕'),
    QuoteSource.localSent => S.t('我发的弹幕'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final index = _index;
    return Scaffold(
      appBar: AppBar(title: Text(S.t('台词搜索'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: S.t('输入一句台词，如：走吧'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  tooltip: S.t('搜索'),
                  icon: const Icon(Icons.arrow_forward_rounded),
                  onPressed: _building ? null : _search,
                ),
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _building
                    ? S.t('正在建立本地索引…')
                    : index == null || index.isEmpty
                    ? S.t('本地还没有可搜的台词：下载剧集并缓存弹幕或字幕后，这里就能搜。')
                    : S.f('本地索引覆盖 {} 集（弹幕文件 {} 个、字幕文件 {} 个），未下载的集不在范围内。', [
                        index.episodesIndexed,
                        index.danmakuFiles,
                        index.subtitleFiles,
                      ]),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _searched && _results.isEmpty
                ? Center(child: Text(S.t('本地索引里没找到这句台词')))
                : ListView.builder(
                    itemCount: _results.length,
                    itemBuilder: (context, i) {
                      final entry = _results[i];
                      return ListTile(
                        leading: const Icon(Icons.subtitles_outlined),
                        title: Text(entry.text),
                        subtitle: Text(
                          '${entry.title} · ${entry.episodeLabel} · '
                          '${formatQuoteTime(entry.seconds)} · '
                          '${_sourceLabel(entry.source)}',
                        ),
                        trailing: _openingId == entry.bangumiId
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.play_arrow_rounded),
                        onTap: () => _open(entry),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
