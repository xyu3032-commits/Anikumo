import 'dart:io';

import 'package:path/path.dart' as p;

/// B382 (#11/#13/#14): pure planning for download
/// organisation, storage cleanup and the download
/// window. Nothing here deletes or renames by itself
/// except [applyOrganize], which only renames a
/// completed episode directory inside its own parent.

String sanitizeOrganizeSegment(String value) {
  final cleaned = value
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^\.+|\.+$'), '');
  return cleaned.isEmpty ? 'Untitled' : cleaned;
}

/// Renders a naming template. Supported tokens:
/// {title} {ep} {episode} {source}. Unknown tokens are
/// left visible so a typo is obvious in the preview.
String renderOrganizeName(
  String template, {
  required String title,
  required int episode,
  String source = '',
}) {
  final rendered = template
      .replaceAll('{title}', sanitizeOrganizeSegment(title))
      .replaceAll('{ep}', episode.toString().padLeft(2, '0'))
      .replaceAll('{episode}', episode.toString())
      .replaceAll('{source}', sanitizeOrganizeSegment(source));
  return sanitizeOrganizeSegment(rendered);
}

/// Renames [episodeDir] to the rendered name inside the
/// same parent. Returns the new path, or null when the
/// name is unchanged, the target exists, or the rename
/// fails — the caller keeps the original path then, so
/// organisation can never lose a finished download.
Future<String?> applyOrganize({
  required String episodeDir,
  required String template,
  required String title,
  required int episode,
  String source = '',
}) async {
  try {
    final dir = Directory(episodeDir);
    if (!await dir.exists()) return null;
    final name = renderOrganizeName(
      template,
      title: title,
      episode: episode,
      source: source,
    );
    if (p.basename(episodeDir) == name) return null;
    final target = p.join(p.dirname(episodeDir), name);
    if (await Directory(target).exists() || await File(target).exists()) {
      return null;
    }
    await dir.rename(target);
    return target;
  } catch (_) {
    return null;
  }
}

typedef CleanupEntry = ({
  String key,
  int sizeBytes,
  DateTime? completedAt,
  bool watched,
  bool completed,
});

/// #13: which completed, watched downloads to remove.
/// Two independent triggers: retention (watched and
/// older than [retentionDays]) and threshold (total
/// download size over [thresholdBytes] — oldest watched
/// first until back under). Unwatched or incomplete
/// entries are never planned. Pure; the UI shows this
/// plan and asks before anything is deleted.
List<String> planStorageCleanup(
  List<CleanupEntry> entries, {
  required int thresholdBytes,
  required int retentionDays,
  required DateTime now,
}) {
  final eligible = [
    for (final e in entries)
      if (e.completed && e.watched) e,
  ]..sort((a, b) => (a.completedAt ?? now).compareTo(b.completedAt ?? now));
  final planned = <String>{};
  if (retentionDays > 0) {
    final cutoff = now.subtract(Duration(days: retentionDays));
    for (final e in eligible) {
      if (e.completedAt != null && e.completedAt!.isBefore(cutoff)) {
        planned.add(e.key);
      }
    }
  }
  if (thresholdBytes > 0) {
    // B387 (#11): dirty sizes (negative, from a forged
    // record) must not shrink the total; retention picks
    // free space too, so subtract them exactly once —
    // the old `if (planned.add(...))` skipped that
    // subtraction and over-deleted past the threshold.
    int sizeOf(CleanupEntry e) => e.sizeBytes < 0 ? 0 : e.sizeBytes;
    var total = entries.fold<int>(0, (sum, e) => sum + sizeOf(e));
    for (final e in eligible) {
      if (planned.contains(e.key)) total -= sizeOf(e);
    }
    for (final e in eligible) {
      if (total <= thresholdBytes) break;
      if (planned.add(e.key)) total -= sizeOf(e);
    }
  }
  return [
    for (final e in eligible)
      if (planned.contains(e.key)) e.key,
  ];
}

/// #14: minute-accurate download window (the older
/// night window was hour-only and start-only). Equal
/// start/end means all day; wraps past midnight.
bool inDownloadWindow(DateTime now, int startMinute, int endMinute) {
  final start = startMinute.clamp(0, 1439);
  final end = endMinute.clamp(0, 1439);
  if (start == end) return true;
  final minute = now.hour * 60 + now.minute;
  if (start < end) return minute >= start && minute < end;
  return minute >= start || minute < end;
}
