import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/pages/history/history_other_media.dart';
import 'package:anikumo/pages/liuguang/film_history_page.dart'
    show filmHistoryEpisodeLabel, groupFilmHistory;
import 'package:anikumo/pages/liuguang/film_widgets.dart' show openFilmDetail;
import 'package:anikumo/services/history/history_timeline.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';

/// Batch 358 (#37): history timeline — the four zones'
/// last-activity records grouped by day. Each zone
/// stores one timestamp per work, so a day lists the
/// works last touched that day; tapping a row reopens
/// the work to continue. Film rows resolve their
/// detail on tap (same lane as the film history tile).
class HistoryTimelineList extends StatefulWidget {
  const HistoryTimelineList({super.key, required this.animeHistories});

  final List<History> animeHistories;

  @override
  State<HistoryTimelineList> createState() => _HistoryTimelineListState();
}

class _HistoryTimelineListState extends State<HistoryTimelineList> {
  List<TimelineEntry> _filmEntries = const [];
  bool _filmLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadFilm();
  }

  Future<void> _loadFilm() async {
    try {
      final engine = await VideoEngineService.instance.engine();
      final rows = groupFilmHistory(await engine.history.list(limit: 300));
      if (!mounted) return;
      setState(() {
        _filmLoaded = true;
        final hidden = PrivacySpace.hiddenChecker();
        _filmEntries = [
          for (final row in rows)
            if (!hidden('film:${row.mediaId}'))
            TimelineEntry(
              kind: TimelineKind.film,
              title: row.title.isEmpty ? S.t('未知标题') : row.title,
              subtitle: filmHistoryEpisodeLabel(row.episodeId),
              timeMs: row.lastPlayedAt.millisecondsSinceEpoch,
              refId: row.mediaId,
            ),
        ];
      });
    } catch (_) {
      if (mounted) setState(() => _filmLoaded = true);
    }
  }

  List<TimelineEntry> _entries() {
    TimelineEntry fromCross(
      CrossHistoryEntry e,
      TimelineKind kind,
    ) => TimelineEntry(
      kind: kind,
      title: e.title,
      subtitle: e.subtitle,
      timeMs: e.timeMs,
      coverUrl: e.coverUrl,
      refId: switch (kind) {
        TimelineKind.anime => '${e.anime?.bangumiItem.id ?? 0}',
        TimelineKind.manga =>
          '${e.mangaProgress?.mangaSource ?? ''}:${e.mangaProgress?.mangaId ?? ''}',
        TimelineKind.novel => e.novelProgress?.item.storageKey ?? '',
        TimelineKind.film => '',
      },
    );
    return [
      for (final e in animeHistoryEntries(widget.animeHistories))
        fromCross(e, TimelineKind.anime),
      for (final e in mangaHistoryEntries(MangaLibraryStore.loadProgressList()))
        fromCross(e, TimelineKind.manga),
      for (final e in novelHistoryEntries(NovelLibraryStore.loadProgressList()))
        fromCross(e, TimelineKind.novel),
      ..._filmEntries,
    ];
  }

  Future<void> _open(TimelineEntry entry) async {
    switch (entry.kind) {
      case TimelineKind.anime:
        final id = int.tryParse(entry.refId) ?? 0;
        final history = widget.animeHistories
            .where((h) => h.bangumiItem.id == id)
            .firstOrNull;
        if (history != null) {
          await context.pushNamed('/info/', arguments: history.bangumiItem);
        }
      case TimelineKind.manga:
        final progress = MangaLibraryStore.loadProgressList()
            .where((p) => '${p.mangaSource}:${p.mangaId}' == entry.refId)
            .firstOrNull;
        if (progress != null) {
          await context.pushNamed(
            '/manga/detail',
            arguments: MangaItem(
              id: progress.mangaId,
              title: progress.mangaTitle,
              description: '',
              coverUrl: progress.coverUrl,
              author: '',
              status: '',
              year: null,
              tags: const [],
              source: progress.mangaSource,
            ),
          );
        }
      case TimelineKind.novel:
        final progress = NovelLibraryStore.loadProgressList()
            .where((p) => p.item.storageKey == entry.refId)
            .firstOrNull;
        if (progress != null) {
          await context.pushNamed('/novel/detail', arguments: progress.item);
        }
      case TimelineKind.film:
        try {
          final engine = await VideoEngineService.instance.engine();
          final detail = await engine.getDetail(entry.refId);
          if (!mounted) return;
          if (detail != null) {
            openFilmDetail(context, detail.item);
            return;
          }
        } catch (_) {}
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(S.t('暂时取不到这部内容，请稍后重试'))));
        }
    }
    if (mounted) setState(() {});
  }

  String _dayLabel(TimelineDay day) =>
      switch (timelineDayLabelLane(day.daysAgo)) {
        0 => S.t('今天'),
        1 => S.t('昨天'),
        2 => S.t('前天'),
        _ => S.f('{}月{}日', [day.dayStart.month, day.dayStart.day]),
      };

  String _kindLabel(TimelineKind kind) => switch (kind) {
    TimelineKind.anime => S.t('动漫'),
    TimelineKind.manga => S.t('漫画'),
    TimelineKind.novel => S.t('小说'),
    TimelineKind.film => S.t('影视'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = groupTimelineByDay(_entries(), now: DateTime.now());
    if (days.isEmpty) {
      if (!_filmLoaded) {
        return const Center(child: CircularProgressIndicator());
      }
      return GeneralEmptyState(
        icon: AnikumoIcons.history_rounded,
        title: S.t('还没有任何记录'),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
      itemCount: days.length,
      itemBuilder: (context, i) {
        final day = days[i];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 6),
              child: Row(
                children: [
                  Text(
                    _dayLabel(day),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      S.f('{} 条', [day.entries.length]),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (final entry in day.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 44,
                    height: 58,
                    child: entry.coverUrl.isEmpty
                        ? Container(
                            color: theme.colorScheme.surfaceContainerHighest,
                            alignment: Alignment.center,
                            child: const Icon(
                              AnikumoIcons.movie_rounded,
                              size: 20,
                            ),
                          )
                        : NetworkImgLayer(
                            src: entry.coverUrl,
                            width: 44,
                            height: 58,
                          ),
                  ),
                ),
                title: Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    _kindLabel(entry.kind),
                    if (entry.subtitle.isNotEmpty) entry.subtitle,
                    timelineClock(entry.timeMs),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(AnikumoIcons.chevron_right_rounded),
                onTap: () => _open(entry),
              ),
          ],
        );
      },
    );
  }
}
