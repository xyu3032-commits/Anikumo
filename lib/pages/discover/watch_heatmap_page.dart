import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/pages/history/history_other_media.dart';
import 'package:anikumo/pages/liuguang/film_history_page.dart'
    show filmHistoryEpisodeLabel, groupFilmHistory;
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/stats/watch_heatmap.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B372 (#24): full-year watch heatmap across the four
/// zones. Anime counts per-episode progress + recorded
/// minutes; manga/novel/film only store last activity
/// per work, counted once on that day (stated on page).
/// Tapping a day lists that day's records.
class WatchHeatmapPage extends StatefulWidget {
  const WatchHeatmapPage({super.key});

  @override
  State<WatchHeatmapPage> createState() => _WatchHeatmapPageState();
}

class _WatchHeatmapPageState extends State<WatchHeatmapPage> {
  List<HeatEvent> _events = const [];
  int _year = DateTime.now().year;
  HeatDay? _selected;
  bool _loaded = false;
  // B378: the year grid opens scrolled to the
  // current month instead of January.
  final ScrollController _gridScroll = ScrollController();
  bool _gridPositioned = false;

  @override
  void initState() {
    super.initState();
    PrivacySpace.revision.addListener(_onPrivacyChanged);
    PrivacyGate.guestRevision.addListener(_onPrivacyChanged);
    _load();
  }

  @override
  void dispose() {
    _gridScroll.dispose();
    PrivacySpace.revision.removeListener(_onPrivacyChanged);
    PrivacyGate.guestRevision.removeListener(_onPrivacyChanged);
    super.dispose();
  }

  void _onPrivacyChanged() {
    _selected = null;
    _load();
  }

  Future<void> _load() async {
    final events = <HeatEvent>[];
    // B375: hidden works contribute neither titles nor
    // counts/minutes while the space is locked.
    final hidden = PrivacySpace.hiddenChecker();
    try {
      for (final h in inject<IHistoryRepository>()
          .getAllHistories()
          .where((h) => !hidden('anime:${h.bangumiItem.id}'))) {
        for (final p in h.progresses.values) {
          events.add(HeatEvent(
            zone: HeatZone.anime,
            title: h.bangumiItem.nameCn.isNotEmpty
                ? h.bangumiItem.nameCn
                : h.bangumiItem.name,
            subtitle: '',
            timeMs: p.effectiveUpdatedAtMs(h.lastWatchTime),
            minutes: p.progress.inMinutes,
          ));
        }
      }
    } catch (_) {}
    for (final e in mangaHistoryEntries(MangaLibraryStore.loadProgressList()
        .where((p) => !hidden('manga:${p.key}'))
        .toList())) {
      events.add(HeatEvent(
          zone: HeatZone.manga,
          title: e.title,
          subtitle: e.subtitle,
          timeMs: e.timeMs));
    }
    for (final e in novelHistoryEntries(NovelLibraryStore.loadProgressList()
        .where((p) => !hidden('novel:${p.item.storageKey}'))
        .toList())) {
      events.add(HeatEvent(
          zone: HeatZone.novel,
          title: e.title,
          subtitle: e.subtitle,
          timeMs: e.timeMs));
    }
    try {
      final engine = await VideoEngineService.instance.engine();
      for (final row in groupFilmHistory(await engine.history.list(limit: 1000))
          .where((r) => !hidden('film:${r.mediaId}'))) {
        events.add(HeatEvent(
          zone: HeatZone.film,
          title: row.title,
          subtitle: filmHistoryEpisodeLabel(row.episodeId),
          timeMs: row.lastPlayedAt.millisecondsSinceEpoch,
        ));
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _events = events;
      _loaded = true;
    });
  }

  String _zoneLabel(HeatZone zone) => switch (zone) {
        HeatZone.anime => S.t('动漫'),
        HeatZone.manga => S.t('漫画'),
        HeatZone.novel => S.t('小说'),
        HeatZone.film => S.t('影视'),
      };

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(builder: (context) {
        final theme = Theme.of(context);
        final heat = buildYearHeatmap(_events, _year);
        final years = heatmapYears(_events, DateTime.now().year);
        return Scaffold(
          backgroundColor: ImmersivePalette.background,
          appBar: AppBar(
            backgroundColor: ImmersivePalette.background,
            foregroundColor: ImmersivePalette.ink,
            title: Text(S.t('观看热力图')),
          ),
          body: SafeArea(
            child: PrivacyGate.guestMode
                ? Center(child: Text(S.t('访客模式下热力图已隐藏')))
                : !_loaded
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      Wrap(spacing: 8, children: [
                        for (final y in years)
                          ChoiceChip(
                            label: Text('$y'),
                            selected: y == _year,
                            onSelected: (_) => setState(() {
                              _year = y;
                              _selected = null;
                              _gridPositioned = false;
                            }),
                          ),
                      ]),
                      const SizedBox(height: 12),
                      Text(
                        S.f('活跃 {} 天 · 记录 {} 条 · 动漫观看 {} 分钟', [
                          heat.activeDays,
                          heat.totalCount,
                          heat.totalMinutes,
                        ]),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        S.t('动漫按每集进度与观看分钟计；漫画/小说/影视只存每部最后活动，按那天一条计，不编造分钟。'),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      _grid(theme, heat),
                      const SizedBox(height: 16),
                      if (_selected != null) ..._dayDetail(theme, _selected!),
                    ],
                  ),
          ),
        );
      }),
    );
  }

  Widget _grid(ThemeData theme, YearHeatmap heat) {
    // Columns = weeks (Mon-first), rows = weekdays.
    final first = DateTime(_year, 1, 1);
    final lead = first.weekday - 1;
    final columns = ((lead + heat.days.length) / 7).ceil();
    const cell = 13.0;
    const gap = 3.0;
    final colors = [
      theme.colorScheme.surfaceContainerHighest,
      const Color(0xFF3E5C3A),
      const Color(0xFF4E7A45),
      const Color(0xFF6FA85C),
      const Color(0xFF9BD67E),
    ];
    // B378: month labels above the grid, each at the
    // column holding that month's first day; the grid
    // opens at the current month (other years at Jan).
    final monthColumns = <int, int>{
      for (var month = 1; month <= 12; month++)
        month:
            (lead +
                DateTime(_year, month, 1)
                    .difference(DateTime(_year, 1, 1))
                    .inDays) ~/
            7,
    };
    if (!_gridPositioned && _loaded) {
      _gridPositioned = true;
      final now = DateTime.now();
      final targetColumn = _year == now.year
          ? monthColumns[now.month]!
          : 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_gridScroll.hasClients) return;
        final target = (targetColumn * (cell + gap) - 32).clamp(
          0.0,
          _gridScroll.position.maxScrollExtent,
        );
        _gridScroll.jumpTo(target);
      });
    }
    return SingleChildScrollView(
      controller: _gridScroll,
      scrollDirection: Axis.horizontal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 18,
            width: columns * (cell + gap),
            child: Stack(
              children: [
                for (final entry in monthColumns.entries)
                  Positioned(
                    left: entry.value * (cell + gap),
                    child: Text(
                      S.f('{} 月', [entry.key]),
                      softWrap: false,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 10,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var col = 0; col < columns; col++)
            Padding(
              padding: const EdgeInsets.only(right: gap),
              child: Column(children: [
                for (var row = 0; row < 7; row++)
                  Builder(builder: (context) {
                    final index = col * 7 + row - lead;
                    if (index < 0 || index >= heat.days.length) {
                      return const SizedBox(width: cell, height: cell + gap);
                    }
                    final day = heat.days[index];
                    final selected = _selected?.day == day.day;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: gap),
                      child: InkWell(
                        onTap: () => setState(() => _selected = day),
                        child: Container(
                          width: cell,
                          height: cell,
                          decoration: BoxDecoration(
                            color: colors[day.level],
                            borderRadius: BorderRadius.circular(3),
                            border: selected
                                ? Border.all(color: ImmersivePalette.ink)
                                : null,
                          ),
                        ),
                      ),
                    );
                  }),
              ]),
            ),
          ],
          ),
        ],
      ),
    );
  }

  List<Widget> _dayDetail(ThemeData theme, HeatDay day) {
    final d = day.day;
    return [
      Text(
        S.f('{}年{}月{}日 · {} 条', [d.year, d.month, d.day, day.count]),
        style: theme.textTheme.titleMedium,
      ),
      if (day.count == 0)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(S.t('这一天没有记录。'), style: theme.textTheme.bodyMedium),
        ),
      for (final e in day.events)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Chip(
            label: Text(_zoneLabel(e.zone)),
            visualDensity: VisualDensity.compact,
          ),
          title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: e.subtitle.isEmpty && e.minutes <= 0
              ? null
              : Text([
                  if (e.subtitle.isNotEmpty) e.subtitle,
                  if (e.minutes > 0) S.f('{} 分钟', [e.minutes]),
                ].join(' · ')),
        ),
    ];
  }
}
