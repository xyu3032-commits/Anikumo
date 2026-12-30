import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/backup/backup_crypto.dart';
import 'package:anikumo/services/backup/local_backup.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/notifications/notification_inbox.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/sync/webdav.dart';
import 'package:anikumo/utils/date_time.dart';

/// Batch 287 (#3): scheduled encrypted cloud backups.
///
/// The local auto backup (#41) keeps PLAIN JSON in the
/// app-private folder on purpose: its password is the
/// user's, asked per export and never stored. A
/// scheduled upload cannot work that way, so this lane
/// has its own, separate bargain, stated in the settings
/// copy: the user sets a dedicated cloud-backup password
/// that IS stored on this device, and on the auto
/// backup's rhythm the full bundle (backup JSON + the
/// downloaded manga chapters) is encrypted with it
/// ([BackupCrypto.encryptBytes]) and uploaded to the
/// WebDAV the user already configured, under
/// `anikumoSync/backups/`, keeping only the newest
/// [keepCount] files there. Restoring is the ordinary
/// 「从文件恢复」: download the `.enc` file and import it —
/// the import path decrypts byte-wise, so a bundle comes
/// back whole.
///
/// GitHub is deliberately not a target: the GitHub lane
/// is a data sync (and already covers the same records);
/// multi-megabyte backup bundles do not belong in it.
///
/// Everything degrades silently: no WebDAV or no
/// password means no upload, and the verdict of every
/// attempted upload (success or failure) is recorded in
/// the notification inbox under the 'backup' category.
abstract final class CloudBackupService {
  static const int keepCount = 3;
  static const String filePrefix = 'anikumo-backup-';
  static const String fileSuffix = '.enc';

  static bool _running = false;

  /// Why a scheduled check would or would not upload.
  static CloudBackupDecision decide({
    required bool enabled,
    required bool webDavConfigured,
    required bool hasPassword,
    required int nowMs,
    required int lastMs,
    required int intervalDays,
  }) {
    if (!enabled) return CloudBackupDecision.disabled;
    if (!webDavConfigured) return CloudBackupDecision.webDavMissing;
    if (!hasPassword) return CloudBackupDecision.passwordMissing;
    // B348: zero/corrupt interval = upload on every launch.
    final days = intervalDays < 1 ? 1 : intervalDays;
    // B387 (low): dirty/future stamp = never uploaded.
    final saneLastMs = saneLastSyncMs(lastMs, nowMs: nowMs);
    if (saneLastMs != null &&
        nowMs - saneLastMs < days * Duration.millisecondsPerDay) {
      return CloudBackupDecision.notDue;
    }
    return CloudBackupDecision.run;
  }

  static CloudBackupDecision decideFromSettings({required int nowMs}) {
    return decide(
      enabled: GStorage.getSetting(SettingsKeys.cloudBackupEnabled),
      webDavConfigured:
          GStorage.getSetting(SettingsKeys.webDavEnable) &&
          GStorage.getSetting(SettingsKeys.webDavURL).trim().isNotEmpty,
      hasPassword: GStorage.getSetting(
        SettingsKeys.cloudBackupPassword,
      ).isNotEmpty,
      nowMs: nowMs,
      lastMs: GStorage.getSetting(SettingsKeys.lastCloudBackupMs),
      intervalDays: GStorage.getSetting(SettingsKeys.autoBackupIntervalDays),
    );
  }

  /// The remote file name for a backup taken at [now]:
  /// zero-padded throughout, so lexicographic order is
  /// chronological order (the pruning relies on it).
  static String fileNameFor(DateTime now) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '$filePrefix'
        '${now.year}${two(now.month)}${two(now.day)}'
        '-${two(now.hour)}${two(now.minute)}${two(now.second)}'
        '$fileSuffix';
  }

  /// Which of [remoteNames] the keep-newest-[keepCount]
  /// pruning should delete. Names that are not cloud
  /// backups are never touched.
  static List<String> pruneDeletions(
    List<String> remoteNames, {
    int keep = keepCount,
  }) {
    final backups = [
      for (final name in remoteNames)
        if (name.startsWith(filePrefix) && name.endsWith(fileSuffix)) name,
    ]..sort();
    if (backups.length <= keep) return const [];
    return backups.sublist(0, backups.length - keep);
  }

  /// The launch-scheduled entry: uploads when
  /// [decideFromSettings] says so; returns true when a
  /// backup actually landed.
  static Future<bool> runIfDue() async {
    if (decideFromSettings(nowMs: DateTime.now().millisecondsSinceEpoch) !=
        CloudBackupDecision.run) {
      return false;
    }
    return await _upload() == CloudBackupOutcome.uploaded;
  }

  /// The settings page's manual button: ignores the
  /// toggle and the interval, but still requires a
  /// configured WebDAV and a password — the outcome says
  /// which precondition failed when it does.
  static Future<CloudBackupOutcome> runNow() async {
    final decision = decide(
      enabled: true,
      webDavConfigured:
          GStorage.getSetting(SettingsKeys.webDavEnable) &&
          GStorage.getSetting(SettingsKeys.webDavURL).trim().isNotEmpty,
      hasPassword: GStorage.getSetting(
        SettingsKeys.cloudBackupPassword,
      ).isNotEmpty,
      nowMs: 0,
      lastMs: 0,
      intervalDays: 1,
    );
    switch (decision) {
      case CloudBackupDecision.webDavMissing:
        return CloudBackupOutcome.webDavMissing;
      case CloudBackupDecision.passwordMissing:
        return CloudBackupOutcome.passwordMissing;
      default:
        return _upload();
    }
  }

  static Future<CloudBackupOutcome> _upload() async {
    if (_running) return CloudBackupOutcome.failed;
    _running = true;
    File? tempFile;
    try {
      final bytes = await LocalBackup.exportBundleBytes();
      final encrypted = BackupCrypto.encryptBytes(
        bytes,
        GStorage.getSetting(SettingsKeys.cloudBackupPassword),
      );
      final cacheDir = await getApplicationCacheDirectory();
      tempFile = File('${cacheDir.path}/anikumo-cloud-backup.enc');
      await tempFile.writeAsString(encrypted, flush: true);
      final now = DateTime.now();
      final fileName = fileNameFor(now);
      final webDav = WebDav();
      await webDav.uploadCloudBackup(
        localPath: tempFile.path,
        fileName: fileName,
      );
      await GStorage.putSetting(
        SettingsKeys.lastCloudBackupMs,
        now.millisecondsSinceEpoch,
      );
      // Prune best-effort: a failed listing or delete
      // never turns a landed backup into a failure.
      try {
        final names = await webDav.listCloudBackups();
        for (final old in pruneDeletions(names)) {
          try {
            await webDav.deleteCloudBackup(old);
          } catch (_) {}
        }
      } catch (_) {}
      await NotificationInbox.record(
        title: S.t('云备份'),
        body: S.t('备份已加密并上传到 WebDAV'),
        category: 'backup',
      );
      return CloudBackupOutcome.uploaded;
    } catch (e) {
      AnikumoLogger().w('CloudBackup: upload failed', error: e);
      await NotificationInbox.record(
        title: S.t('云备份'),
        body: S.t('备份上传失败，请检查网络与 WebDAV 设置'),
        category: 'backup',
      );
      return CloudBackupOutcome.failed;
    } finally {
      _running = false;
      try {
        await tempFile?.delete();
      } catch (_) {}
    }
  }
}

enum CloudBackupDecision {
  run,
  disabled,
  webDavMissing,
  passwordMissing,
  notDue,
}

enum CloudBackupOutcome { uploaded, webDavMissing, passwordMissing, failed }
