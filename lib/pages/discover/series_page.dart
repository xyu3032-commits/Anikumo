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
                          child: Text(
                            S.t('观看顺序依据放送日期排序，日期相同按关系类型（前传在前，剧场版/OVA 在后）；无放送日期的排最后。'),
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
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        title: Text(
          group.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          S.f('{} 部 · 看过 {}/{} · 已看 {} 集', [
            group.entries.length,
            group.finishedCount,
            group.entries.length,
            group.watchedEpisodes,
          ]),
        ),
        children: [
          for (var i = 0; i < group.entries.length; i++)
            _entryRow(theme, i + 1, group.entries[i]),
        ],
      ),
    );
  }

  Widget _entryRow(ThemeData theme, int order, SeriesEntry entry) {
    return ListTile(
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
      ),
      subtitle: Text(
        [
          if (entry.relation.isNotEmpty) entry.relation,
          if (entry.item.airDate.isNotEmpty) entry.item.airDate,
          if (entry.watchedEpisodes > 0)
            S.f('已看 {} 集', [entry.watchedEpisodes]),
        ].join(' · '),
      ),
      trailing: Icon(
        entry.finished
            ? Icons.check_circle_rounded
            : Icons.radio_button_unchecked,
        color: entry.finished ? theme.colorScheme.primary : null,
      ),
      onTap: () =>
          context.pushNamed('/info/', arguments: entry.item),
    );
  }
}
