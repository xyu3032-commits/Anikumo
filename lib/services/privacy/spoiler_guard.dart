import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 313 (#22): spoiler guard.
///
/// Off by default. When on, episodes beyond what the
/// user has watched get their title/still masked in the
/// episode picker (and any surface that asks
/// [shouldMask]); watching an episode unlocks it
/// automatically because the decision is derived from
/// the watched set, never stored per episode. A
/// per-work exemption list lets the user opt a single
/// work out without turning the guard off globally.
abstract final class SpoilerGuard {
  static bool get enabled {
    try {
      return GStorage.getSetting(SettingsKeys.spoilerGuardEnabled);
    } catch (_) {
      return false;
    }
  }

  static Set<String> decodeExempt(String raw) {
    if (raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return {for (final e in decoded) e.toString()};
      }
    } catch (_) {}
    return const {};
  }

  static String encodeExempt(Set<String> keys) =>
      jsonEncode(keys.toList()..sort());

  static Set<String> exemptKeys() {
    try {
      return decodeExempt(
        GStorage.getSetting(SettingsKeys.spoilerExemptJson),
      );
    } catch (_) {
      return const {};
    }
  }

  static bool isExempt(String workKey) => exemptKeys().contains(workKey);

  static Future<void> setExempt(String workKey, bool exempt) async {
    final keys = {...exemptKeys()};
    if (exempt) {
      keys.add(workKey);
    } else {
      keys.remove(workKey);
    }
    await GStorage.putSetting(
      SettingsKeys.spoilerExemptJson,
      encodeExempt(keys),
    );
  }

  /// The one decision every surface shares.
  ///
  /// [episode] is 1-based; [watchedEpisodes] is the set
  /// of episode numbers with any watch progress. An
  /// episode is masked only when the guard is on, the
  /// work is not exempt, and the episode itself is
  /// unwatched AND beyond the furthest watched episode
  /// (so rewatching an earlier skipped episode is not
  /// masked once the user has passed it).
  static bool shouldMask({
    required bool guardEnabled,
    required bool exempt,
    required int episode,
    required Set<int> watchedEpisodes,
  }) {
    if (!guardEnabled || exempt || episode <= 0) return false;
    if (watchedEpisodes.contains(episode)) return false;
    if (watchedEpisodes.isEmpty) return episode > 1;
    final furthest = watchedEpisodes.reduce((a, b) => a > b ? a : b);
    return episode > furthest;
  }

  /// Live decision for [workKey] using current settings.
  static bool maskEpisode({
    required String workKey,
    required int episode,
    required Set<int> watchedEpisodes,
  }) =>
      shouldMask(
        guardEnabled: enabled,
        exempt: isExempt(workKey),
        episode: episode,
        watchedEpisodes: watchedEpisodes,
      );
}
