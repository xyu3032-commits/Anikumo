import 'package:anikumo/services/collect/library_health.dart';

/// B381 (#6-#10): pure logic for duplicate merging,
/// tag/status/rating filtering, calendar conflicts,
/// the unified work timeline and cross-zone grouping.
/// Pages flatten each zone's favorites into [WorkRef]s;
/// nothing here touches storage.

class WorkRef {
  const WorkRef({
    required this.zone,
    required this.key,
    required this.title,
    this.status = 0,
    this.rating = 0,
    this.progress = 0,
    this.collectedAt,
    this.tags = const [],
    this.year,
    this.source = '',
    this.episode = 0,
    this.totalEpisodes = 0,
  });

  /// anime / manga / novel / film.
  final String zone;

  /// Zone-prefixed stable key (FavoriteTags shape).
  final String key;
  final String title;

  /// CollectType value for anime; 0 = zone has none.
  final int status;
  final double rating;

  /// 0..1 watched fraction; 0 when unknown.
  final double progress;
  final DateTime? collectedAt;
  final List<String> tags;

  /// B387 (#8): release year / originating source, shown
  /// in the merge dialog so same-title copies (different
  /// years or sources) can be told apart before merging.
  final int? year;
  final String source;

  /// Furthest episode/chapter reached (0 = unknown) and
  /// the known episode total (0 = unknown). The merge
  /// writes the group maxima back onto the keeper.
  final int episode;
  final int totalEpisodes;

  String get normalized => normalizeHealthTitle(title);
}

// ---- #6 duplicate merge ----

class DuplicateGroup {
  const DuplicateGroup({
    required this.title,
    required this.refs,
    required this.keeper,
    required this.mergedTags,
    required this.mergedStatus,
    required this.mergedProgress,
    this.mergedEpisode = 0,
    this.mergedTotalEpisodes = 0,
  });

  final String title;
  final List<WorkRef> refs;
  final WorkRef keeper;
  final List<String> mergedTags;
  final int mergedStatus;
  final double mergedProgress;

  /// B387 (#8): furthest episode / largest known total
  /// across the group — written back to the keeper.
  final int mergedEpisode;
  final int mergedTotalEpisodes;

  List<WorkRef> get extras => refs.where((r) => r.key != keeper.key).toList();
}

/// Status priority when merging: an actively-watched
/// copy wins, then finished, wanted, shelved, dropped.
int _statusRank(int status) => switch (status) {
  1 => 5,
  4 => 4,
  2 => 3,
  3 => 2,
  5 => 1,
  _ => 0,
};

/// Same normalized title, same zone, different keys =
/// duplicate candidates (multi-source copies). The
/// keeper is the copy with the furthest progress, then
/// the earliest collected. Cross-zone same-title works
/// are NOT duplicates — see [groupCrossZone].
List<DuplicateGroup> findDuplicates(List<WorkRef> refs) {
  final byKey = <String, List<WorkRef>>{};
  for (final ref in refs) {
    if (ref.normalized.isEmpty) continue;
    byKey.putIfAbsent('${ref.zone}:${ref.normalized}', () => []).add(ref);
  }
  final groups = <DuplicateGroup>[];
  for (final group in byKey.values) {
    final unique = {for (final r in group) r.key: r}.values.toList();
    if (unique.length < 2) continue;
    final sorted = [...unique]
      ..sort((a, b) {
        // Episode/chapter reached first (manga progress is
        // within-chapter only), then overall fraction.
        final byEpisode = b.episode.compareTo(a.episode);
        if (byEpisode != 0) return byEpisode;
        final byProgress = b.progress.compareTo(a.progress);
        if (byProgress != 0) return byProgress;
        final at = a.collectedAt, bt = b.collectedAt;
        if (at != null && bt != null) return at.compareTo(bt);
        return a.key.compareTo(b.key);
      });
    var status = 0;
    var progress = 0.0;
    var episode = 0;
    var totalEpisodes = 0;
    final tags = <String>{};
    for (final ref in unique) {
      if (_statusRank(ref.status) > _statusRank(status)) {
        status = ref.status;
      }
      if (ref.progress > progress) progress = ref.progress;
      if (ref.episode > episode) episode = ref.episode;
      if (ref.totalEpisodes > totalEpisodes) {
        totalEpisodes = ref.totalEpisodes;
      }
      tags.addAll(ref.tags);
    }
    groups.add(
      DuplicateGroup(
        title: sorted.first.title,
        refs: sorted,
        keeper: sorted.first,
        mergedTags: tags.toList()..sort(),
        mergedStatus: status,
        mergedProgress: progress,
        mergedEpisode: episode,
        mergedTotalEpisodes: totalEpisodes,
      ),
    );
  }
  groups.sort((a, b) => a.title.compareTo(b.title));
  return groups;
}

// ---- #7 multi-dimension filter ----

class WorkFilter {
  const WorkFilter({
    this.tags = const {},
    this.statuses = const {},
    this.zones = const {},
    this.minRating = 0,
  });

  final Set<String> tags;
  final Set<int> statuses;
  final Set<String> zones;
  final double minRating;

  bool get isEmpty =>
      tags.isEmpty && statuses.isEmpty && zones.isEmpty && minRating <= 0;

  /// AND across dimensions; within tags a work must
  /// carry every selected tag.
  bool matches(WorkRef ref) {
    if (zones.isNotEmpty && !zones.contains(ref.zone)) return false;
    if (statuses.isNotEmpty && !statuses.contains(ref.status)) {
      return false;
    }
    if (minRating > 0 && ref.rating < minRating) return false;
    return tags.every(ref.tags.contains);
  }
}

List<WorkRef> filterWorks(List<WorkRef> refs, WorkFilter filter) =>
    refs.where(filter.matches).toList();

// ---- #8 calendar conflicts ----

class CalendarConflict {
  const CalendarConflict({required this.day, required this.titles});
  final DateTime day;
  final List<String> titles;
}

/// Days in the next [days] where at least [threshold]
/// followed shows update. [slots] are weekly weekday
/// slots (1 = Monday). Same show counted once per day.
List<CalendarConflict> findCalendarConflicts({
  required List<({String title, int weekday})> slots,
  required DateTime from,
  int days = 14,
  int threshold = 3,
}) {
  final conflicts = <CalendarConflict>[];
  final start = DateTime(from.year, from.month, from.day);
  for (var i = 0; i < days; i++) {
    final day = start.add(Duration(days: i));
    final titles = <String>{
      for (final slot in slots)
        if (slot.weekday == day.weekday) slot.title,
    }.toList()..sort();
    if (titles.length >= threshold) {
      conflicts.add(CalendarConflict(day: day, titles: titles));
    }
  }
  return conflicts;
}

// ---- #9 unified timeline ----

enum TimelineKind { broadcast, watched, collected, updated }

class TimelineEvent {
  const TimelineEvent({
    required this.at,
    required this.kind,
    required this.zone,
    required this.title,
    this.detail = '',
  });

  final DateTime at;
  final TimelineKind kind;
  final String zone;
  final String title;
  final String detail;
}

/// Merges events from every zone into one descending
/// timeline, dropping exact same-day duplicates.
List<TimelineEvent> buildUnifiedTimeline(
  List<TimelineEvent> events, {
  int limit = 100,
}) {
  final seen = <String>{};
  final unique = <TimelineEvent>[];
  for (final event in events) {
    final day = '${event.at.year}-${event.at.month}-${event.at.day}';
    final key =
        '$day|${event.kind.name}|${event.zone}|${normalizeHealthTitle(event.title)}|${event.detail}';
    if (seen.add(key)) unique.add(event);
  }
  unique.sort((a, b) => b.at.compareTo(a.at));
  return unique.take(limit).toList();
}

// ---- #10 cross-zone grouping ----

class CrossZoneGroup {
  const CrossZoneGroup({required this.title, required this.refs});
  final String title;
  final List<WorkRef> refs;

  Set<String> get zones => {for (final r in refs) r.zone};
}

/// Same normalized title present in at least two zones.
/// Matching is exact after normalization — near titles
/// are never guessed into a group.
List<CrossZoneGroup> groupCrossZone(List<WorkRef> refs) {
  final byTitle = <String, List<WorkRef>>{};
  for (final ref in refs) {
    if (ref.normalized.isEmpty) continue;
    byTitle.putIfAbsent(ref.normalized, () => []).add(ref);
  }
  final groups = <CrossZoneGroup>[];
  for (final group in byTitle.values) {
    final zones = {for (final r in group) r.zone};
    if (zones.length < 2) continue;
    final sorted = [...group]..sort((a, b) => a.zone.compareTo(b.zone));
    groups.add(CrossZoneGroup(title: sorted.first.title, refs: sorted));
  }
  groups.sort((a, b) => a.title.compareTo(b.title));
  return groups;
}
