import 'package:anikumo/modules/person/person_full_item.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/social/person_follows.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B386 (#36): completion plan for followed voice actors
/// / studios — of each followed person's anime works,
/// how many are already watched (collect type 4), how
/// many are collected but unfinished, and the pending
/// list to work through. Read-only: nothing is
/// collected or marked automatically.
class PersonCompletion {
  const PersonCompletion({
    required this.follow,
    required this.total,
    required this.watched,
    required this.inProgress,
    required this.pending,
  });

  final PersonFollow follow;

  /// Anime works (type 2 / unknown) after de-duplication.
  final int total;

  /// Collect type 4 （看过）.
  final int watched;

  /// Collected but not finished (types 1/2/3; type 5
  /// 抛弃 counts as neither watched nor pending).
  final int inProgress;

  /// Not collected at all, in source order.
  final List<PersonSubjectEntry> pending;

  double get ratio => total <= 0 ? 0 : watched / total;
}

/// Pure plan builder. [collectTypes] maps bangumiId to
/// the local collect type (1在看 2想看 3搁置 4看过 5抛弃）.
PersonCompletion buildPersonCompletion(
  PersonFollow follow,
  List<PersonSubjectEntry> subjects,
  Map<int, int> collectTypes,
) {
  final seen = <int>{};
  var total = 0;
  var watched = 0;
  var inProgress = 0;
  final pending = <PersonSubjectEntry>[];
  for (final entry in subjects) {
    if (entry.id == 0 || !seen.add(entry.id)) continue;
    if (entry.type != 0 && entry.type != 2) continue;
    total++;
    switch (collectTypes[entry.id]) {
      case 4:
        watched++;
      case 1:
      case 2:
      case 3:
        inProgress++;
      case 5:
        break; // dropped: neither watched nor pending
      default:
        pending.add(entry);
    }
  }
  return PersonCompletion(
    follow: follow,
    total: total,
    watched: watched,
    inProgress: inProgress,
    pending: pending,
  );
}

abstract final class PersonCompletionPlan {
  /// Loads every followed person's subjects and builds
  /// the plan. A person whose fetch fails is skipped
  /// (never shown as 0% complete). Sorted by pending
  /// count descending so the biggest backlog is first.
  static Future<List<PersonCompletion>> load() async {
    final collectTypes = <int, int>{
      for (final c in GStorage.collectibles.values)
        c.bangumiItem.id: c.type,
    };
    final plans = <PersonCompletion>[];
    for (final follow in PersonFollowStore.follows()) {
      try {
        final subjects = await BangumiApi.getPersonSubjectsByID(
          follow.personId,
        );
        if (subjects.isEmpty) continue;
        plans.add(buildPersonCompletion(follow, subjects, collectTypes));
      } catch (_) {
        continue;
      }
    }
    plans.sort((a, b) => b.pending.length.compareTo(a.pending.length));
    return plans;
  }
}
