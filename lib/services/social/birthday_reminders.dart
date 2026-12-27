import 'dart:convert';
import 'package:anikumo/modules/character/character_full_item.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/social/person_follows.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
class CharacterFollow {
  const CharacterFollow({
    required this.characterId,
    required this.name,
    required this.image,
  });
  final int characterId;
  final String name;
  final String image;
  Map<String, dynamic> toJson() => {
    'id': characterId,
    'name': name,
    'img': image,
  };

  static CharacterFollow? fromJson(dynamic value) {
    if (value is! Map) return null;
    final id = value['id'] is num ? (value['id'] as num).toInt() : 0;
    if (id == 0) return null;
    return CharacterFollow(
      characterId: id,
      name: value['name']?.toString() ?? '',
      image: value['img']?.toString() ?? '',
    );
  }
}

List<CharacterFollow> decodeCharacterFollows(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [for (final e in decoded) ?CharacterFollow.fromJson(e)];
    }
  } catch (_) {}
  return const [];
}

String encodeCharacterFollows(List<CharacterFollow> follows) =>
    jsonEncode([for (final f in follows) f.toJson()]);

class BirthdayEntry {
  const BirthdayEntry({
    required this.kind,
    required this.id,
    required this.name,
    required this.image,
    required this.month,
    required this.day,
    required this.raw,
  });

  final String kind;
  final int id;
  final String name;
  final String image;
  final int month;
  final int day;

  final String raw;

  bool get hasBirthday => month >= 1 && month <= 12 && day >= 1 && day <= 31;

  bool isOn(DateTime date) =>
      hasBirthday && month == date.month && day == date.day;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'id': id,
    'name': name,
    'img': image,
    'm': month,
    'd': day,
    'raw': raw,
  };

  static BirthdayEntry? fromJson(dynamic value) {
    if (value is! Map) return null;
    final id = value['id'] is num ? (value['id'] as num).toInt() : 0;
    if (id == 0) return null;
    int numOf(String key) =>
        value[key] is num ? (value[key] as num).toInt() : 0;
    return BirthdayEntry(
      kind: value['kind']?.toString() ?? 'person',
      id: id,
      name: value['name']?.toString() ?? '',
      image: value['img']?.toString() ?? '',
      month: numOf('m'),
      day: numOf('d'),
      raw: value['raw']?.toString() ?? '',
    );
  }
}

List<BirthdayEntry> decodeBirthdayCache(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [for (final e in decoded) ?BirthdayEntry.fromJson(e)];
    }
  } catch (_) {}
  return const [];
}

String encodeBirthdayCache(List<BirthdayEntry> entries) =>
    jsonEncode([for (final e in entries) e.toJson()]);

({int month, int day})? parseBirthdayText(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final cn = RegExp(r'(\d{1,2})\s*月\s*(\d{1,2})\s*日').firstMatch(text);
  if (cn != null) {
    return _valid(int.parse(cn.group(1)!), int.parse(cn.group(2)!));
  }
  final iso = RegExp(r'(?:\d{4}[-/])?(\d{1,2})[-/](\d{1,2})').firstMatch(text);
  if (iso != null) {
    return _valid(int.parse(iso.group(1)!), int.parse(iso.group(2)!));
  }
  return null;
}

({int month, int day})? _valid(int month, int day) =>
    (month >= 1 && month <= 12 && day >= 1 && day <= 31)
    ? (month: month, day: day)
    : null;

({int month, int day, String raw}) birthdayFromInfobox(
  List<CharacterInfoField> infobox,
) {
  for (final field in infobox) {
    if (field.key == '生日' || field.key.toLowerCase() == 'birthday') {
      final parsed = parseBirthdayText(field.value);
      if (parsed != null) {
        return (month: parsed.month, day: parsed.day, raw: field.value);
      }
      return (month: 0, day: 0, raw: field.value);
    }
  }
  return (month: 0, day: 0, raw: '');
}

List<BirthdayEntry> birthdaysOn(List<BirthdayEntry> entries, DateTime date) {
  final hits = [
    for (final e in entries)
      if (e.isOn(date)) e,
  ];
  hits.sort((a, b) {
    final byKind = a.kind.compareTo(b.kind);
    return byKind != 0 ? byKind : a.name.compareTo(b.name);
  });
  return hits;
}

abstract final class BirthdayReminderStore {
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.birthdayReminderEnabled);

  static List<CharacterFollow> characterFollows() => decodeCharacterFollows(
    readSettingOrDefault(SettingsKeys.characterFollowsJson),
  );

  static bool isFollowingCharacter(int characterId) =>
      characterFollows().any((f) => f.characterId == characterId);

  static Future<void> followCharacter(CharacterFollow follow) async {
    final current = characterFollows();
    if (current.any((f) => f.characterId == follow.characterId)) return;
    await GStorage.putSetting(
      SettingsKeys.characterFollowsJson,
      encodeCharacterFollows([...current, follow]),
    );
  }

  static Future<void> unfollowCharacter(int characterId) => GStorage.putSetting(
    SettingsKeys.characterFollowsJson,
    encodeCharacterFollows([
      for (final f in characterFollows())
        if (f.characterId != characterId) f,
    ]),
  );

  static List<BirthdayEntry> cache() =>
      decodeBirthdayCache(readSettingOrDefault(SettingsKeys.birthdayCacheJson));

  static List<BirthdayEntry> todayFromCache([DateTime? now]) =>
      enabled ? birthdaysOn(cache(), now ?? DateTime.now()) : const [];

  static bool _checking = false;

  static Future<List<BirthdayEntry>> checkAndNotify({
    bool force = false,
  }) async {
    if (_checking || !enabled) return todayFromCache();
    _checking = true;
    try {
      final entries = await _refresh();
      final now = DateTime.now();
      final today = birthdaysOn(entries, now);
      if (today.isEmpty) return today;
      final dayKey =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      if (!force &&
          readSettingOrDefault(SettingsKeys.birthdayNotifiedDay) == dayKey) {
        return today;
      }
      await GStorage.putSetting(SettingsKeys.birthdayNotifiedDay, dayKey);
      await UpdateNotificationService.showExternal(
        key: 'birthday:$dayKey',
        title: S.t('今天是生日'),
        body: S.f('{} 今天生日，去送上祝福吧', [today.map((e) => e.name).join('、')]),
      );
      return today;
    } catch (_) {
      return todayFromCache();
    } finally {
      _checking = false;
    }
  }

  static Future<List<BirthdayEntry>> _refresh() async {
    final previous = {for (final e in cache()) '${e.kind}:${e.id}': e};
    final entries = <BirthdayEntry>[];
    for (final follow in characterFollows()) {
      entries.add(
        await _fetch(
          kind: 'character',
          id: follow.characterId,
          name: follow.name,
          image: follow.image,
          previous: previous['character:${follow.characterId}'],
        ),
      );
    }
    for (final follow in PersonFollowStore.follows()) {
      entries.add(
        await _fetch(
          kind: 'person',
          id: follow.personId,
          name: follow.name,
          image: follow.image,
          previous: previous['person:${follow.personId}'],
        ),
      );
    }
    await GStorage.putSetting(
      SettingsKeys.birthdayCacheJson,
      encodeBirthdayCache(entries),
    );
    return entries;
  }

  static Future<BirthdayEntry> _fetch({
    required String kind,
    required int id,
    required String name,
    required String image,
    required BirthdayEntry? previous,
  }) async {
    try {
      final infobox = kind == 'character'
          ? (await BangumiApi.getCharacterByCharacterID(id)).infobox
          : (await BangumiApi.getPersonByID(id)).infobox;
      final found = birthdayFromInfobox(infobox);
      // An empty infobox usually means the fetch failed
      // (template item) — keep the cached birthday.
      if (infobox.isEmpty && previous != null) return previous;
      return BirthdayEntry(
        kind: kind,
        id: id,
        name: name,
        image: image,
        month: found.month,
        day: found.day,
        raw: found.raw,
      );
    } catch (_) {
      return previous ??
          BirthdayEntry(
            kind: kind,
            id: id,
            name: name,
            image: image,
            month: 0,
            day: 0,
            raw: '',
          );
    }
  }
}
