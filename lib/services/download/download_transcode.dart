import 'dart:convert';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B391 (#12): post-download transcode plan. The app
/// bundles no transcoder, so this never pretends to
/// compress: when enabled, each finished download is
/// queued with the user's target height / bitrate /
/// codec and an explicit `noTranscoder` status, ready
/// for a future encoder or an external tool. The queue
/// is visible and clearable in download settings; the
/// original file is never touched.
class TranscodeJob {
  const TranscodeJob({
    required this.title,
    required this.path,
    required this.sourceBytes,
    required this.height,
    required this.bitrateKbps,
    required this.codec,
    required this.queuedAtMs,
    this.status = 'noTranscoder',
  });

  final String title;
  final String path;
  final int sourceBytes;
  final int height;
  final int bitrateKbps;
  final String codec;
  final int queuedAtMs;

  /// `noTranscoder` until a real encoder exists.
  final String status;

  /// Rough size estimate per hour of video at the target
  /// bitrate (video+audio), bytes. An estimate, labeled
  /// as such in the UI.
  int get estimatedBytesPerHour => bitrateKbps * 1000 ~/ 8 * 3600;

  Map<String, Object?> toJson() => {
    'title': title,
    'path': path,
    'sourceBytes': sourceBytes,
    'height': height,
    'bitrateKbps': bitrateKbps,
    'codec': codec,
    'queuedAtMs': queuedAtMs,
    'status': status,
  };

  static TranscodeJob? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final path = '${raw['path'] ?? ''}';
    if (path.isEmpty) return null;
    int numOf(String key, int fallback) =>
        raw[key] is num ? (raw[key] as num).toInt() : fallback;
    return TranscodeJob(
      title: '${raw['title'] ?? ''}',
      path: path,
      sourceBytes: numOf('sourceBytes', 0),
      height: numOf('height', 720),
      bitrateKbps: numOf('bitrateKbps', 1500),
      codec: '${raw['codec'] ?? 'h264'}',
      queuedAtMs: numOf('queuedAtMs', 0),
      status: '${raw['status'] ?? 'noTranscoder'}',
    );
  }
}

abstract final class DownloadTranscode {
  static const heights = [360, 480, 720, 1080];
  static const codecs = ['h264', 'h265', 'av1'];
  static const maxQueue = 100;

  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.downloadTranscodeEnabled);
  static int get height =>
      readSettingOrDefault(SettingsKeys.downloadTranscodeHeight);
  static int get bitrateKbps =>
      readSettingOrDefault(SettingsKeys.downloadTranscodeBitrateKbps);
  static String get codec =>
      readSettingOrDefault(SettingsKeys.downloadTranscodeCodec);

  static int clampHeight(int raw) =>
      heights.contains(raw) ? raw : 720;
  static int clampBitrate(int raw) => raw.clamp(300, 20000);
  static String clampCodec(String raw) =>
      codecs.contains(raw) ? raw : 'h264';

  static List<TranscodeJob> decodeQueue(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final e in decoded)
            ?TranscodeJob.fromJson(e),
        ];
      }
    } catch (_) {}
    return const [];
  }

  static String encodeQueue(List<TranscodeJob> jobs) =>
      jsonEncode([for (final j in jobs) j.toJson()]);

  static List<TranscodeJob> loadQueue() =>
      decodeQueue(readSettingOrDefault(SettingsKeys.downloadTranscodeQueueJson));

  /// Queues a finished download when enabled. Same path
  /// re-queued replaces its old entry. Returns true when
  /// a job was recorded. Never modifies the file.
  static Future<bool> onDownloadCompleted({
    required String title,
    required String path,
    required int sourceBytes,
    int? nowMs,
  }) async {
    if (!enabled || path.isEmpty) return false;
    final job = TranscodeJob(
      title: title,
      path: path,
      sourceBytes: sourceBytes,
      height: clampHeight(height),
      bitrateKbps: clampBitrate(bitrateKbps),
      codec: clampCodec(codec),
      queuedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    final queue = [
      job,
      for (final j in loadQueue())
        if (j.path != path) j,
    ].take(maxQueue).toList();
    await GStorage.putSetting(
      SettingsKeys.downloadTranscodeQueueJson,
      encodeQueue(queue),
    );
    return true;
  }

  static Future<void> clearQueue() => GStorage.putSetting(
    SettingsKeys.downloadTranscodeQueueJson,
    '',
  );
}
