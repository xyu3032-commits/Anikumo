import 'dart:io';

import 'package:anikumo/services/network/metered_network_service.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 313 (#24): next-episode preload policy.
///
/// The resolve-side prefetch already existed (the next
/// episode's stream URL is resolved ahead so switching
/// hits the cache); this batch puts it under user
/// control and adds a head-of-stream warm fetch:
/// after resolving, the first bytes of the stream are
/// range-fetched so the CDN connection and the opening
/// segments are warm. The head fetch is plain HTTP and
/// does NOT pass the Dio traffic interceptor, so — same
///口径 as B304 — it is not counted in 流量用量；the
/// settings copy says so.
abstract final class NextEpisodePreload {
  static bool get enabled {
    try {
      return GStorage.getSetting(SettingsKeys.nextEpisodePreloadEnabled);
    } catch (_) {
      return true;
    }
  }

  static bool get wifiOnly {
    try {
      return GStorage.getSetting(SettingsKeys.nextEpisodePreloadWifiOnly);
    } catch (_) {
      return false;
    }
  }

  /// Seconds of opening to warm (0 = resolve only).
  static int get headSeconds {
    try {
      return GStorage.getSetting(SettingsKeys.nextEpisodePreloadHeadSeconds)
          .clamp(0, 120);
    } catch (_) {
      return 30;
    }
  }

  /// Pure decision shared by the player hooks.
  static bool shouldPreload({
    required bool enabled,
    required bool wifiOnly,
    required bool metered,
    required bool offlineMode,
    required bool hasNext,
  }) =>
      enabled && hasNext && !offlineMode && (!wifiOnly || !metered);

  static bool shouldPreloadNow({
    required bool offlineMode,
    required bool hasNext,
  }) =>
      shouldPreload(
        enabled: enabled,
        wifiOnly: wifiOnly,
        metered: MeteredNetworkService.isMetered,
        offlineMode: offlineMode,
        hasNext: hasNext,
      );

  /// Rough byte budget for [seconds] of opening at a
  /// typical 2.5 Mbps stream, capped so a mis-set value
  /// cannot pull a whole episode.
  static int headBytesFor(int seconds) {
    if (seconds <= 0) return 0;
    final bytes = seconds * 320 * 1024;
    const cap = 16 * 1024 * 1024;
    return bytes > cap ? cap : bytes;
  }

  static final Set<String> _warmed = {};

  /// Range-fetch the head of [url] once per URL per
  /// session. Best-effort: any failure is silent, the
  /// real playback path is unaffected.
  static Future<void> warmHead(String url, {Map<String, String>? headers}) async {
    final seconds = headSeconds;
    if (seconds <= 0 || url.isEmpty || _warmed.contains(url)) return;
    if (!url.startsWith('http')) return;
    // B376: cap the warmed-URL set; evicting the oldest
    // only means that URL may be re-warmed once more.
    while (_warmed.length >= 128) {
      _warmed.remove(_warmed.first);
    }
    _warmed.add(url);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse(url));
      headers?.forEach(request.headers.set);
      request.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=0-${headBytesFor(seconds) - 1}',
      );
      final response = await request.close();
      var read = 0;
      await for (final chunk in response) {
        read += chunk.length;
        if (read >= headBytesFor(seconds)) break;
      }
    } catch (_) {
      _warmed.remove(url);
    } finally {
      client.close(force: true);
    }
  }
}
