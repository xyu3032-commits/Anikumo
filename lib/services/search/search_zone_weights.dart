import 'dart:convert';

import '../manga/cross_media.dart';
import '../storage/safe_settings.dart';
import '../storage/storage.dart';
import 'unified_search.dart';

/// B357 (#36): user weights for the four zones in the
/// aggregated （全部） search. Higher weight floats the
/// zone's group up; equal weights keep the historical
/// anime → manga → novel → film order. Weight 0 keeps
/// the zone visible but last — hiding a zone stays the
/// mode switch's job, not the sort's.
abstract final class SearchZoneWeights {
  static const int minWeight = 0;
  static const int maxWeight = 3;
  static const int defaultWeight = 1;

  static Map<CrossSearchMode, int> decode(String raw) {
    final out = <CrossSearchMode, int>{
      for (final m in kUnifiedSearchSections) m: defaultWeight,
    };
    if (raw.trim().isEmpty) return out;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return out;
      for (final mode in kUnifiedSearchSections) {
        final v = decoded[mode.name];
        if (v is num) {
          out[mode] = v.toInt().clamp(minWeight, maxWeight);
        }
      }
    } catch (_) {
      // Corrupt storage falls back to defaults.
    }
    return out;
  }

  static String encode(Map<CrossSearchMode, int> weights) => jsonEncode({
    for (final m in kUnifiedSearchSections)
      m.name: (weights[m] ?? defaultWeight).clamp(minWeight, maxWeight),
  });

  static Map<CrossSearchMode, int> load() =>
      decode(readSettingOrDefault(SettingsKeys.searchZoneWeightsJson));

  static Future<void> save(Map<CrossSearchMode, int> weights) =>
      GStorage.putSetting(SettingsKeys.searchZoneWeightsJson, encode(weights));

  /// Sections in display order for [weights].
  static List<CrossSearchMode> orderedSections(
    Map<CrossSearchMode, int> weights,
  ) {
    final indexed = [
      for (var i = 0; i < kUnifiedSearchSections.length; i++)
        (mode: kUnifiedSearchSections[i], index: i),
    ];
    indexed.sort((a, b) {
      final wa = weights[a.mode] ?? defaultWeight;
      final wb = weights[b.mode] ?? defaultWeight;
      if (wa != wb) return wb.compareTo(wa);
      return a.index.compareTo(b.index);
    });
    return [for (final e in indexed) e.mode];
  }
}
