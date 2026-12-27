import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B370 (#16/#17): series grouping + watch order.
/// Local collection/history titles are unioned by their
/// Bangumi relations （续集/前传/剧场版/OVA/外传…), so a
/// franchise shows as one series with a progress summary
/// and a watch-order route. Ordering basis is stated in
/// the UI: air date first, relation type as tiebreak;
/// titles without an air date go last, never guessed.

class SeriesEntry {
  const SeriesEntry({
    required this.item,
    required this.relation,
    required this.collectType,
    required this.watchedEpisodes,
  });

  final BangumiItem item;

  /// Relation to the series anchor ('' for local titles).
  final String relation;

  /// 1 在看 2 想看 3 搁置 4 看过 5 抛弃， 0 = not collected.
  final int collectType;
  final int watchedEpisodes;

  bool get finished => collectType == 4;
  String get title =>
      item.nameCn.isNotEmpty ? item.nameCn : item.name;
}

class SeriesGroup {
  const SeriesGroup(this.entries);
  final List<SeriesEntry> entries;

  String get title => entries.first.title;
  int get finishedCount => entries.where((e) => e.finished).length;
  int get watchedEpisodes =>
      entries.fold(0, (sum, e) => sum + e.watchedEpisodes);
  int get totalEpisodes =>
      entries.fold(0, (sum, e) => sum + e.item.totalEpisodes);
}

/// Relation ordering weight: prequels before the main
/// line, side stories / movies / OVAs after sequels.
int seriesRelationRank(String relation) {
  if (relation.contains('前传')) return 0;
  if (relation.isEmpty || relation.contains('续集') ||
      relation.contains('续作')) {
    return 1;
  }
  if (relation.contains('外传') || relation.contains('番外')) return 2;
  if (relation.contains('剧场')) return 3;
  if (relation.contains('OVA') || relation.contains('OAD')) return 4;
  if (relation.contains('总集')) return 5;
  return 6;
}

/// Pure watch order: air date ascending (unknown last),
/// then relation rank, then id for stability.
List<SeriesEntry> seriesWatchOrder(List<SeriesEntry> entries) {
  final sorted = [...entries];
  sorted.sort((a, b) {
    final da = a.item.airDate.trim();
    final db = b.item.airDate.trim();
    if (da.isEmpty != db.isEmpty) return da.isEmpty ? 1 : -1;
    final byDate = da.compareTo(db);
    if (byDate != 0) return byDate;
    final byRelation = seriesRelationRank(
      a.relation,
    ).compareTo(seriesRelationRank(b.relation));
    if (byRelation != 0) return byRelation;
    return a.item.id.compareTo(b.item.id);
  });
  return sorted;
}

/// Pure union-find grouping. [edges] pairs subject ids
/// that belong to one franchise; only groups of 2+ are
/// returned, entries in watch order, biggest first.
List<SeriesGroup> groupSeries(
  List<SeriesEntry> entries,
  List<(int, int)> edges,
) {
  final parent = {for (final e in entries) e.item.id: e.item.id};
  int find(int id) {
    var root = id;
    while (parent[root] != root) {
      root = parent[root]!;
    }
    while (parent[id] != root) {
      final next = parent[id]!;
      parent[id] = root;
      id = next;
    }
    return root;
  }

  for (final (a, b) in edges) {
    if (!parent.containsKey(a) || !parent.containsKey(b)) continue;
    final ra = find(a);
    final rb = find(b);
    if (ra != rb) parent[rb] = ra;
  }
  final byRoot = <int, List<SeriesEntry>>{};
  for (final e in entries) {
    byRoot.putIfAbsent(find(e.item.id), () => []).add(e);
  }
  final groups = [
    for (final list in byRoot.values)
      if (list.length >= 2) SeriesGroup(seriesWatchOrder(list)),
  ];
  groups.sort((a, b) => b.entries.length.compareTo(a.entries.length));
  return groups;
}

/// Local titles from collection + history, merged by id.
List<SeriesEntry> localSeriesEntries() {
  final collectType = <int, int>{};
  final items = <int, BangumiItem>{};
  for (final c in GStorage.collectibles.values) {
    items[c.bangumiItem.id] = c.bangumiItem;
    collectType[c.bangumiItem.id] = c.type;
  }
  final watched = <int, int>{};
  for (final h in GStorage.histories.values) {
    items.putIfAbsent(h.bangumiItem.id, () => h.bangumiItem);
    var maxEpisode = h.lastWatchEpisode;
    for (final p in h.progresses.values) {
      if (p.episode > maxEpisode) maxEpisode = p.episode;
    }
    final id = h.bangumiItem.id;
    if (maxEpisode > (watched[id] ?? 0)) watched[id] = maxEpisode;
  }
  return [
    for (final item in items.values)
      if (item.id > 0)
        SeriesEntry(
          item: item,
          relation: '',
          collectType: collectType[item.id] ?? 0,
          watchedEpisodes: watched[item.id] ?? 0,
        ),
  ];
}
