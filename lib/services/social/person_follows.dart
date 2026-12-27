import 'dart:convert';

import 'package:anikumo/modules/person/person_full_item.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 303 (#8): followed persons (voice actors /
/// staff) with new-work alerts.
///
/// Following stores the person's known subject ids as a
/// snapshot; a check re-reads the person's subjects and
/// diffs — ids not in the snapshot are new works and go
/// to the notification inbox (system notification too,
/// quiet hours respected via showExternal). The first
/// snapshot is taken at follow time so existing works
/// never alert.

/// B365 (#65): follow kinds — voice actor / director /
/// studio (production company) / other staff. Stored on
/// the follow so the list can group and label them; old
/// records without a kind read as [personFollowKindStaff].
const String personFollowKindVoice = 'voice';
const String personFollowKindDirector = 'director';
const String personFollowKindStudio = 'studio';
const String personFollowKindStaff = 'staff';

/// Pure classification from Bangumi careers + the staff
/// roles on the person's subjects. Studio wins first
/// (a company entry), then director roles, then voice.
String classifyPersonFollowKind({
  required List<String> careers,
  required List<PersonSubjectEntry> subjects,
}) {
  final roles = [for (final s in subjects) s.staff];
  bool roleHas(List<String> needles) =>
      roles.any((r) => needles.any(r.contains));
  if (careers.contains('producer') ||
      roleHas(const ['动画制作', '制作公司', '制作'])) {
    return personFollowKindStudio;
  }
  if (roleHas(const ['导演', '监督', '監督', '总导演'])) {
    return personFollowKindDirector;
  }
  if (careers.contains('seiyu')) return personFollowKindVoice;
  return personFollowKindStaff;
}

/// Chinese source label for a follow kind (S.t key).
String personFollowKindLabel(String kind) => switch (kind) {
  personFollowKindVoice => '声优',
  personFollowKindDirector => '导演',
  personFollowKindStudio => '制作组',
  _ => '制作人员',
};

class PersonFollow {
  const PersonFollow({
    required this.personId,
    required this.name,
    required this.image,
    required this.knownSubjectIds,
    required this.latestSubjectName,
    this.kind = personFollowKindStaff,
  });

  /// B365 (#65): voice / director / studio / staff.
  final String kind;

  final int personId;
  final String name;
  final String image;
  final List<int> knownSubjectIds;

  /// Name of the newest known work, for the follow list.
  final String latestSubjectName;

  PersonFollow copyWith({
    List<int>? knownSubjectIds,
    String? latestSubjectName,
    String? name,
    String? image,
    String? kind,
  }) => PersonFollow(
    personId: personId,
    name: name ?? this.name,
    image: image ?? this.image,
    knownSubjectIds: knownSubjectIds ?? this.knownSubjectIds,
    latestSubjectName: latestSubjectName ?? this.latestSubjectName,
    kind: kind ?? this.kind,
  );

  Map<String, dynamic> toJson() => {
    'id': personId,
    'name': name,
    'img': image,
    'known': knownSubjectIds,
    'latest': latestSubjectName,
    'kind': kind,
  };

  static PersonFollow? fromJson(dynamic value) {
    if (value is! Map) return null;
    final id = value['id'] is num ? (value['id'] as num).toInt() : 0;
    if (id == 0) return null;
    return PersonFollow(
      personId: id,
      name: value['name']?.toString() ?? '',
      image: value['img']?.toString() ?? '',
      knownSubjectIds: [
        if (value['known'] is List)
          for (final e in value['known'] as List)
            if (e is num) e.toInt(),
      ],
      latestSubjectName: value['latest']?.toString() ?? '',
      kind: switch (value['kind']?.toString()) {
        personFollowKindVoice => personFollowKindVoice,
        personFollowKindDirector => personFollowKindDirector,
        personFollowKindStudio => personFollowKindStudio,
        _ => personFollowKindStaff,
      },
    );
  }
}

/// Pure codec for the follow list.
List<PersonFollow> decodePersonFollows(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [for (final e in decoded) ?PersonFollow.fromJson(e)];
    }
  } catch (_) {}
  return const [];
}

String encodePersonFollows(List<PersonFollow> follows) =>
    jsonEncode([for (final f in follows) f.toJson()]);

/// Pure: subjects present now but absent from the
/// snapshot — the new works. Order follows [current].
List<PersonSubjectEntry> newPersonWorks(
  List<int> knownSubjectIds,
  List<PersonSubjectEntry> current,
) {
  final known = knownSubjectIds.toSet();
  return [
    for (final entry in current)
      if (entry.id != 0 && !known.contains(entry.id)) entry,
  ];
}

/// B364 (#64): works that can be one-tap collected from
/// a person's page — anime subjects not already in the
/// collection (existing type is never overwritten).
List<PersonSubjectEntry> collectablePersonWorks(
  List<PersonSubjectEntry> subjects,
  Set<int> collectedIds,
) {
  final seen = <int>{};
  return [
    for (final entry in subjects)
      if (entry.id != 0 &&
          (entry.type == 0 || entry.type == 2) &&
          !collectedIds.contains(entry.id) &&
          seen.add(entry.id))
        entry,
  ];
}

String personSubjectDisplayName(PersonSubjectEntry entry) =>
    entry.nameCn.isNotEmpty ? entry.nameCn : entry.name;

/// B348: merges a fresh subject list into the known
/// snapshot as a UNION. Replacing the snapshot meant an
/// empty/partial response (weak network, source hiccup)
/// wiped it, and the next healthy check then announced
/// the person's whole back-catalogue as new works.
List<int> mergeKnownSubjectIds(
  List<int> known,
  List<PersonSubjectEntry> current,
) {
  final merged = <int>[...known];
  final seen = known.toSet();
  for (final entry in current) {
    if (entry.id != 0 && seen.add(entry.id)) merged.add(entry.id);
  }
  return merged;
}

abstract final class PersonFollowStore {
  static bool _checking = false;
  static List<PersonFollow> follows() =>
      decodePersonFollows(readSettingOrDefault(SettingsKeys.personFollowsJson));

  static bool isFollowing(int personId) =>
      follows().any((f) => f.personId == personId);

  static Future<void> _save(List<PersonFollow> follows) => GStorage.putSetting(
    SettingsKeys.personFollowsJson,
    encodePersonFollows(follows),
  );

  /// Follows with [subjects] as the baseline snapshot
  /// (pass the already-loaded list when available).
  static Future<void> follow({
    required int personId,
    required String name,
    required String image,
    required List<PersonSubjectEntry> subjects,
    String kind = personFollowKindStaff,
  }) async {
    final current = follows();
    if (current.any((f) => f.personId == personId)) return;
    await _save([
      ...current,
      PersonFollow(
        personId: personId,
        name: name,
        image: image,
        knownSubjectIds: [
          for (final s in subjects)
            if (s.id != 0) s.id,
        ],
        latestSubjectName: subjects.isEmpty
            ? ''
            : personSubjectDisplayName(subjects.first),
        kind: kind,
      ),
    ]);
  }

  static Future<void> unfollow(int personId) => _save([
    for (final f in follows())
      if (f.personId != personId) f,
  ]);

  /// Launch / follow-page check: diffs every followed
  /// person, alerts on new works, refreshes snapshots.
  /// Throttled to twice a day unless [force]. Returns
  /// the number of new works found.
  static Future<int> checkNewWorks({bool force = false}) async {
    // B348: launch check + follow-page check racing would
    // both diff the same snapshot and double-announce.
    if (_checking) return 0;
    _checking = true;
    try {
      return await _checkNewWorks(force: force);
    } finally {
      _checking = false;
    }
  }

  static Future<int> _checkNewWorks({required bool force}) async {
    final current = follows();
    if (current.isEmpty) return 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!force) {
      final last = readSettingOrDefault(SettingsKeys.personFollowLastCheckMs);
      if (last > 0 && nowMs - last < const Duration(hours: 12).inMilliseconds) {
        return 0;
      }
    }
    var found = 0;
    var anySuccess = false;
    final updated = <PersonFollow>[];
    for (final follow in current) {
      try {
        final subjects = await BangumiApi.getPersonSubjectsByID(
          follow.personId,
        );
        if (subjects.isEmpty) {
          // B348: an empty answer is a failed/partial fetch,
          // not "this person has no works" — keep the old
          // snapshot untouched (see mergeKnownSubjectIds).
          updated.add(follow);
          continue;
        }
        anySuccess = true;
        final fresh = newPersonWorks(follow.knownSubjectIds, subjects);
        if (fresh.isNotEmpty) {
          found += fresh.length;
          await UpdateNotificationService.showExternal(
            key: 'person:${follow.personId}',
            title: S.f('{} 有新作品', [follow.name]),
            body: [
              for (final work in fresh.take(3)) personSubjectDisplayName(work),
              if (fresh.length > 3) S.f('等 {} 部', [fresh.length]),
            ].join('、'),
          );
        }
        updated.add(
          follow.copyWith(
            knownSubjectIds: mergeKnownSubjectIds(
              follow.knownSubjectIds,
              subjects,
            ),
            latestSubjectName: subjects.isEmpty
                ? follow.latestSubjectName
                : personSubjectDisplayName(subjects.first),
          ),
        );
      } catch (_) {
        updated.add(follow);
      }
    }
    await _save(updated);
    // B348: stamp the 12 h throttle only when at least one
    // person was actually reached; an offline launch used
    // to suppress the check for the next 12 hours.
    if (anySuccess) {
      await GStorage.putSetting(SettingsKeys.personFollowLastCheckMs, nowMs);
    }
    return found;
  }
}
