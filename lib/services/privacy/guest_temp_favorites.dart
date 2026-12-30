import 'dart:convert';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B383 (#19): guest temporary favorites.
///
/// In guest mode the owner's favorites are hidden — and a
/// guest tapping 收藏 used to write into the owner's
/// collectibles, polluting them. Now guest collects land
/// in this separate temporary list instead: visible and
/// exportable from the My-page guest banner, never merged
/// into the owner's data, and clearable in one tap.
/// B387 (#2/#12): all four zones divert here (anime /
/// manga / novel / film), each entry carrying its zone
/// and collect type; the export writes both fields per
/// line so the guest can tell the zones apart on their
/// own device. The owner can still reach the list after
/// guest mode ends (My-page banner) to export or clear it.
class GuestTempFavorite {
  const GuestTempFavorite({
    required this.id,
    required this.title,
    required this.type,
    required this.atMs,
    this.zone = 'anime',
    this.key = '',
  });

  /// Anime bangumi id; 0 for the other zones, whose
  /// identity is the string [key] instead.
  final int id;
  final String title;

  /// Collect type 1-5, same semantics as collectibles
  /// (non-anime zones use 2 = collected).
  final int type;
  final int atMs;

  /// 'anime' | 'manga' | 'novel' | 'film'.
  final String zone;

  /// Zone-local identity: manga 'source:id', novel
  /// storageKey, film mediaId; '' for anime (uses [id]).
  final String key;

  /// Unique across zones — the upsert/remove identity.
  String get uniqueKey => zone == 'anime' ? 'anime:$id' : '$zone:$key';

  Map<String, Object?> toJson() => {
    'id': id,
    't': title,
    'y': type,
    'at': atMs,
    'z': zone,
    'k': key,
  };

  static GuestTempFavorite? fromJson(Object? json) {
    if (json is! Map) return null;
    final title = json['t'];
    if (title is! String || title.isEmpty) return null;
    final zone = json['z'] is String ? json['z'] as String : 'anime';
    final key = json['k'] is String ? json['k'] as String : '';
    final id = json['id'] is num ? (json['id'] as num).toInt() : 0;
    // Pre-B387 rows are anime-only and must carry an id;
    // other zones must carry their string key.
    if (zone == 'anime' ? id == 0 : key.isEmpty) return null;
    return GuestTempFavorite(
      id: id,
      title: title,
      type: json['y'] is num ? (json['y'] as num).toInt() : 2,
      atMs: json['at'] is num ? (json['at'] as num).toInt() : 0,
      zone: zone,
      key: key,
    );
  }
}

abstract final class GuestTempFavorites {
  static const int cap = 200;

  static List<GuestTempFavorite> decodeAll(String raw) {
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [for (final item in decoded) ?GuestTempFavorite.fromJson(item)];
      }
    } catch (_) {}
    return const [];
  }

  static String encodeAll(List<GuestTempFavorite> items) =>
      jsonEncode([for (final e in items) e.toJson()]);

  /// Upserts by unique key (newest first), capped.
  static List<GuestTempFavorite> upsert(
    List<GuestTempFavorite> items,
    GuestTempFavorite entry,
  ) {
    final next = [
      entry,
      for (final e in items)
        if (e.uniqueKey != entry.uniqueKey) e,
    ];
    return next.length > cap ? next.sublist(0, cap) : next;
  }

  static List<GuestTempFavorite> remove(
    List<GuestTempFavorite> items,
    int id,
  ) => removeKey(items, 'anime:$id');

  static List<GuestTempFavorite> removeKey(
    List<GuestTempFavorite> items,
    String uniqueKey,
  ) => [
    for (final e in items)
      if (e.uniqueKey != uniqueKey) e,
  ];

  static bool containsKey(List<GuestTempFavorite> items, String uniqueKey) =>
      items.any((e) => e.uniqueKey == uniqueKey);

  /// B387 (#12): one work per line as
  /// `title<TAB>zone<TAB>type` — the zone (anime/manga/
  /// novel/film) and collect type ride along so the
  /// four zones stay distinguishable after export.
  static String exportTxt(List<GuestTempFavorite> items) => items
      .map((e) => '${e.title}\t${e.zone}\t${e.type}')
      .join('\n');

  static List<GuestTempFavorite> items() =>
      decodeAll(readSettingOrDefault(SettingsKeys.guestTempFavoritesJson));

  static Future<void> _save(List<GuestTempFavorite> items) async {
    try {
      await GStorage.putSetting(
        SettingsKeys.guestTempFavoritesJson,
        encodeAll(items),
      );
    } catch (_) {}
  }

  static Future<void> add({
    required int id,
    required String title,
    required int type,
  }) => addZone(zone: 'anime', key: '$id', id: id, title: title, type: type);

  /// B387 (#2): non-anime guest collect (manga / novel /
  /// film) — same temporary list, zone-tagged.
  static Future<void> addZone({
    required String zone,
    required String key,
    required String title,
    int id = 0,
    int type = 2,
  }) => _save(
    upsert(
      items(),
      GuestTempFavorite(
        id: id,
        title: title,
        type: type,
        atMs: DateTime.now().millisecondsSinceEpoch,
        zone: zone,
        key: zone == 'anime' ? '' : key,
      ),
    ),
  );

  static Future<void> delete(int id) => _save(remove(items(), id));

  static Future<void> deleteKey(String uniqueKey) =>
      _save(removeKey(items(), uniqueKey));

  static bool has(String uniqueKey) => containsKey(items(), uniqueKey);

  /// Guest mode read straight from settings, for store
  /// layers that must not import the UI-side PrivacyGate.
  static bool get guestActive {
    try {
      return readSettingOrDefault(SettingsKeys.guestMode);
    } catch (_) {
      return false;
    }
  }

  static Future<void> clear() => _save(const []);
}
