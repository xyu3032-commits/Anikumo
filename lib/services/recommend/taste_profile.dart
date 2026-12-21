import 'dart:convert';

import 'package:anikumo/services/storage/settings_keys.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B310 #7 taste profile: local-only weights from ratings,
/// collects and watch time. Manual adjustments persist and
/// multiply the computed weights; reset clears them.
class TasteSignal {
  const TasteSignal(
      {required this.tags,
      this.year,
      this.rating,
      this.collected = false,
      this.watchMinutes = 0});
  final List<String> tags;
  final int? year;
  final double? rating; // user rating 0..10
  final bool collected;
  final int watchMinutes;
}

class TasteProfile {
  TasteProfile(this.tagWeights, this.decadeWeights,
      {this.signalCount = 0});
  final Map<String, double> tagWeights;
  final Map<String, double> decadeWeights;
  final int signalCount;

  bool get isCold => signalCount == 0;

  List<MapEntry<String, double>> get topTags =>
      tagWeights.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

  /// Score a candidate; [reasons] explains the top matches.
  (double, List<String>) score(
      {required List<String> tags, int? year}) {
    var s = 0.0;
    final hits = <(String, double)>[];
    for (final t in tags) {
      final w = tagWeights[t] ?? 0;
      if (w != 0) {
        s += w;
        hits.add((t, w));
      }
    }
    if (year != null) s += decadeWeights['${year ~/ 10 * 10}s'] ?? 0;
    hits.sort((a, b) => b.$2.compareTo(a.$2));
    return (s, [for (final h in hits.take(3)) h.$1]);
  }
}

TasteProfile buildTasteProfile(List<TasteSignal> signals,
    {Map<String, double> adjustments = const {}}) {
  final tags = <String, double>{};
  final decades = <String, double>{};
  for (final s in signals) {
    var w = 0.0;
    if (s.collected) w += 1;
    if (s.rating != null) w += (s.rating! - 5) / 2.5; // -2..+2
    w += (s.watchMinutes / 120).clamp(0, 2);
    if (w == 0) continue;
    for (final t in s.tags) {
      tags[t] = (tags[t] ?? 0) + w;
    }
    if (s.year != null) {
      final d = '${s.year! ~/ 10 * 10}s';
      decades[d] = (decades[d] ?? 0) + w;
    }
  }
  adjustments.forEach((tag, mul) {
    if (tags.containsKey(tag)) tags[tag] = tags[tag]! * mul;
  });
  return TasteProfile(tags, decades, signalCount: signals.length);
}

Map<String, double> loadTasteAdjustments() {
  try {
    final raw = GStorage.getSetting(SettingsKeys.tasteProfileAdjustJson);
    if (raw.isEmpty) return {};
    final j = jsonDecode(raw) as Map;
    return {for (final e in j.entries) '${e.key}': (e.value as num).toDouble()};
  } catch (_) {
    return {};
  }
}

Future<void> saveTasteAdjustments(Map<String, double> adj) async {
  try {
    await GStorage.putSetting(
        SettingsKeys.tasteProfileAdjustJson, jsonEncode(adj));
  } catch (_) {}
}

/// Rank candidates by profile score, stable for ties.
List<T> rankByTaste<T>(List<T> items, TasteProfile profile,
    {required List<String> Function(T) tagsOf,
    int? Function(T)? yearOf}) {
  final scored = [
    for (var i = 0; i < items.length; i++)
      (i, items[i],
          profile.score(tags: tagsOf(items[i]), year: yearOf?.call(items[i])).$1)
  ];
  scored.sort((a, b) {
    final c = b.$3.compareTo(a.$3);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final s in scored) s.$2];
}
