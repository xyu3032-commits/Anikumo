import 'package:hive_ce/hive.dart';

import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/profile/app_profiles.dart';
import 'package:anikumo/services/social/bangumi_friends.dart';
import 'package:anikumo/services/stats/weekly_report.dart' show weekStartOf;
import 'package:anikumo/services/storage/storage.dart';

/// Batch 315 (#32): 观看时长排行榜.
///
/// Honest data boundary: a friend's real watch minutes
/// are not exposed by any public endpoint — only their
/// public collection updates are. So friend rows rank by
/// "works touched in the period" (distinct subjects
/// marked 在看/看过， from the B303 activity feed) and
/// their minutes stay null, labelled invisible in the
/// UI. My own row and the local-profile rows use the
/// real local history (same口径 as the weekly report:
/// one progress update = one episode, minutes = the
/// stored playback position).

enum LeaderboardPeriod { week, month }

/// [start, end) local range for [period] containing [now].
({DateTime start, DateTime end}) leaderboardRange(
  LeaderboardPeriod period,
  DateTime now,
) {
  return switch (period) {
    LeaderboardPeriod.week => (
        start: weekStartOf(now),
        end: weekStartOf(now).add(const Duration(days: 7)),
      ),
    LeaderboardPeriod.month => (
        start: DateTime(now.year, now.month),
        end: DateTime(now.year, now.month + 1),
      ),
  };
}

class LeaderboardRow {
  const LeaderboardRow({
    required this.name,
    this.avatar = '',
    required this.episodes,
    this.minutes,
    this.isMe = false,
    this.isProfile = false,
  });

  final String name;
  final String avatar;

  /// Episodes (mine / profiles) or works touched
  /// (friends — see the file doc).
  final int episodes;

  /// Null when not visible (friends).
  final int? minutes;
  final bool isMe;

  /// A local profile row (vs a Bangumi friend row).
  final bool isProfile;
}

/// Pure: episode / minute totals from local histories in
/// [start, end) — the weekly-report口径.
({int episodes, int minutes}) historyTotalsInRange(
  Iterable<History> histories,
  DateTime start,
  DateTime end,
) {
  var episodes = 0;
  var minutes = 0;
  for (final history in histories) {
    for (final progress in history.progresses.values) {
      final updated = DateTime.fromMillisecondsSinceEpoch(
        progress.effectiveUpdatedAtMs(history.lastWatchTime),
      );
      if (!updated.isBefore(start) && updated.isBefore(end)) {
        episodes += 1;
        minutes += progress.progress.inMinutes;
      }
    }
  }
  return (episodes: episodes, minutes: minutes);
}

/// Pure: one row per friend — distinct subjects marked
/// 在看 (3) or 看过 (2) inside the range. Friends with
/// no visible activity still get a zero row (they are on
/// the board, just inactive), minutes always null.
List<LeaderboardRow> friendLeaderboardRows(
  List<BangumiFriend> friends,
  List<FriendActivity> activity,
  LeaderboardPeriod period,
  DateTime now,
) {
  final range = leaderboardRange(period, now);
  final touched = <String, Set<int>>{};
  for (final row in activity) {
    if (row.collectionType != 2 && row.collectionType != 3) continue;
    final at = row.updatedAt;
    if (at == null || at.isBefore(range.start) || !at.isBefore(range.end)) {
      continue;
    }
    touched.putIfAbsent(row.friend.username, () => {}).add(row.subjectId);
  }
  return [
    for (final friend in friends)
      LeaderboardRow(
        name: friend.displayName,
        avatar: friend.avatar,
        episodes: touched[friend.username]?.length ?? 0,
      ),
  ];
}

/// Pure: my row from local histories.
LeaderboardRow myLeaderboardRow(
  Iterable<History> histories,
  LeaderboardPeriod period,
  DateTime now, {
  required String name,
}) {
  final range = leaderboardRange(period, now);
  final totals = historyTotalsInRange(histories, range.start, range.end);
  return LeaderboardRow(
    name: name,
    episodes: totals.episodes,
    minutes: totals.minutes,
    isMe: true,
  );
}

/// Pure: rank order — episodes desc, then minutes desc
/// (invisible minutes last), then name for stability.
List<LeaderboardRow> sortLeaderboardRows(List<LeaderboardRow> rows) {
  final sorted = [...rows];
  sorted.sort((a, b) {
    final byEpisodes = b.episodes.compareTo(a.episodes);
    if (byEpisodes != 0) return byEpisodes;
    final am = a.minutes;
    final bm = b.minutes;
    if (am != null && bm != null && am != bm) return bm.compareTo(am);
    if (am != null && bm == null) return -1;
    if (am == null && bm != null) return 1;
    return a.name.compareTo(b.name);
  });
  return sorted;
}

abstract final class WatchLeaderboardService {
  /// Local-profile board: every profile's real totals.
  /// The active profile reads the already-open box; other
  /// profiles' histories boxes are opened read-only in
  /// effect (values copied out, box closed again). A
  /// profile whose box cannot be opened ranks as zero
  /// rather than failing the whole board.
  static Future<List<LeaderboardRow>> profileRows(
    LeaderboardPeriod period,
    DateTime now,
  ) async {
    final range = leaderboardRange(period, now);
    final rows = <LeaderboardRow>[];
    for (final profile in AppProfiles.profiles) {
      var histories = const <History>[];
      if (profile.id == AppProfiles.activeId) {
        histories = GStorage.histories.values.toList();
      } else {
        Box<History>? box;
        try {
          box = await Hive.openBox<History>(
            ProfileRegistry.boxName('histories', profile.id),
          );
          histories = box.values.toList();
        } catch (_) {
          histories = const [];
        } finally {
          try {
            await box?.close();
          } catch (_) {}
        }
      }
      final totals = historyTotalsInRange(histories, range.start, range.end);
      rows.add(
        LeaderboardRow(
          name: profile.name,
          episodes: totals.episodes,
          minutes: totals.minutes,
          isMe: profile.id == AppProfiles.activeId,
          isProfile: true,
        ),
      );
    }
    return sortLeaderboardRows(rows);
  }
}
