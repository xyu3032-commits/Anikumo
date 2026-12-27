// Reader settings model for the manga zone, mirroring Venera's
// reading options: gallery (paged) modes in both directions plus
// a continuous (webtoon) mode.

import 'dart:convert';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/settings_keys.dart';
import 'package:anikumo/services/storage/storage.dart';

abstract final class MangaReaderModes {
  /// Paged, pages advance left → right (manhua / western style).
  static const galleryLtr = 'galleryLTR';

  /// Paged, pages advance right → left (manga style).
  static const galleryRtl = 'galleryRTL';

  /// Continuous vertical scroll.
  static const continuous = 'continuous';

  static const labels = <String, String>{
    galleryLtr: '分页 · 从左到右',
    galleryRtl: '分页 · 从右到左（日漫）',
    continuous: '连续滚动 · 条漫',
  };
}

/// Normalizes a stored reader mode, migrating the first version's
/// 'paged' / 'scroll' values to the Venera-style mode names.
String normalizeMangaReaderMode(String raw) {
  return switch (raw) {
    MangaReaderModes.galleryLtr ||
    MangaReaderModes.galleryRtl ||
    MangaReaderModes.continuous => raw,
    'scroll' => MangaReaderModes.continuous,
    _ => MangaReaderModes.galleryLtr,
  };
}

/// Batch 271: per-work reader-mode memory. A vertical-scroll
/// webtoon and a right-to-left manga want different modes;
/// the reader's mode button stores the choice against the
/// work's key and it wins over the global mode on entry.
abstract final class MangaReaderModeMemory {
  /// The pure map transform behind [modeForWork] (tested).
  static String? modeInMap(Map<String, dynamic> map, String workKey) {
    final value = map[workKey];
    if (value is! String || value.isEmpty) return null;
    return normalizeMangaReaderMode(value);
  }

  static Map<String, dynamic> decodeMap(String raw) {
    if (raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {}
    return const {};
  }

  /// B364 (#61): memory can be switched off (stored
  /// choices stay, they just stop applying).
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.mangaReaderModeMemoryEnabled);

  static String? modeForWork(String workKey) {
    if (!enabled) return null;
    return modeInMap(
      decodeMap(GStorage.getSetting(SettingsKeys.mangaReaderModeByWorkJson)),
      workKey,
    );
  }

  /// Pure: valid remembered entries, workKey → mode.
  static Map<String, String> entriesInMap(Map<String, dynamic> map) => {
    for (final e in map.entries)
      if (e.key.isNotEmpty && modeInMap(map, e.key) != null)
        e.key: modeInMap(map, e.key)!,
  };

  static Map<String, String> entries() => entriesInMap(
    decodeMap(GStorage.getSetting(SettingsKeys.mangaReaderModeByWorkJson)),
  );

  static Future<void> clearAll() =>
      GStorage.putSetting(SettingsKeys.mangaReaderModeByWorkJson, '');

  /// Pure cap: keep the newest [cap] entries (insertion
  /// order), drop the oldest beyond it.
  static Map<String, dynamic> pruneMap(
    Map<String, dynamic> map, {
    int cap = 300,
  }) {
    if (map.length <= cap) return map;
    final keys = map.keys.toList();
    return {for (final k in keys.sublist(keys.length - cap)) k: map[k]};
  }

  static Future<void> setModeForWork(String workKey, String? mode) async {
    final map = Map<String, dynamic>.from(
      decodeMap(GStorage.getSetting(SettingsKeys.mangaReaderModeByWorkJson)),
    );
    if (mode == null) {
      map.remove(workKey);
    } else {
      map[workKey] = normalizeMangaReaderMode(mode);
    }
    await GStorage.putSetting(
      SettingsKeys.mangaReaderModeByWorkJson,
      jsonEncode(pruneMap(map)),
    );
  }
}

/// Content ratings requested from MangaDex for listings.
List<String> mangaContentRatings(bool allowSuggestive) {
  return allowSuggestive ? const ['safe', 'suggestive'] : const ['safe'];
}
