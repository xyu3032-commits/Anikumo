import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 288 (#19): the user's own ratings, kept on
/// device. BangumiItem.interest — where a submitted
/// review's score lives in memory — is not a Hive field,
/// so a rating made while no Bangumi token is connected
/// would vanish on restart; this store is the durable
/// local copy. The info page re-seeds the review editor
/// from it and the rating flow mirrors every successful
/// submission here (connected or not), so the displayed
/// "my rating" survives either way.
///
/// Stored as a JSON object {bangumiId: rate} under
/// SettingsKeys.userLocalRatingsJson; rates are 1..10,
/// anything outside that range decodes as absent.
abstract final class LocalRatings {
  static Map<int, int> decode(String raw) {
    if (raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return {
          for (final e in decoded.entries)
            if (int.tryParse(e.key.toString()) != null &&
                e.value is num &&
                (e.value as num).toInt() >= 1 &&
                (e.value as num).toInt() <= 10)
              int.parse(e.key.toString()): (e.value as num).toInt(),
        };
      }
    } catch (_) {
      // A corrupt store reads as "no local ratings".
    }
    return {};
  }

  static String encode(Map<int, int> ratings) {
    final keys = ratings.keys.toList()..sort();
    return jsonEncode({for (final k in keys) '$k': ratings[k]});
  }

  static Map<int, int> _all() =>
      decode(GStorage.getSetting(SettingsKeys.userLocalRatingsJson));

  /// The locally stored rating for [bangumiId], or 0
  /// when the user has not rated it on this device.
  static int rateOf(int bangumiId) => _all()[bangumiId] ?? 0;

  /// B365 (#66): every local rating, for the rating
  /// prediction model.
  static Map<int, int> all() => _all();

  /// Records [rate] for [bangumiId]; a rate outside
  /// 1..10 clears the entry instead (the review editor's
  /// "clear rating" submits 0).
  static Future<void> setRate(int bangumiId, int rate) async {
    final all = _all();
    if (rate >= 1 && rate <= 10) {
      if (all[bangumiId] == rate) return;
      all[bangumiId] = rate;
    } else {
      if (!all.containsKey(bangumiId)) return;
      all.remove(bangumiId);
    }
    await GStorage.putSetting(
      SettingsKeys.userLocalRatingsJson,
      encode(all),
    );
  }
}
