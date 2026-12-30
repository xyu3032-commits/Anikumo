import 'package:anikumo/services/i18n/app_strings.dart';
import 'dart:io';
import 'package:webdav_client/webdav_client.dart' as webdav;
import 'package:path_provider/path_provider.dart';
import 'package:anikumo/modules/history/history_sync.dart';
import 'package:anikumo/modules/danmaku/danmaku_shield_sync.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/profile/app_profiles.dart';
import 'package:anikumo/services/profile/family_sync.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/modules/collect/collect_change_module.dart';
import 'package:anikumo/services/sync/history_sync_service.dart';
import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/sync/handoff_prompt.dart';
import 'package:anikumo/services/sync/sync_rollback.dart';
import 'package:anikumo/services/sync/zone_sync.dart';
import 'package:anikumo/services/sync/webdav_incremental.dart';
import 'package:anikumo/services/sync/webdav_remote_file_commit.dart';
import 'package:anikumo/utils/async_serial_queue.dart';
import 'package:anikumo/utils/async_single_flight.dart';

class WebDav {
  // Batch 312 (#15): per-profile remote root — the
  // default profile keeps the legacy path, other
  // profiles sync under their own root so family
  // members sharing one account never overwrite
  // each other.
  static String get _syncRootPath => ProfileSyncTarget.activeRoot;

  static String get _historyRootPath => '$_syncRootPath/history';
  static String get _historyChangesPath => '$_historyRootPath/changes';
  static String get _historySnapshotPath => '$_historyRootPath/snapshot.json';
  static String get _danmakuShieldPath => '$_syncRootPath/danmakuShield';

  late String webDavURL;
  late String webDavUsername;
  late String webDavPassword;
  late Directory webDavLocalTempDirectory;
  late webdav.Client client;

  bool initialized = false;
  static const Duration _staleRunDirectoryAge = Duration(hours: 24);

  final AsyncSingleFlight<void> _historySyncSingleFlight =
      AsyncSingleFlight<void>();
  final AsyncSerialQueue _webDavOperationQueue = AsyncSerialQueue();
  final WebDavRemoteFileCommitter _remoteFileCommitter =
      const WebDavRemoteFileCommitter();

  bool get isHistorySyncing => _historySyncSingleFlight.isRunning;

  /// B382 (#15): true when the last zone sync had to
  /// fall back to the full flow because the remote
  /// manifest was missing/corrupt. UI discloses this.
  static bool lastSyncUsedFullFallback = false;

  String get _manifestPath => '$_zonesRootPath/manifest.json';

  Future<Map<String, ManifestEntry>?> _readManifest() async {
    try {
      final listing = await client.readDir(_zonesRootPath);
      if (!listing.any((f) => f.name == 'manifest.json')) return null;
      final temp = File('${webDavLocalTempDirectory.path}/zones-manifest.json');
      await client.read2File(_manifestPath, temp.path);
      return decodeManifest(await temp.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeManifestEntry(String zone, String hash, int size) async {
    try {
      final manifest = await _readManifest() ?? {};
      manifest[zone] = (hash: hash, size: size);
      final temp = File(
        '${webDavLocalTempDirectory.path}/zones-manifest-upload.json',
      );
      await temp.writeAsString(encodeManifest(manifest), flush: true);
      await _publishRemoteFile(
        sourceFilePath: temp.path,
        destinationPath: _manifestPath,
        temporaryPath: '$_manifestPath.cache',
      );
    } catch (_) {
      // Manifest is an optimisation; the bundle sync
      // itself already succeeded.
    }
  }

  WebDav._internal();
  static final WebDav _instance = WebDav._internal();
  factory WebDav() => _instance;

  Future<void> init() => _runWebDavExclusive(_init);

  Future<void> _init() async {
    initialized = false;
    var directory = await getApplicationSupportDirectory();
    webDavLocalTempDirectory = Directory('${directory.path}/webdavTemp');
    webDavURL = GStorage.getSetting(SettingsKeys.webDavURL);
    webDavUsername = GStorage.getSetting(SettingsKeys.webDavUsername);
    webDavPassword = GStorage.getSetting(SettingsKeys.webDavPassword);
    if (webDavURL.isEmpty) {
      throw Exception(S.t('请先填写WebDAV URL'));
    }
    client = webdav.newClient(
      webDavURL,
      user: webDavUsername,
      password: webDavPassword,
      debug: false,
    );
    client.setHeaders({'accept-charset': 'utf-8'});
    client.c.options.contentType = 'application/octet-stream';
    try {
      await client.ping();
      await _ensureRemoteDirectory(_syncRootPath);
      await _ensureLocalTempDirectory();
      initialized = true;
      AnikumoLogger().i('WebDav: webDav backup directory ready');
    } catch (e) {
      AnikumoLogger().e('WebDav: WebDAV ping failed', error: e);
      rethrow;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    if (enabled && !initialized) await init();
    if (!enabled) {
      // Collection sync reads its own flag independently of the master switch.
      await GStorage.putSetting(SettingsKeys.webDavEnableHistory, false);
      await GStorage.putSetting(SettingsKeys.webDavEnableCollect, false);
      await GStorage.putSetting(SettingsKeys.webDavEnableDanmakuShield, false);
    }
    await GStorage.putSetting(SettingsKeys.webDavEnable, enabled);
  }

  Future<T> _runWebDavExclusive<T>(Future<T> Function() action) {
    return _webDavOperationQueue.run(action);
  }

  static String get _zonesRootPath => '$_syncRootPath/zones';

  /// Batch 274 (#36–#39): syncs one zone bundle
  /// (manga / novel / film) with the server copy.
  /// Returns a short outcome token: 'uploaded',
  /// 'downloaded', 'conflict', 'uptodate'.
  Future<String> syncZoneData(String zone) {
    return _runWebDavExclusive(() async {
      await _ensureRemoteDirectory(_zonesRootPath);
      final remotePath = '$_zonesRootPath/$zone.json';
      final localPayload = await ZoneSyncService.buildPayload(zone);
      final localBundle = ZoneBundle(
        zone: zone,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        payload: localPayload,
      );
      // B382 (#15): incremental fast path — manifest
      // hash matches local and the ledger agrees, so
      // the bundle transfer is skipped entirely.
      lastSyncUsedFullFallback = false;
      // B396 (#3): with the manga cloud bookmark off,
      // progress is stripped from the decision and
      // the manifest (full-bundle) fast path cannot
      // prove the participating part unchanged, so
      // manga takes the full flow while off.
      final progressParticipates =
          zone != 'manga' || ZoneSyncService.mangaCloudBookmarkEnabled;
      final incremental =
          progressParticipates &&
          GStorage.getSetting(SettingsKeys.webDavIncrementalSync);
      if (incremental) {
        final manifest = await _readManifest();
        final diff = diffManifest({
          zone: (hash: localBundle.hash, size: localBundle.encode().length),
        }, manifest);
        if (diff.fallbackFull) {
          lastSyncUsedFullFallback = true;
          AnikumoLogger().w(
            'WebDav: manifest missing/corrupt, full sync fallback',
          );
        } else if (diff.unchanged.contains(zone) &&
            ZoneSyncService.lastSyncedHash(zone) == localBundle.hash) {
          // B387 (#10): the manifest saying "uploaded"
          // is not proof the bundle is still there — if
          // it was deleted/truncated on the server, fall
          // through to the full flow, which sees no
          // remote bundle and re-uploads it (and rewrites
          // the manifest entry).
          final listing = await client.readDir(_zonesRootPath);
          final remoteFile = listing
              .where((f) => f.name == '$zone.json')
              .firstOrNull;
          if (remoteFile != null && (remoteFile.size ?? 0) > 0) {
            return 'uptodate';
          }
          AnikumoLogger().w(
            'WebDav: manifest lists $zone but the remote bundle '
            'is missing/empty, re-uploading',
          );
        }
      }
      // Read the remote bundle, if any.
      ZoneBundle? remote;
      final listing = await client.readDir(_zonesRootPath);
      if (listing.any((f) => f.name == '$zone.json')) {
        final temp = File('${webDavLocalTempDirectory.path}/zone-$zone.json');
        await client.read2File(remotePath, temp.path);
        remote = ZoneBundle.decode(await temp.readAsString());
      }
      // B396 (#3): decide on the participating part
      // only; the ledger keeps both the full bundle
      // hash and this decision hash.
      final localDecision = ZoneSyncService.decisionPayload(zone, localPayload);
      final localDecisionHash = ZoneSyncService.hashOfPayload(localDecision);
      final remoteDecision = remote == null
          ? null
          : ZoneSyncService.decisionPayload(zone, remote.payload);
      final remoteDecisionHash = remoteDecision == null
          ? null
          : ZoneSyncService.hashOfPayload(remoteDecision);
      // B396 (#3): identical participating payloads
      // are in sync whatever the ledger says (e.g.
      // right after toggling the cloud bookmark).
      final decision = remote != null && localDecisionHash == remoteDecisionHash
          ? ZoneSyncDecision.none
          : decideZoneSyncWithRollback(
              localHash: localDecisionHash,
              remoteHash: remoteDecisionHash,
              lastSyncedHash: ZoneSyncService.lastSyncedDecisionHash(zone),
              localIsEmpty: ZoneSyncService.payloadIsEmpty(zone, localDecision),
              pendingUploadHash: ZoneSyncService.pendingUploadHash(zone),
            );
      // Batch 297 (#25): keep the pre-sync local
      // version whenever this sync is about to change
      // either side, so it can be rolled back to.
      if (decision == ZoneSyncDecision.upload ||
          decision == ZoneSyncDecision.download) {
        await SyncRollbackStore.snapshotCurrent(
          zone,
          reason: SyncSnapshotReason.beforeSync,
          payload: localPayload,
        );
      }
      switch (decision) {
        case ZoneSyncDecision.none:
          // B396 (#3): the participating part agrees;
          // re-base the ledger on the current server
          // bundle (its progress may have moved while
          // the cloud bookmark was off here).
          if (remote != null &&
              ZoneSyncService.lastSyncedHash(zone) != remote.hash) {
            await ZoneSyncService.markSynced(
              zone,
              remote.hash,
              decisionHash: localDecisionHash,
              strippedHash: ZoneSyncService.strippedHashOfPayload(
                zone,
                remote.payload,
              ),
            );
          }
          return 'uptodate';
        case ZoneSyncDecision.upload:
          // B396 (#3): never write empty/absent manga
          // progress over the server copy — splice the
          // server's progress back in when local does
          // not participate.
          final uploadBundle = ZoneBundle(
            zone: zone,
            updatedAtMs: localBundle.updatedAtMs,
            payload: withPreservedRemoteMangaProgress(
              localPayload,
              remote?.payload,
            ),
          );
          final temp = File(
            '${webDavLocalTempDirectory.path}/zone-$zone-upload.json',
          );
          await temp.writeAsString(uploadBundle.encode(), flush: true);
          await _publishRemoteFile(
            sourceFilePath: temp.path,
            destinationPath: remotePath,
            temporaryPath: '$remotePath.cache',
          );
          await ZoneSyncService.markSynced(
            zone,
            uploadBundle.hash,
            decisionHash: localDecisionHash,
            strippedHash: ZoneSyncService.strippedHashOfPayload(
              zone,
              uploadBundle.payload,
            ),
          );
          if (incremental) {
            await _writeManifestEntry(
              zone,
              uploadBundle.hash,
              uploadBundle.encode().length,
            );
          }
          return 'uploaded';
        case ZoneSyncDecision.download:
          await ZoneSyncService.applyPayload(zone, remote!.payload);
          await ZoneSyncService.markSynced(
            zone,
            remote.hash,
            decisionHash: remoteDecisionHash,
            strippedHash: ZoneSyncService.strippedHashOfPayload(
              zone,
              remote.payload,
            ),
          );
          if (incremental) {
            await _writeManifestEntry(
              zone,
              remote.hash,
              remote.encode().length,
            );
          }
          return 'downloaded';
        case ZoneSyncDecision.conflict:
          await SyncConflicts.park(
            SyncConflict(
              zone: zone,
              detectedAtMs: DateTime.now().millisecondsSinceEpoch,
              remoteUpdatedAtMs: remote!.updatedAtMs,
              remotePayload: remote.payload,
            ),
          );
          return 'conflict';
      }
    });
  }

  /// Batch 274 (#39): resolves a parked conflict by
  /// applying the remote bundle and re-basing the
  /// sync ledger on it.
  Future<void> resolveZoneConflictWithRemote(String zone) async {
    final conflict = SyncConflicts.load()
        .where((c) => c.zone == zone)
        .firstOrNull;
    if (conflict == null) return;
    // Batch 297 (#25): snapshot before the server
    // copy overwrites local data.
    await SyncRollbackStore.snapshotCurrent(
      zone,
      reason: SyncSnapshotReason.beforeConflictApply,
    );
    await ZoneSyncService.applyPayload(zone, conflict.remotePayload);
    await ZoneSyncService.markSynced(
      zone,
      ZoneSyncService.hashOfPayload(conflict.remotePayload),
      decisionHash: ZoneSyncService.hashOfPayload(
        ZoneSyncService.decisionPayload(zone, conflict.remotePayload),
      ),
      strippedHash: ZoneSyncService.strippedHashOfPayload(
        zone,
        conflict.remotePayload,
      ),
    );
    await SyncConflicts.drop(zone);
  }

  bool get isDanmakuShieldSyncEnabled =>
      GStorage.getSetting(SettingsKeys.webDavEnable) &&
      GStorage.getSetting(SettingsKeys.webDavEnableDanmakuShield);

  Future<void> syncDanmakuShield({
    required String deviceId,
    required Future<DanmakuShieldSyncState> Function(DanmakuShieldSyncState)
    merge,
  }) {
    // Queue every request: an edit during an upload needs another pass.
    return _runWebDavExclusive(() async {
      if (!isDanmakuShieldSyncEnabled) return;
      if (!initialized) await _init();
      await _ensureLocalTempDirectory();
      await _ensureRemoteDirectory(_danmakuShieldPath);
      final runDirectory = await webDavLocalTempDirectory.createTemp(
        'danmaku-shield-sync-',
      );
      try {
        var remote = DanmakuShieldSyncState();
        final entries = await client.readDir(_danmakuShieldPath);
        var index = 0;
        for (final entry in entries) {
          final name = entry.name ?? '';
          if (entry.isDir == true ||
              !RegExp(r'^[0-9a-f]{32}\.json$').hasMatch(name)) {
            continue;
          }
          final file = File('${runDirectory.path}/remote-${index++}.json');
          await client.read2File('$_danmakuShieldPath/$name', file.path);
          remote = remote.merge(
            DanmakuShieldSyncState.decode(await file.readAsString()),
          );
        }
        if (!isDanmakuShieldSyncEnabled) return;
        final merged = await merge(remote);
        final upload = File('${runDirectory.path}/local.json');
        await upload.writeAsString(merged.encode(), flush: true);
        // Per-device files prevent simultaneous uploads from losing edits.
        final destination = '$_danmakuShieldPath/$deviceId.json';
        await _publishRemoteFile(
          sourceFilePath: upload.path,
          destinationPath: destination,
          temporaryPath: '$destination.cache',
        );
      } finally {
        try {
          await runDirectory.delete(recursive: true);
        } catch (e) {
          AnikumoLogger().w(
            'WebDav: failed to clean danmaku shield sync files',
            error: e,
          );
        }
      }
    });
  }

  Future<void> _updateBox(String boxName) async {
    var directory = await getApplicationSupportDirectory();
    final localFilePath =
        '${directory.path}/hive/${AppProfiles.boxName(boxName)}.hive';
    final tempFilePath = '${webDavLocalTempDirectory.path}/$boxName.tmp';
    final webDavPath = '$_syncRootPath/$boxName.tmp';
    await File(localFilePath).copy(tempFilePath);
    await _publishRemoteFile(
      sourceFilePath: tempFilePath,
      destinationPath: webDavPath,
      temporaryPath: '$webDavPath.cache',
    );
    try {
      await File(tempFilePath).delete();
    } catch (_) {}
  }

  Future<void> syncHistory() {
    return _historySyncSingleFlight.run(() async {
      try {
        await _runWebDavExclusive(_syncHistory);
      } catch (e) {
        AnikumoLogger().e('WebDav: history sync failed', error: e);
        rethrow;
      }
    });
  }

  Future<void> updateCollectibles() async {
    try {
      await _runWebDavExclusive(() async {
        await _updateBox('collectibles');
        if (GStorage.collectChanges.isNotEmpty) {
          await _updateBox('collectchanges');
        }
      });
    } catch (e) {
      AnikumoLogger().e('WebDav: update collectibles failed', error: e);
      rethrow;
    }
  }

  Future<void> _downloadBox(String boxName) async {
    String fileName = '$boxName.tmp';
    final existingFile = File('${webDavLocalTempDirectory.path}/$fileName');
    if (await existingFile.exists()) {
      await existingFile.delete();
    }
    await client.read2File('$_syncRootPath/$fileName', existingFile.path);
  }

  Future<void> syncCollectibles() async {
    return _runWebDavExclusive(_syncCollectibles);
  }

  Future<void> _syncCollectibles() async {
    List<CollectedBangumi> remoteCollectibles = [];
    List<CollectedBangumiChange> remoteChanges = [];

    final files = await client.readDir(_syncRootPath);
    final collectiblesExists = files.any(
      (file) => file.name == 'collectibles.tmp',
    );
    final changesExists = files.any(
      (file) => file.name == 'collectchanges.tmp',
    );
    if (!collectiblesExists && !changesExists) {
      await _updateBox('collectibles');
      if (GStorage.collectChanges.isNotEmpty) {
        await _updateBox('collectchanges');
      }
      return;
    }

    List<Future<void>> downloadFutures = [];
    if (collectiblesExists) {
      downloadFutures.add(
        _downloadBox('collectibles').catchError((e) {
          AnikumoLogger().e('WebDav: download collectibles failed', error: e);
          throw Exception('WebDav: download collectibles failed');
        }),
      );
    }
    if (changesExists) {
      downloadFutures.add(
        _downloadBox('collectchanges').catchError((e) {
          AnikumoLogger().e('WebDav: download collectchanges failed', error: e);
          throw Exception('WebDav: download collectchanges failed');
        }),
      );
    }
    if (downloadFutures.isNotEmpty) {
      await Future.wait(downloadFutures);
    }
    try {
      if (collectiblesExists) {
        remoteCollectibles = await GStorage.getCollectiblesFromFile(
          '${webDavLocalTempDirectory.path}/collectibles.tmp',
        );
      }
      if (changesExists) {
        remoteChanges = await GStorage.getCollectChangesFromFile(
          '${webDavLocalTempDirectory.path}/collectchanges.tmp',
        );
      }
    } catch (e) {
      AnikumoLogger().e('WebDav: get collectibles failed', error: e);
      throw Exception('WebDav: get collectibles from file failed');
    }
    if (remoteChanges.isNotEmpty || remoteCollectibles.isNotEmpty) {
      await GStorage.patchCollectibles(remoteCollectibles, remoteChanges);
    }
    await _updateBox('collectibles');
    if (GStorage.collectChanges.isNotEmpty) {
      await _updateBox('collectchanges');
    }
  }

  Future<void> _syncHistory() async {
    await _ensureHistoryStorage();
    final historySync = HistorySyncService();
    final deviceId = await historySync.getDeviceId();
    final runDirectory = await _createHistorySyncRunDirectory();

    try {
      final downloads = await _downloadHistorySyncFiles(
        runDirectory: runDirectory,
        deviceId: deviceId,
      );
      final snapshotReadResult = await _readRemoteHistorySnapshot(
        historySync,
        downloads.snapshotFile,
      );
      var remoteSnapshot = snapshotReadResult.snapshot;
      var importedLegacyHistory = false;

      if (_isEmptyHistorySnapshot(remoteSnapshot) &&
          downloads.eventFiles.isEmpty) {
        importedLegacyHistory = await _tryImportLegacyHistory(runDirectory);
        if (importedLegacyHistory) {
          remoteSnapshot = await historySync.buildSnapshotFromLocal();
        }
      }

      final snapshotInitialized = GStorage.getSetting(
        SettingsKeys.historySyncSnapshotInitialized,
      );
      final localBatch = await historySync.prepareLocalLogs(
        runDirectory: runDirectory,
        forceCheckpoint:
            snapshotInitialized != true ||
            snapshotReadResult.needsRepair ||
            downloads.currentDeviceLogOversized ||
            importedLegacyHistory,
      );
      final mergedRemoteSnapshot = await _mergeRemoteHistoryEventFiles(
        historySync: historySync,
        snapshot: remoteSnapshot,
        eventFiles: downloads.eventFiles,
      );
      // Salvage interrupted local writes; reject malformed remote files as a whole.
      final mergedFromFiles = await historySync.mergeEventFiles(
        snapshot: mergedRemoteSnapshot,
        eventFiles: localBatch.files,
        inMemoryEvents: await historySync.buildLocalStateEvents(),
        tolerateMalformedLines: true,
      );

      final mergedSnapshot = await historySync.reconcileAndApplySnapshot(
        mergedFromFiles,
      );

      // B389 (#5): handoff prompt — only after a real
      // merge of remote logs, only for other-device
      // progress, deduped in HandoffPromptService; guest
      // mode and hidden works never surface. Best-effort:
      // a prompt failure must never fail the sync.
      try {
        final prompts = await HandoffPromptService.checkAfterSync(
          remoteEvents: await HandoffPromptService.parseEventFiles(
            downloads.eventFiles.map((file) => file.localFile),
          ),
          localDeviceId: deviceId,
          guestMode: PrivacyGate.guestMode,
          isHiddenItem: PrivacySpace.hiddenChecker(),
        );
        if (prompts.isNotEmpty) {
          final first = prompts.first;
          var message = first.episode != null
              ? S.f('接力提示：另一台设备看到《{}》第{}集 {}，进度已同步，可从历史记录继续', [
                  first.workTitle,
                  first.episode,
                  first.progressLabel,
                ])
              : S.f('接力提示：另一台设备看到《{}》{}，进度已同步，可从历史记录继续', [
                  first.workTitle,
                  first.progressLabel,
                ]);
          if (prompts.length > 1) {
            message += S.f('（另有 {} 条）', [prompts.length - 1]);
          }
          AnikumoDialog.showToast(
            message: message,
            duration: const Duration(seconds: 5),
          );
        }
      } catch (_) {}

      if (localBatch.shouldCheckpoint) {
        final snapshotFile = File(
          '${runDirectory.path}${Platform.pathSeparator}snapshot.json',
        );
        await historySync.writeSnapshotFile(mergedSnapshot, snapshotFile);
        await _publishHistorySnapshot(
          snapshotFile: snapshotFile,
          deviceId: deviceId,
        );
        await historySync.completeCheckpoint(localBatch);
        await _removeDeviceHistoryChanges(deviceId);
        await GStorage.putSetting(
          SettingsKeys.historySyncSnapshotInitialized,
          true,
        );
      } else {
        final uploadFile = await historySync.copyActiveLogForUpload(
          runDirectory,
        );
        if (uploadFile != null) {
          await _publishDeviceHistoryChanges(
            sourceFile: uploadFile,
            deviceId: deviceId,
          );
        }
      }
    } finally {
      try {
        if (await runDirectory.exists()) {
          await runDirectory.delete(recursive: true);
        }
      } catch (e) {
        AnikumoLogger().w(
          'WebDav: failed to clean history sync temp directory',
          error: e,
        );
      }
    }
  }

  bool _isEmptyHistorySnapshot(HistorySyncSnapshot snapshot) {
    return snapshot.histories.isEmpty &&
        snapshot.itemVersions.isEmpty &&
        snapshot.progressVersions.isEmpty &&
        snapshot.deletedVersions.isEmpty &&
        snapshot.clearVersion == null;
  }

  Future<_HistorySnapshotReadResult> _readRemoteHistorySnapshot(
    HistorySyncService historySync,
    File? snapshotFile,
  ) async {
    if (snapshotFile == null) {
      return _HistorySnapshotReadResult(
        snapshot: HistorySyncSnapshot.empty(),
        needsRepair: false,
      );
    }

    try {
      return _HistorySnapshotReadResult(
        snapshot: await historySync.readSnapshotFile(snapshotFile),
        needsRepair: false,
      );
    } catch (e, stackTrace) {
      AnikumoLogger().w(
        'WebDav: invalid history snapshot, rebuilding from event logs',
        error: e,
        stackTrace: stackTrace,
      );
      return _HistorySnapshotReadResult(
        snapshot: HistorySyncSnapshot.empty(),
        needsRepair: true,
      );
    }
  }

  Future<HistorySyncSnapshot> _mergeRemoteHistoryEventFiles({
    required HistorySyncService historySync,
    required HistorySyncSnapshot snapshot,
    required List<_DownloadedHistoryEventFile> eventFiles,
  }) async {
    final eventFilesByPath = {
      for (final eventFile in eventFiles)
        eventFile.localFile.path: eventFile.remoteName,
    };
    return historySync.mergeRemoteEventFiles(
      snapshot: snapshot,
      eventFiles: eventFiles.map((eventFile) => eventFile.localFile),
      onInvalidFile: (file, error, stackTrace) async {
        final remoteName = eventFilesByPath[file.path]!;
        AnikumoLogger().w(
          'WebDav: invalid remote history event log $remoteName, skipping',
          error: error,
          stackTrace: stackTrace,
        );
        await _quarantineRemoteHistoryEventFile(remoteName);
      },
    );
  }

  Future<Directory> _createHistorySyncRunDirectory() async {
    await _cleanupStaleHistorySyncRunDirectories();
    return webDavLocalTempDirectory.createTemp('history-sync-run-');
  }

  Future<void> _cleanupStaleHistorySyncRunDirectories() async {
    await _ensureLocalTempDirectory();
    final staleBefore = DateTime.now().subtract(_staleRunDirectoryAge);
    await for (final entity in webDavLocalTempDirectory.list(
      followLinks: false,
    )) {
      if (entity is! Directory) {
        continue;
      }
      final name = entity.path.split(Platform.pathSeparator).last;
      if (!name.startsWith('history-sync-run-')) {
        continue;
      }
      try {
        final stat = await entity.stat();
        // A recent directory may belong to another running Anikumo process.
        if (stat.modified.isAfter(staleBefore)) {
          continue;
        }
        await entity.delete(recursive: true);
      } catch (e) {
        AnikumoLogger().w(
          'WebDav: failed to remove stale history sync directory $name',
          error: e,
        );
      }
    }
  }

  Future<_HistorySyncDownloads> _downloadHistorySyncFiles({
    required Directory runDirectory,
    required String deviceId,
  }) async {
    File? snapshotFile;
    final historyEntries = await client.readDir(_historyRootPath);
    final hasSnapshot = historyEntries.any(
      (file) => file.name == 'snapshot.json',
    );
    if (hasSnapshot) {
      snapshotFile = File(
        '${runDirectory.path}${Platform.pathSeparator}remote-snapshot.json',
      );
      await client.read2File(_historySnapshotPath, snapshotFile.path);
    }

    final eventFiles = <_DownloadedHistoryEventFile>[];
    var currentDeviceLogOversized = false;
    final changeEntries = await client.readDir(_historyChangesPath);
    var index = 0;
    for (final entry in changeEntries) {
      final name = entry.name ?? '';
      if (!name.endsWith('.jsonl') || entry.size == 0) {
        continue;
      }
      final localFile = File(
        '${runDirectory.path}${Platform.pathSeparator}'
        'remote-events-${index++}.jsonl',
      );
      await client.read2File('$_historyChangesPath/$name', localFile.path);
      if (name == '$deviceId.jsonl' &&
          await localFile.length() >
              HistorySyncService.checkpointLogThresholdBytes) {
        currentDeviceLogOversized = true;
      }
      eventFiles.add(
        _DownloadedHistoryEventFile(remoteName: name, localFile: localFile),
      );
    }

    return _HistorySyncDownloads(
      snapshotFile: snapshotFile,
      eventFiles: eventFiles,
      currentDeviceLogOversized: currentDeviceLogOversized,
    );
  }

  Future<void> _publishHistorySnapshot({
    required File snapshotFile,
    required String deviceId,
  }) {
    return _publishRemoteFile(
      sourceFilePath: snapshotFile.path,
      destinationPath: _historySnapshotPath,
      temporaryPath: '$_historySnapshotPath.$deviceId.cache',
    );
  }

  Future<void> _publishDeviceHistoryChanges({
    required File sourceFile,
    required String deviceId,
  }) {
    final destinationPath = '$_historyChangesPath/$deviceId.jsonl';
    return _publishRemoteFile(
      sourceFilePath: sourceFile.path,
      destinationPath: destinationPath,
      temporaryPath: '$destinationPath.cache',
    );
  }

  Future<void> _publishRemoteFile({
    required String sourceFilePath,
    required String destinationPath,
    required String temporaryPath,
  }) async {
    await _remoteFileCommitter.replaceFile(
      sourceFilePath: sourceFilePath,
      temporaryPath: temporaryPath,
      destinationPath: destinationPath,
      remove: (path) => client.remove(path),
      uploadFromFile: (sourceFilePath, remotePath) =>
          client.writeFromFile(sourceFilePath, remotePath),
      rename: (sourcePath, targetPath) =>
          client.rename(sourcePath, targetPath, true),
      exists: _remoteEntryExists,
    );
  }

  Future<void> _removeDeviceHistoryChanges(String deviceId) async {
    final remotePath = '$_historyChangesPath/$deviceId.jsonl';
    try {
      await client.remove(remotePath);
    } catch (e) {
      AnikumoLogger().w(
        'WebDav: failed to remove checkpointed device history log',
        error: e,
      );
    }
  }

  Future<void> _quarantineRemoteHistoryEventFile(String remoteName) {
    final sourcePath = '$_historyChangesPath/$remoteName';
    final quarantinePath =
        '$sourcePath.invalid.'
        '${DateTime.now().millisecondsSinceEpoch}';
    return _quarantineRemoteFile(
      sourcePath: sourcePath,
      quarantinePath: quarantinePath,
      description: 'history event log $remoteName',
    );
  }

  Future<void> _ensureHistoryStorage() async {
    await _ensureLocalTempDirectory();
    await _ensureRemoteDirectory(_syncRootPath);
    await _ensureRemoteDirectory(_historyRootPath);
    await _ensureRemoteDirectory(_historyChangesPath);
  }

  Future<void> _ensureLocalTempDirectory() async {
    if (!await webDavLocalTempDirectory.exists()) {
      await webDavLocalTempDirectory.create(recursive: true);
    }
  }

  Future<void> _ensureRemoteDirectory(String path) async {
    try {
      await client.mkdir(path);
    } catch (e) {
      if (!await _remoteEntryExists(path)) {
        rethrow;
      }
    }
  }

  Future<bool> _remoteEntryExists(String path) async {
    final normalized = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final index = normalized.lastIndexOf('/');
    final parent = index <= 0 ? '/' : normalized.substring(0, index);
    final name = normalized.substring(index + 1);
    try {
      final files = await client.readDir(parent);
      return files.any((file) => file.name == name);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _tryImportLegacyHistory(Directory runDirectory) async {
    final syncEntries = await client.readDir(_syncRootPath);
    if (!syncEntries.any((file) => file.name == 'histories.tmp')) {
      return false;
    }

    const fileName = 'histories.tmp';
    final existingFile = File(
      '${runDirectory.path}${Platform.pathSeparator}$fileName',
    );
    try {
      await client.read2File('$_syncRootPath/$fileName', existingFile.path);
    } catch (e, stackTrace) {
      AnikumoLogger().w(
        'WebDav: failed to download legacy history backup, skipping import',
        error: e,
        stackTrace: stackTrace,
      );
      return false;
    }

    try {
      await GStorage.patchHistory(existingFile.path);
      AnikumoLogger().i('WebDav: imported legacy history backup');
      return true;
    } catch (e, stackTrace) {
      AnikumoLogger().w(
        'WebDav: invalid legacy history backup, skipping import',
        error: e,
        stackTrace: stackTrace,
      );
      await _quarantineLegacyHistoryBackup();
      return false;
    }
  }

  Future<void> _quarantineLegacyHistoryBackup() async {
    final quarantinePath =
        '$_syncRootPath/histories.invalid.'
        '${DateTime.now().millisecondsSinceEpoch}.tmp';
    await _quarantineRemoteFile(
      sourcePath: '$_syncRootPath/histories.tmp',
      quarantinePath: quarantinePath,
      description: 'legacy history backup',
    );
  }

  Future<void> _quarantineRemoteFile({
    required String sourcePath,
    required String quarantinePath,
    required String description,
  }) async {
    try {
      await client.rename(sourcePath, quarantinePath, false);
      AnikumoLogger().w(
        'WebDav: moved invalid $description to $quarantinePath',
      );
    } catch (e, stackTrace) {
      AnikumoLogger().w(
        'WebDav: failed to quarantine invalid $description',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  static String get _backupsPath => '$_syncRootPath/backups';

  /// Batch 287 (#3): uploads one encrypted cloud-backup
  /// file into `anikumoSync/backups/` (created on
  /// demand), through the same serialized queue and
  /// temp-then-rename publish as every other lane.
  Future<void> uploadCloudBackup({
    required String localPath,
    required String fileName,
  }) {
    return _runWebDavExclusive(() async {
      if (!initialized) await _init();
      await _ensureRemoteDirectory(_backupsPath);
      await _publishRemoteFile(
        sourceFilePath: localPath,
        destinationPath: '$_backupsPath/$fileName',
        temporaryPath: '$_backupsPath/$fileName.cache',
      );
    });
  }

  /// Batch 287 (#3): the file names currently in the
  /// cloud-backup directory (empty when it does not
  /// exist yet).
  Future<List<String>> listCloudBackups() {
    return _runWebDavExclusive(() async {
      if (!initialized) await _init();
      await _ensureRemoteDirectory(_backupsPath);
      final entries = await client.readDir(_backupsPath);
      return [
        for (final entry in entries)
          if (entry.name != null && entry.isDir != true) entry.name!,
      ];
    });
  }

  /// Batch 287 (#3): deletes one cloud-backup file
  /// (the keep-newest-3 pruning).
  Future<void> deleteCloudBackup(String fileName) {
    return _runWebDavExclusive(() async {
      if (!initialized) await _init();
      await client.remove('$_backupsPath/$fileName');
    });
  }

  Future<void> ping() async {
    try {
      await client.ping();
    } catch (e) {
      AnikumoLogger().e('WebDav: WebDav ping failed', error: e);
      rethrow;
    }
  }
}

class _HistorySyncDownloads {
  const _HistorySyncDownloads({
    required this.snapshotFile,
    required this.eventFiles,
    required this.currentDeviceLogOversized,
  });

  final File? snapshotFile;
  final List<_DownloadedHistoryEventFile> eventFiles;
  final bool currentDeviceLogOversized;
}

class _DownloadedHistoryEventFile {
  const _DownloadedHistoryEventFile({
    required this.remoteName,
    required this.localFile,
  });

  final String remoteName;
  final File localFile;
}

class _HistorySnapshotReadResult {
  const _HistorySnapshotReadResult({
    required this.snapshot,
    required this.needsRepair,
  });

  final HistorySyncSnapshot snapshot;
  final bool needsRepair;
}
