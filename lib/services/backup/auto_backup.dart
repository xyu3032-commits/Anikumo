import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:anikumo/services/backup/backup_crypto.dart';
import 'package:anikumo/services/backup/local_backup.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/date_time.dart';
import 'package:anikumo/utils/path_guard.dart';

/// Batch 274 (#41): scheduled local backups. On app
/// start (deferred, like the notification checks), if
/// the schedule is enabled and the interval has
/// elapsed, a backup lands in the app-private
/// `anikumo_backups` folder.
///
/// Batch 354 (#22): the number of versions kept is a
/// setting (was a fixed 3), pruning only ever touches
/// `auto-backup-*` files (manual exports elsewhere
/// are never deleted), and scheduled backups can be
/// encrypted with the same ENC2 format as manual
/// encrypted exports — restoring one goes through
/// the normal import path, which asks for the
/// password. The password is stored on-device (a
/// scheduled run cannot ask); the settings copy says
/// so plainly. Encrypted-on but no password set =
/// the run is skipped, never silently downgraded to
/// a plain backup.
abstract final class AutoBackupService {
  static bool _running = false;

  static bool isDue({
    required int nowMs,
    required int lastMs,
    required int intervalDays,
  }) {
    // B387 (low): dirty/future stamp = never backed up.
    final saneLastMs = saneLastSyncMs(lastMs, nowMs: nowMs);
    if (saneLastMs == null) return true;
    // B348: zero/corrupt interval = backup on every launch.
    final days = intervalDays < 1 ? 1 : intervalDays;
    return nowMs - saneLastMs >= days * Duration.millisecondsPerDay;
  }

  /// Versions to keep, clamped to a sane range.
  static int effectiveKeepCount(int raw) => raw.clamp(1, 30);

  static bool isAutoBackupFileName(String name) =>
      name.startsWith('auto-backup-') &&
      (name.endsWith('.json') || name.endsWith('.json.enc'));

  /// B367: temp name a backup is written under before
  /// the rename to its final name. Deliberately NOT an
  /// auto-backup file name, so listing/pruning never
  /// counts a half-written backup as a version.
  static String tempFileNameFor(String finalName) => '$finalName.tmp';

  static bool isAutoBackupTempName(String name) =>
      name.startsWith('auto-backup-') && name.contains('.tmp');

  /// Names to delete so only the newest [keep]
  /// auto-backup versions remain. Input may be in
  /// any order and may contain foreign files — those
  /// are never returned. The stamp in the name sorts
  /// chronologically.
  static List<String> pruneNames(List<String> names, int keep) {
    final ours = [
      for (final n in names)
        if (isAutoBackupFileName(n)) n,
    ]..sort((a, b) => b.compareTo(a));
    return ours.skip(effectiveKeepCount(keep)).toList();
  }

  static Future<Directory> backupDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/anikumo_backups');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Newest first.
  static Future<List<File>> listBackups() async {
    final dir = await backupDirectory();
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File &&
          isAutoBackupFileName(entity.uri.pathSegments.last)) {
        files.add(entity);
      }
    }
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Runs a backup right now regardless of the
  /// schedule (the settings page's manual button).
  /// Does not flip the schedule on.
  static Future<bool> runNow() => _run(force: true);

  /// Runs one automatic backup when due; returns true
  /// when a file was written.
  static Future<bool> runIfDue() => _run(force: false);

  static Future<bool> _run({required bool force}) async {
    // B348: launch-scheduled + manual runs racing write the
    // same minute-stamped file and prune each other's work.
    if (_running) return false;
    _running = true;
    try {
      return await _runInner(force: force);
    } finally {
      _running = false;
    }
  }

  static Future<void> _sweepStaleTemps(Directory dir) async {
    try {
      await for (final entity in dir.list()) {
        if (entity is File &&
            isAutoBackupTempName(entity.uri.pathSegments.last)) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static Future<bool> _runInner({required bool force}) async {
    try {
      if (!force && !readSettingOrDefault(SettingsKeys.autoBackupEnabled)) {
        return false;
      }
      final now = DateTime.now();
      final due =
          force ||
          isDue(
            nowMs: now.millisecondsSinceEpoch,
            lastMs: readSettingOrDefault(SettingsKeys.lastAutoBackupMs),
            intervalDays: readSettingOrDefault(
              SettingsKeys.autoBackupIntervalDays,
            ),
          );
      if (!due) return false;
      final encrypted = readSettingOrDefault(SettingsKeys.autoBackupEncrypted);
      final password = readSettingOrDefault(SettingsKeys.autoBackupPassword);
      if (encrypted && password.isEmpty) {
        AnikumoLogger().w('AutoBackup: encryption on but no password; skipped');
        return false;
      }
      final json = await LocalBackup.exportJson();
      final dir = await backupDirectory();
      final stamp =
          '${now.year}'
          '${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}'
          '-${now.hour.toString().padLeft(2, '0')}'
          '${now.minute.toString().padLeft(2, '0')}'
          '${now.second.toString().padLeft(2, '0')}';
      final finalName =
          'auto-backup-$stamp.json${encrypted ? '.enc' : ''}';
      final file = File('${dir.path}/$finalName');
      // B367: write under a temp name and rename into
      // place, so being killed mid-write cannot leave a
      // truncated file posing as the newest backup.
      // Pruning below only ever sees complete versions.
      // Stale temps from a killed run are swept first
      // (the _running guard keeps this single-writer).
      await _sweepStaleTemps(dir);
      await atomicWriteString(
        File('${dir.path}/${tempFileNameFor(finalName)}'),
        encrypted ? BackupCrypto.encrypt(json, password) : json,
      );
      await renameFileOver(
        File('${dir.path}/${tempFileNameFor(finalName)}'),
        file,
      );
      await GStorage.putSetting(
        SettingsKeys.lastAutoBackupMs,
        now.millisecondsSinceEpoch,
      );
      final keep = effectiveKeepCount(
        readSettingOrDefault(SettingsKeys.autoBackupKeepCount),
      );
      final all = await listBackups();
      for (final old in all.skip(keep)) {
        try {
          await old.delete();
        } catch (_) {}
      }
      return true;
    } catch (e) {
      AnikumoLogger().w('AutoBackup: failed', error: e);
      return false;
    }
  }

  // B391 (#15): manual folder backups join the same
  // rotation discipline as scheduled ones — keep the
  // newest N `manual-backup-*` files, prune the rest,
  // never touch foreign files or manual exports saved
  // elsewhere by the user.
  static bool isManualBackupFileName(String name) =>
      name.startsWith('manual-backup-') &&
      (name.endsWith('.json') || name.endsWith('.json.enc'));

  static List<String> pruneManualNames(List<String> names, int keep) {
    final ours = [
      for (final n in names)
        if (isManualBackupFileName(n)) n,
    ]..sort((a, b) => b.compareTo(a));
    return ours.skip(effectiveKeepCount(keep)).toList();
  }

  static Future<List<File>> listManualBackups() async {
    final dir = await backupDirectory();
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File &&
          isManualBackupFileName(entity.uri.pathSegments.last)) {
        files.add(entity);
      }
    }
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Saves one manual backup into the rotation folder
  /// and prunes beyond the keep count. Encrypted when
  /// the scheduled-backup encryption is on with a
  /// password; encryption on without a password fails
  /// instead of silently writing plain text.
  static Future<bool> saveManualBackup({DateTime? now}) async {
    if (_running) return false;
    _running = true;
    try {
      final encrypted = readSettingOrDefault(
        SettingsKeys.autoBackupEncrypted,
      );
      final password = readSettingOrDefault(
        SettingsKeys.autoBackupPassword,
      );
      if (encrypted && password.isEmpty) return false;
      final at = now ?? DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final stamp =
          '${at.year}${two(at.month)}${two(at.day)}'
          '-${two(at.hour)}${two(at.minute)}${two(at.second)}';
      final finalName =
          'manual-backup-$stamp.json${encrypted ? '.enc' : ''}';
      final dir = await backupDirectory();
      final json = await LocalBackup.exportJson();
      await atomicWriteString(
        File('${dir.path}/${tempFileNameFor(finalName)}'),
        encrypted ? BackupCrypto.encrypt(json, password) : json,
      );
      await renameFileOver(
        File('${dir.path}/${tempFileNameFor(finalName)}'),
        File('${dir.path}/$finalName'),
      );
      final keep = effectiveKeepCount(
        readSettingOrDefault(SettingsKeys.backupRotationKeepCount),
      );
      final all = await listManualBackups();
      for (final old in all.skip(keep)) {
        try {
          await old.delete();
        } catch (_) {}
      }
      return true;
    } catch (e) {
      AnikumoLogger().w('AutoBackup: manual rotation failed', error: e);
      return false;
    } finally {
      _running = false;
    }
  }
}
