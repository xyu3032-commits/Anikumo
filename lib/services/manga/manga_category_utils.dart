import 'package:anikumo/modules/manga/manga_item.dart';
export 'package:anikumo/services/manga/manga_adapt_utils.dart';

/// B401: category representation + broad source-shape
/// adaptation. Pure functions, unit-tested. Fixes a real
/// drop: the categories tab only rendered the four known
/// MangaDex groups, so a source reporting any other group
/// name had its tags silently hidden.
class MangaTagGroup {
  const MangaTagGroup({required this.group, required this.tags});
  final String group;
  final List<MangaTag> tags;
  String get label => tags.isEmpty ? group : tags.first.groupLabel;
}

const mangaKnownTagGroups = ['genre', 'theme', 'format', 'content'];

/// Group tags into a tree: known groups first in canonical
/// order, unknown groups after (never dropped), '' last.
/// Duplicates (same id, or same name+group) collapse;
/// tags sort by name inside a group.
List<MangaTagGroup> groupMangaTags(List<MangaTag> tags) {
  final seen = <String>{};
  final byGroup = <String, List<MangaTag>>{};
  for (final tag in tags) {
    final name = tag.name.trim();
    if (name.isEmpty) continue;
    final key = tag.id.isNotEmpty
        ? 'id:${tag.id}'
        : 'name:${tag.group}:$name';
    if (!seen.add(key)) continue;
    byGroup.putIfAbsent(tag.group, () => []).add(tag);
  }
  final order = <String>[
    for (final g in mangaKnownTagGroups)
      if (byGroup.containsKey(g)) g,
    for (final g in byGroup.keys)
      if (!mangaKnownTagGroups.contains(g) && g.isNotEmpty) g,
    if (byGroup.containsKey('')) '',
  ];
  return [
    for (final g in order)
      MangaTagGroup(
        group: g,
        tags: byGroup[g]!
          ..sort((a, b) => a.name.compareTo(b.name)),
      ),
  ];
}

List<MangaTag> filterMangaTags(List<MangaTag> tags, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return tags;
  return [
    for (final t in tags)
      if (t.name.toLowerCase().contains(q) ||
          t.groupLabel.toLowerCase().contains(q))
        t,
  ];
}

enum MangaItemSort { source, titleAsc, titleDesc, yearDesc, yearAsc, authorAsc }

List<MangaItem> sortMangaItems(List<MangaItem> items, MangaItemSort sort) {
  if (sort == MangaItemSort.source) return List.of(items);
  final out = List.of(items);
  int byTitle(MangaItem a, MangaItem b) =>
      a.title.toLowerCase().compareTo(b.title.toLowerCase());
  out.sort(switch (sort) {
    MangaItemSort.titleAsc => byTitle,
    MangaItemSort.titleDesc => (a, b) => byTitle(b, a),
    MangaItemSort.yearDesc => (a, b) =>
        (b.year ?? -1).compareTo(a.year ?? -1),
    MangaItemSort.yearAsc => (a, b) =>
        (a.year ?? 99999).compareTo(b.year ?? 99999),
    MangaItemSort.authorAsc => (a, b) =>
        a.author.toLowerCase().compareTo(b.author.toLowerCase()),
    MangaItemSort.source => byTitle,
  });
  return out;
}

/// Client-side filter combination over already-loaded
/// items (status AND year range AND tag text AND cover).
class MangaItemFilter {
  const MangaItemFilter({
    this.statuses = const {},
    this.yearMin,
    this.yearMax,
    this.tagQuery = '',
    this.hasCoverOnly = false,
  });
  final Set<String> statuses;
  final int? yearMin;
  final int? yearMax;
  final String tagQuery;
  final bool hasCoverOnly;
  bool get isActive =>
      statuses.isNotEmpty ||
      yearMin != null ||
      yearMax != null ||
      tagQuery.trim().isNotEmpty ||
      hasCoverOnly;

  List<MangaItem> apply(List<MangaItem> items) {
    if (!isActive) return List.of(items);
    final q = tagQuery.trim().toLowerCase();
    return [
      for (final item in items)
        // B417: unknown status ('' — most list endpoints
        // don't report one) is never killed by the status
        // filter; only a KNOWN different status filters out.
        if ((statuses.isEmpty ||
                item.status.isEmpty ||
                statuses.contains(item.status)) &&
            (yearMin == null || (item.year ?? -1) >= yearMin!) &&
            (yearMax == null || (item.year ?? 99999) <= yearMax!) &&
            (!hasCoverOnly || item.coverUrl.isNotEmpty) &&
            (q.isEmpty ||
                item.tags.any((t) => t.toLowerCase().contains(q)) ||
                item.title.toLowerCase().contains(q)))
          item,
    ];
  }
}

/// Merge a fetched page into what is shown, deduped by
/// storage key and by title+cover (sources that re-issue
/// ids per page). Returns only the additions.
List<MangaItem> mergeMangaPageAdditions(
  List<MangaItem> existing,
  List<MangaItem> incoming,
) {
  final keys = {for (final i in existing) i.storageKey};
  final fingerprints = {
    for (final i in existing)
      if (i.coverUrl.isNotEmpty) '${i.title.trim()}|${i.coverUrl}',
  };
  final out = <MangaItem>[];
  for (final item in incoming) {
    if (item.title.trim().isEmpty && item.id.isEmpty) continue;
    if (!keys.add(item.storageKey)) continue;
    final fp = '${item.title.trim()}|${item.coverUrl}';
    if (item.coverUrl.isNotEmpty && !fingerprints.add(fp)) continue;
    out.add(item);
  }
  return out;
}

/// Cross-source ranking: exact title > prefix > contains,
/// cover presence breaks ties, then round-robin across
/// sources so one loud source cannot flood the top.
List<MangaItem> rankCrossSourceItems(List<MangaItem> items, String query) {
  final q = query.trim().toLowerCase();
  int score(MangaItem i) {
    final t = i.title.trim().toLowerCase();
    var s = t == q
        ? 0
        : t.startsWith(q)
            ? 1
            : t.contains(q)
                ? 2
                : 3;
    if (i.coverUrl.isEmpty) s += 10;
    return s;
  }

  final sorted = List.of(items)..sort((a, b) => score(a).compareTo(score(b)));
  final bySource = <String, List<MangaItem>>{};
  for (final i in sorted) {
    bySource.putIfAbsent(i.source, () => []).add(i);
  }
  final out = <MangaItem>[];
  var round = 0;
  while (out.length < sorted.length) {
    var progressed = false;
    for (final list in bySource.values) {
      if (round < list.length) {
        out.add(list[round]);
        progressed = true;
      }
    }
    if (!progressed) break;
    round++;
  }
  return out;
}

/// New chapter ids versus the known set (update check).
List<String> newChapterIds(Set<String> known, List<String> current) => [
      for (final id in current)
        if (id.isNotEmpty && !known.contains(id)) id,
    ];

/// Search suggestions: history prefix matches first, then
/// contains, then hot terms; deduped, capped.
List<String> mangaSearchSuggestions({
  required List<String> history,
  required String query,
  List<String> hot = const [],
  int cap = 8,
}) {
  final q = query.trim().toLowerCase();
  final seen = <String>{};
  final out = <String>[];
  void add(String s) {
    final v = s.trim();
    if (v.isNotEmpty && seen.add(v.toLowerCase()) && out.length < cap) {
      out.add(v);
    }
  }

  if (q.isEmpty) {
    history.forEach(add);
    hot.forEach(add);
    return out;
  }
  for (final h in history) {
    if (h.toLowerCase().startsWith(q)) add(h);
  }
  for (final h in [...history, ...hot]) {
    if (h.toLowerCase().contains(q)) add(h);
  }
  return out;
}

