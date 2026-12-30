import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/modules/bangumi/bangumi_relation.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/collect/series_groups.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B370 (#16/#17): series groups from the local
/// collection/history, unioned by Bangumi relations,
/// each with progress summary and a watch-order route
/// (basis stated on the page). Relation fetching is
/// capped; failures just leave titles ungrouped.
class SeriesPage extends StatefulWidget {
  const SeriesPage({super.key});

  @override
  State<SeriesPage> createState() => _SeriesPageState();
}

class _SeriesPageState extends State<SeriesPage> {
  List<SeriesGroup>? _groups;
  bool _failed = false;

  /// B390 (#10): recommended-order mode （放送/剧情）.
  SeriesOrderMode _mode = SeriesOrderMode.broadcast;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final entries = localSeriesEntries();
      final localIds = {for (final e in entries) e.item.id};
      final relationById = <int, String>{};
      final edges = <(int, int)>[];
      // Cap relation fetches; most recent titles first
      // is unknowable here, so take collection order.
      final toFetch = entries.take(60).toList();
      for (var i = 0; i < toFetch.length; i += 6) {
        final batch = toFetch.skip(i).take(6);
        final results = await Future.wait([
          for (final e in batch)
            BangumiApi.getBangumiRelationsByID(e.item.id)
                .then((r) => (e.item.id, r))
                .catchError((_) => (e.item.id, const <BangumiRelation>[])),
        ]);
        for (final (id, relations) in results) {
          for (final relation in relations) {
            final other = relation.bangumiItem.id;
            if (!localIds.contains(other) || other == id) continue;
            edges.add((id, other));
            relationById.putIfAbsent(other, () => relation.relation);
          }
        }
      }
      final withRelation = [
        for (final e in entries)
          SeriesEntry(
            item: e.item,
            relation: relationById[e.item.id] ?? '',
            collectType: e.collectType,
            watchedEpisodes: e.watchedEpisodes,
          ),
      ];
      if (!mounted) return;
      setState(() => _groups = groupSeries(withRelation, edges));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('系列合集'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final groups = _groups;
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('系列合集')),
            ),
            body: SafeArea(
              child: _failed
                  ? _center(theme, S.t('系列归组失败，请稍后重试。'))
                  : groups == null
                  ? const Center(child: CircularProgressIndicator())
                  : groups.isEmpty
                  ? _center(
                      theme,
                      S.t('收藏与历史里还没有能归成系列的作品（同系列至少两部）。'),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: SegmentedButton<SeriesOrderMode>(
                            segments: [
                              ButtonSegment(
                                value: SeriesOrderMode.broadcast,
                                label: Text(S.t('放送顺序')),
                              ),
                              ButtonSegment(
                                value: SeriesOrderMode.story,
                                label: Text(S.t('剧情顺序')),
                              ),
                            ],
                            selected: {_mode},
                            onSelectionChanged: (selected) =>
                                setState(() => _mode = selected.first),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            _mode == SeriesOrderMode.broadcast
                                ? S.t('推荐顺序（放送）：按放送日期排序，日期相同按关系类型（前传在前，剧场版/OVA 在后）；无放送日期的排最后并注明。')
                                : S.t('推荐顺序（剧情）：前传优先，其次正传/续集，再外传、剧场版、OVA；同类按放送年份排，无放送日期的排最后并注明。'),
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        for (final group in groups)
                          _groupCard(theme, group),
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _center(ThemeData theme, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, style: theme.textTheme.bodyMedium),
    ),
  );

  Widget _groupCard(ThemeData theme, SeriesGroup group) {
    final ordered = seriesOrderedEntries(group, _mode);
    final next = seriesNextToWatch(ordered);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        title: Text(
          ordered.first.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          [
            S.f('{} 部 · 看过 {}/{} · 已看 {} 集', [
              group.entries.length,
              group.finishedCount,
              group.entries.length,
              group.watchedEpisodes,
            ]),
            if (next != null) S.f('下一部：{}', [next.title]),
            if (next == null) S.t('本系列已全部看完'),
          ].join('\n'),
        ),
        children: [
          for (var i = 0; i < ordered.length; i++)
            _entryRow(
              theme,
              i + 1,
              ordered[i],
              isNext: next != null && ordered[i].item.id == next.item.id,
            ),
        ],
      ),
    );
  }

  Widget _entryRow(
    ThemeData theme,
    int order,
    SeriesEntry entry, {
    bool isNext = false,
  }) {
    return ListTile(
      tileColor: isNext
          ? theme.colorScheme.primary.withValues(alpha: 0.12)
          : null,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 24, child: Text('$order')),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: NetworkImgLayer(
              src: entry.item.images['large']?.toString() ?? '',
              width: 36,
              height: 48,
              fit: BoxFit.cover,
            ),
          ),
        ],
      ),
      title: Text(
        entry.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: isNext
            ? const TextStyle(fontWeight: FontWeight.w700)
            : null,
      ),
      // B390 (#10): the ordering basis per entry — year
      // and relation from the real fields; a missing air
      // date is stated, not silently sorted last.
      subtitle: Text(
        [
          if (isNext) S.t('下一步该看这部'),
          if (entry.relation.isNotEmpty) entry.relation,
          if (entry.airYear != null)
            S.f('{} 年放送', [entry.airYear])
          else
            S.t('无放送日期'),
          if (entry.watchedEpisodes > 0)
            S.f('已看 {} 集', [entry.watchedEpisodes]),
        ].join(' · '),
      ),
      trailing: Icon(
        entry.done
            ? Icons.check_circle_rounded
            : isNext
            ? Icons.play_circle_rounded
            : Icons.radio_button_unchecked,
        color: entry.done || isNext
            ? theme.colorScheme.primary
            : null,
      ),
      onTap: () =>
          context.pushNamed('/info/', arguments: entry.item),
    );
  }
}
