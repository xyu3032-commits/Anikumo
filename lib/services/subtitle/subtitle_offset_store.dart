import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 329 (#22): per-work subtitle time offset.
///
/// The offset (seconds, mpv `sub-delay` semantics: positive
/// delays subtitles) is remembered per work key
/// (e.g. `bangumi:<id>`) and re-applied when the same work
/// plays again. Pure codec/map logic for tests, thin
/// storage wrappers for the app.
abstract final class SubtitleOffsetStore {
  /// Sanity clamp so a typo can't push subtitles minutes out.
  static const double maxOffsetSeconds = 30;

  static double clampOffset(double seconds) {
    if (seconds.isNaN || seconds.isInfinite) return 0;
    return seconds.clamp(-maxOffsetSeconds, maxOffsetSeconds).toDouble();
  }

  /// Round to centiseconds to keep stored values tidy.
  static double normalize(double seconds) =>
      (clampOffset(seconds) * 100).round() / 100;

  static Map<String, double> decodeAll(String raw) {
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return {
          for (final entry in decoded.entries)
            if (entry.value is num)
              entry.key.toString(): normalize((entry.value as num).toDouble()),
        }..removeWhere((_, value) => value == 0);
      }
    } catch (_) {}
    return {};
  }

  static String encodeAll(Map<String, double> offsets) => jsonEncode({
    for (final entry in offsets.entries)
      if (normalize(entry.value) != 0) entry.key: normalize(entry.value),
  });

  static double offsetFor(Map<String, double> offsets, String workKey) =>
      offsets[workKey] ?? 0;

  /// Returns a new map with [workKey] set (0 removes it).
  static Map<String, double> withOffset(
    Map<String, double> offsets,
    String workKey,
    double seconds,
  ) {
    final next = {...offsets};
    final value = normalize(seconds);
    if (value == 0 || workKey.isEmpty) {
      next.remove(workKey);
    } else {
      next[workKey] = value;
    }
    return next;
  }

  /// B349 (#2): the storage key for a Bangumi work, shared by
  /// the subtitle sheet and playback init so both agree.
  static String workKeyForBangumi(int bangumiId) => 'bangumi:$bangumiId';

  /// B349 (#2): value to push to mpv `sub-delay` the moment
  /// playback (re)initializes — episode/road switches build a
  /// fresh player, so the remembered offset must be re-applied
  /// then, not only when the subtitle sheet opens. Always a
  /// concrete value (0 included) so a previous work's offset
  /// never leaks into this one. A manual adjustment made in
  /// the sheet is already persisted, so re-applying the stored
  /// value preserves it rather than overriding the user.
  static double initApplyValue(Map<String, double> offsets, String workKey) =>
      workKey.isEmpty ? 0 : normalize(offsetFor(offsets, workKey));

  // ---- storage wrappers ----

  static Map<String, double> all() {
    try {
      return decodeAll(GStorage.getSetting(SettingsKeys.subtitleOffsetsJson));
    } catch (_) {
      return {};
    }
  }

  static double load(String workKey) => offsetFor(all(), workKey);

  static Future<void> save(String workKey, double seconds) =>
      GStorage.putSetting(
        SettingsKeys.subtitleOffsetsJson,
        encodeAll(withOffset(all(), workKey, seconds)),
      );

  static Future<void> clear(String workKey) => save(workKey, 0);
}
