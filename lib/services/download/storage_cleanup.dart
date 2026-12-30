import 'dart:io';

import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/services/download/download_directory_service.dart';
import 'package:anikumo/services/download/download_manager.dart';
import 'package:anikumo/services/download/download_organizer.dart';
import 'package:anikumo/services/download/download_scheduler.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/notifications/notification_inbox.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/file_system.dart';
import 'package:anikumo/utils/path_guard.dart';

/// B387 (#4/#11): the one storage-cleanup lane, shared
/// by the manual preview (settings), the automatic
/// policy (startup / download-complete / toggle-on)
/// and its deletion guard.
///
/// Before this, `storageCleanupEnabled` was read by
/// nobody — the switch changed nothing — and the
/// manual preview deleted `episode.downloadDirectory`
/// recursively with no root check, so a forged record
/// (restored backup) could point the cleanup at any
/// directory. Now every deletion, automatic or manual,
/// must pass [isDeletableDownloadDir] (plus symlink
/// resolution) against the current + recorded download
/// roots, and the confirmation dialog lists the full
/// paths from [StorageCleanupItem.dir].

class StorageCleanupItem {
  const StorageCleanupItem({
    required this.record,
    required this.episode,
    required this.deletable,
  });

  final DownloadRecord record;
  final DownloadEpisode episode;

  /// Whether [dir] passed the download-root guard.
  /// Non-deletable items are shown but never deleted.
  final bool deletable;

  String get dir => episode.downloadDirectory;
  int get sizeBytes => episode.totalBytes < 0 ? 0 : episode.totalBytes;
}

class StorageCleanupResult {
  const StorageCleanupResult({
    required this.deleted,
    required this.skippedUnsafe,
    required this.freedBytes,
  });

  final int deleted;
  final int skippedUnsafe;
  final int freedBytes;
}

abstract final class StorageCleanup {
  static bool _running = false;
  static DateTime? _lastAutoRun;

  /// Roots a stored episode directory may live under
  /// (same set the download manager deletes against).
  static Future<List<String>> downloadRoots() async => <String>{
    await getDefaultDownloadDirectory(),
    ...DownloadDirectoryService().recordedRoots,
  }.toList();

  static bool _watched(DownloadRecord record, int episodeNumber) {
    for (final history in GStorage.histories.values) {
      if (history.bangumiItem.id != record.bangumiId) continue;
      if (DownloadScheduler.isWatched(
        episodeNumber: episodeNumber,
        lastWatchEpisode: history.lastWatchEpisode,
        progressSeconds:
            history.progresses[episodeNumber]?.progress.inSeconds ?? 0,
      )) {
        return true;
      }
    }
    return false;
  }

  /// The current cleanup plan under the configured
  /// threshold/retention, oldest first, each item
  /// already judged against the deletion guard.
  static Future<List<StorageCleanupItem>> plan() async {
    final entries = <CleanupEntry>[];
    final byKey = <String, (DownloadRecord, DownloadEpisode)>{};
    for (final record in GStorage.downloads.values) {
      for (final episode in record.episodes.values) {
        final key = '${record.key}#${episode.episodeNumber}';
        byKey[key] = (record, episode);
        entries.add((
          key: key,
          sizeBytes: episode.totalBytes,
          completedAt: episode.completedAt,
          watched: _watched(record, episode.episodeNumber),
          completed: episode.status == DownloadStatus.completed,
        ));
      }
    }
    final keys = planStorageCleanup(
      entries,
      thresholdBytes:
          GStorage.getSetting(SettingsKeys.storageCleanupThresholdGb) *
          1024 *
          1024 *
          1024,
      retentionDays: GStorage.getSetting(
        SettingsKeys.storageCleanupRetentionDays,
      ),
      now: DateTime.now(),
    );
    final roots = await downloadRoots();
    return [
      for (final key in keys)
        StorageCleanupItem(
          record: byKey[key]!.$1,
          episode: byKey[key]!.$2,
          deletable:
              byKey[key]!.$2.downloadDirectory.isNotEmpty &&
              isDeletableDownloadDir(byKey[key]!.$2.downloadDirectory, roots),
        ),
    ];
  }

  /// Deletes [items] that pass the guard (re-checked
  /// here, with symlink resolution, so a stale plan
  /// cannot delete outside the roots) and resets their
  /// episode state. Unsafe items are skipped and
  /// counted, never deleted and never marked cleaned.
  static Future<StorageCleanupResult> execute(
    List<StorageCleanupItem> items,
  ) async {
    final roots = await downloadRoots();
    var deleted = 0;
    var skippedUnsafe = 0;
    var freedBytes = 0;
    for (final item in items) {
      final dirPath = item.dir;
      var allowed =
          dirPath.isNotEmpty && isDeletableDownloadDir(dirPath, roots);
      if (allowed) {
        allowed = false;
        for (final root in roots) {
          if (await isPathWithinRootResolved(root, dirPath)) {
            allowed = true;
            break;
          }
        }
      }
      if (!allowed) {
        skippedUnsafe++;
        AnikumoLogger().w(
          'StorageCleanup: refusing to delete directory outside '
          'the download roots: $dirPath',
        );
        continue;
      }
      try {
        // A symlink is unlinked itself, never followed
        // into a recursive delete of its target.
        if (await FileSystemEntity.type(dirPath, followLinks: false) ==
            FileSystemEntityType.link) {
          await Link(dirPath).delete();
        } else {
          final dir = Directory(dirPath);
          if (await dir.exists()) await dir.delete(recursive: true);
        }
        final episode = item.episode;
        episode.status = DownloadStatus.paused;
        episode.localM3u8Path = '';
        episode.progressPercent = 0;
        episode.downloadedSegments = 0;
        await GStorage.downloads.put(item.record.key, item.record);
        deleted++;
        freedBytes += item.sizeBytes;
      } catch (_) {
        // Keep going; the result reports the real count.
      }
    }
    return StorageCleanupResult(
      deleted: deleted,
      skippedUnsafe: skippedUnsafe,
      freedBytes: freedBytes,
    );
  }

  /// B387 (#11): the automatic policy actually runs —
  /// at startup (housekeeping), when a download
  /// completes, and when the switch is turned on.
  /// [force] bypasses the throttle (startup/toggle);
  /// download-complete calls are throttled so a burst
  /// of completions plans once. Deletions are the
  /// watched-only plan the settings copy describes,
  /// through the same guard as the manual lane, and a
  /// run that deleted something leaves an inbox record
  /// instead of happening silently.
  static Future<StorageCleanupResult?> runAutoIfEnabled({
    bool force = false,
  }) async {
    if (_running) return null;
    try {
      if (!GStorage.getSetting(SettingsKeys.storageCleanupEnabled)) {
        return null;
      }
      final now = DateTime.now();
      if (!force &&
          _lastAutoRun != null &&
          now.difference(_lastAutoRun!) < const Duration(minutes: 5)) {
        return null;
      }
      _running = true;
      _lastAutoRun = now;
      final items = await plan();
      if (items.isEmpty) return null;
      final result = await execute(items);
      if (result.deleted > 0) {
        AnikumoLogger().i(
          'StorageCleanup: auto-cleaned ${result.deleted} episodes, '
          'skipped ${result.skippedUnsafe} unsafe',
        );
        await NotificationInbox.record(
          title: S.t('清理已看下载'),
          body: S.f('已清理 {} 集已看下载', [result.deleted]),
          category: 'cache',
        );
      }
      return result;
    } catch (e) {
      AnikumoLogger().w('StorageCleanup: auto run failed', error: e);
      return null;
    } finally {
      _running = false;
    }
  }
}
