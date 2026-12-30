import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/collect/watch_progress.dart';
import 'package:anikumo/services/privacy/guest_temp_favorites.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B390 (#6): smart stale-collection reminders.
///
/// Three groups, all from real local fields only:
/// - [StaleCollectKind.longUnwatched]: type 1 （在看） whose
///   last activity (latest history watch, else collect
///   time) is at least [watchingDays] old.
/// - [StaleCollectKind.suspectedFinished]: type 1/3 with a
///   known total, not finished by the user, and an air
///   date old enough that a weekly broadcast would have
///   ended at least [finishedGraceDays] ago. Local data
///   has no trustworthy "finished airing" flag
///   (airWeekday is derived from airDate, 0 only marks
///   placeholder items), so this is explicitly a
///   *suspected* finish, never a confirmed one. A title
///   in this group is not repeated in longUnwatched.
/// - [StaleCollectKind.longWanted]: type 2 （想看） whose
///   last activity is at least [wantedDays] old.
///
/// Type 3 （搁置） is excluded from longUnwatched on
/// purpose: shelving is intentional and the win-back
/// flow (B365) already covers it.
///
/// Threshold defaults below; the page keeps adjustments
/// in local state for now. Suggested persisted setting
/// key when wired up: `collectStaleDays` (watching) and
/// `collectStaleWantedDays` (wanted).
const int defaultStaleWatchingDays = 30;
const int defaultStaleWantedDays = 90;
const int finishedGraceDays = 30;

enum StaleCollectKind { longUnwatched, suspectedFinished, longWanted }

class StaleCollectEntry {
  const StaleCollectEntry({
    required this.collected,
    required this.kind,
    required this.daysSinceActivity,
    required this.watchedEpisodes,
    required this.lastActivity,
  });

  final CollectedBangumi collected;
  final StaleCollectKind kind;

  /// Whole days between [lastActivity] and "now".
  final int daysSinceActivity;
  final int watchedEpisodes;
  final DateTime lastActivity;

  int get totalEpisodes => collected.bangumiItem.totalEpisodes;
  String get title {
    final item = collected.bangumiItem;
    return item.nameCn.isNotEmpty ? item.nameCn : item.name;
  }
}

class StaleCollectReport {
  const StaleCollectReport({
    this.longUnwatched = const [],
    this.suspectedFinished = const [],
    this.longWanted = const [],
  });

  final List<StaleCollectEntry> longUnwatched;
  final List<StaleCollectEntry> suspectedFinished;
  final List<StaleCollectEntry> longWanted;

  int get total =>
      longUnwatched.length + suspectedFinished.length + longWanted.length;
  bool get isEmpty => total == 0;

  List<StaleCollectEntry> ofKind(StaleCollectKind kind) => switch (kind) {
        StaleCollectKind.longUnwatched => longUnwatched,
        StaleCollectKind.suspectedFinished => suspectedFinished,
        StaleCollectKind.longWanted => longWanted,
      };
}

/// True when [airDate] + one week per episode ended at
/// least [finishedGraceDays] before [now]. Unparseable
/// or future air dates never count.
bool suspectedFinishedAiring({
  required String airDate,
  required int totalEpisodes,
  required DateTime now,
}) {
  if (totalEpisodes <= 0) return false;
  final start = DateTime.tryParse(airDate.trim());
  if (start == null || start.isAfter(now)) return false;
  final estimatedEnd = start.add(
    Duration(days: totalEpisodes * 7 + finishedGraceDays),
  );
  return !now.isBefore(estimatedEnd);
}

/// Pure computation. [isHidden] receives bangumi ids to
/// drop (privacy space); guest filtering is the loader's
/// job because it reads settings.
StaleCollectReport computeStaleCollect({
  required List<CollectedBangumi> collectibles,
  required List<History> histories,
  required DateTime now,
  int watchingDays = defaultStaleWatchingDays,
  int wantedDays = defaultStaleWantedDays,
  bool Function(int bangumiId)? isHidden,
}) {
  final watchedById = watchedEpisodesById(histories);
  final lastWatchById = <int, DateTime>{};
  for (final history in histories) {
    final id = history.bangumiItem.id;
    final at = history.lastWatchTime;
    if (lastWatchById[id] == null || at.isAfter(lastWatchById[id]!)) {
      lastWatchById[id] = at;
    }
  }

  final groups = <StaleCollectKind, List<StaleCollectEntry>>{
    for (final kind in StaleCollectKind.values) kind: [],
  };

  for (final collected in collectibles) {
    final item = collected.bangumiItem;
    if (isHidden?.call(item.id) ?? false) continue;
    if (collected.type != 1 && collected.type != 2 && collected.type != 3) {
      continue;
    }
    final watched = watchedById[item.id] ?? 0;
    final lastWatch = lastWatchById[item.id];
    final lastActivity = (lastWatch != null &&
            lastWatch.isAfter(collected.time))
        ? lastWatch
        : collected.time;
    final days = now.difference(lastActivity).inDays;
    if (days < 0) continue;

    StaleCollectEntry entry(StaleCollectKind kind) => StaleCollectEntry(
          collected: collected,
          kind: kind,
          daysSinceActivity: days,
          watchedEpisodes: watched,
          lastActivity: lastActivity,
        );

    final unfinished = item.totalEpisodes > 0 && watched < item.totalEpisodes;
    if ((collected.type == 1 || collected.type == 3) &&
        unfinished &&
        suspectedFinishedAiring(
          airDate: item.airDate,
          totalEpisodes: item.totalEpisodes,
          now: now,
        )) {
      groups[StaleCollectKind.suspectedFinished]!
          .add(entry(StaleCollectKind.suspectedFinished));
    } else if (collected.type == 1 && days >= watchingDays) {
      groups[StaleCollectKind.longUnwatched]!
          .add(entry(StaleCollectKind.longUnwatched));
    } else if (collected.type == 2 && days >= wantedDays) {
      groups[StaleCollectKind.longWanted]!
          .add(entry(StaleCollectKind.longWanted));
    }
  }

  for (final list in groups.values) {
    list.sort((a, b) => b.daysSinceActivity.compareTo(a.daysSinceActivity));
  }
  return StaleCollectReport(
    longUnwatched: groups[StaleCollectKind.longUnwatched]!,
    suspectedFinished: groups[StaleCollectKind.suspectedFinished]!,
    longWanted: groups[StaleCollectKind.longWanted]!,
  );
}

/// Reads local storage. Guest mode and locked
/// privacy-space works never surface.
StaleCollectReport loadStaleCollect({
  int watchingDays = defaultStaleWatchingDays,
  int wantedDays = defaultStaleWantedDays,
  DateTime? now,
}) {
  if (GuestTempFavorites.guestActive) return const StaleCollectReport();
  final hidden = PrivacySpace.hiddenChecker();
  return computeStaleCollect(
    collectibles: GStorage.collectibles.values.toList(),
    histories: GStorage.histories.values.toList(),
    now: now ?? DateTime.now(),
    watchingDays: watchingDays,
    wantedDays: wantedDays,
    isHidden: (id) => hidden('anime:$id'),
  );
}
