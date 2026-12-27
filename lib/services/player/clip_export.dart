import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// B369 (#10): clip export plan + store. There is no
/// bundled transcoder, so a clip is captured with mpv's
/// `stream-record` while the segment plays (direct
/// stream copy, no re-encode): the file keeps the source
/// container essence and is written as `.ts`, the most
/// compatible choice for HLS/MP4 sources. The UI states
/// plainly that recording takes as long as the clip and
/// some sources may refuse.
class ClipPlan {
  const ClipPlan({required this.start, required this.duration});

  final Duration start;
  final Duration duration;

  Duration get end => start + duration;

  static const minSeconds = 3;
  static const maxSeconds = 60;
  static const durationChoices = [5, 10, 15, 30];

  /// Builds a plan ending [backSeconds] before [now] is
  /// not possible (stream-record cannot reach into the
  /// past), so the start is clamped to [now] at the
  /// earliest; callers seek first when the user picked a
  /// back-offset. Duration is clamped to the caps and,
  /// B375 (#6), to the episode end when [totalDuration]
  /// is known — recording past it would run into the
  /// next episode. A plan at/past the end has zero
  /// duration; callers refuse it instead of recording.
  static ClipPlan fromSelection({
    required Duration now,
    required int backSeconds,
    required int durationSeconds,
    Duration? totalDuration,
  }) {
    final back = backSeconds.clamp(0, 30);
    var start = now - Duration(seconds: back);
    if (start < Duration.zero) start = Duration.zero;
    var duration = Duration(
      seconds: durationSeconds.clamp(minSeconds, maxSeconds),
    );
    if (totalDuration != null && totalDuration > Duration.zero) {
      final remaining = totalDuration - start;
      if (remaining <= Duration.zero) {
        duration = Duration.zero;
      } else if (duration > remaining) {
        duration = remaining;
      }
    }
    return ClipPlan(start: start, duration: duration);
  }

  static String sanitizeTitle(String title) {
    // Strip separator runs at the edges too: a title of
    // pure separators ('///') cleans to '_' — not empty,
    // so the fallback below would never fire and the file
    // name would start with a bare underscore.
    final cleaned = title
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '')
        .trim();
    final trimmed = (cleaned.length > 40
            ? cleaned.substring(0, 40)
            : cleaned)
        .replaceAll(RegExp(r'_+$'), '');
    return trimmed.isEmpty ? 'clip' : trimmed;
  }

  String fileName(String title, int timestampMs) =>
      '${sanitizeTitle(title)}_${start.inSeconds}s_${duration.inSeconds}s_$timestampMs.ts';
}

abstract final class ClipStore {
  static Future<Directory> storeDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/clips');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<File> targetFile(ClipPlan plan, String title) async {
    final dir = await storeDir();
    return File(
      '${dir.path}/${plan.fileName(title, DateTime.now().millisecondsSinceEpoch)}',
    );
  }
}
