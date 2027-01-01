import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/hive_registrar.g.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/modules/collect/collect_change_module.dart';
import 'package:anikumo/modules/collect/collect_sync_merger.dart';
import 'package:anikumo/modules/search/search_history_module.dart';
import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/services/storage/history_storage_coordinator.dart';
import 'package:anikumo/services/download/download_path_migration.dart';
import 'package:anikumo/services/profile/app_profiles.dart';

import 'package:anikumo/services/storage/settings_keys.dart';
export 'package:anikumo/services/storage/settings_keys.dart';

class GStorage {
  /// Don't use favorites box, it's replaced by collectibles.
  static late Box<BangumiItem> favorites;
  static late Box<CollectedBangumi> collectibles;

  /// B379 （中）: bumped by every collectibles write that
  /// goes through this class — including external ones
  /// (Bangumi/AniList sync, backup restore, migration,
  /// auto-archive) — so a mounted favorites page can
  /// refresh instead of showing its initState snapshot
  /// until re-entry.
  static final ValueNotifier<int> collectiblesRevision =
      ValueNotifier<int>(0);
  static late Box<History> histories;
  static late Box<CollectedBangumiChange> collectChanges;
  static late Box<String> shieldList;
  static late final Box<dynamic> _setting;
  static late Box<SearchHistory> searchHistory;
  static late Box<DownloadRecord> downloads;

  /// Hive directory path, initialized during init()
  static String? _hivePath;

  /// Queue to serialize write operations
  static Future<void> _collectChangesWriteQueue = Future.value();

  /// Next ID
  static int _nextCollectChangeId = 0;

  /// Flag to indicate if the next ID has initialized
  static bool _collectChangeIdInitialized = false;

  /// Ensure collect-related write sequentially
  static Future<T> _runCollectChangesWriteExclusive<T>(
    Future<T> Function() action,
  ) {
    final completer = Completer<T>();
    final previousWrite = _collectChangesWriteQueue;

    _collectChangesWriteQueue = (() async {
      try {
        await previousWrite;
      } catch (_) {}

      try {
        completer.complete(await action());
      } catch (e, stackTrace) {
        completer.completeError(e, stackTrace);
      }
    })();

    return completer.future;
  }

  /// init id generator
  static void _initializeNextCollectChangeIdLocked() {
    if (_collectChangeIdInitialized) {
      return;
    }

    var maxExistingId = 0;
    for (final key in collectChanges.keys) {
      if (key is int && key > maxExistingId) {
        maxExistingId = key;
      }
    }

    _nextCollectChangeId = maxExistingId;
    _collectChangeIdInitialized = true;
  }

  /// Generate id for collect change
  static int _generateCollectChangeIdLocked() {
    _initializeNextCollectChangeIdLocked();

    final currentSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    // Ensure ID is greater than any existing ID, or equal to current timestamp.
    var nextId = _nextCollectChangeId < currentSeconds
        ? currentSeconds
        : _nextCollectChangeId + 1;
    while (collectChanges.containsKey(nextId)) {
      nextId++;
    }
    _nextCollectChangeId = nextId;
    return nextId;
  }

  /// Append a new collect change
  static Future<CollectedBangumiChange> appendCollectChange({
    required int bangumiId,
    required int action,
    required int type,
    int? timestamp,
  }) {
    return _runCollectChangesWriteExclusive(() async {
      final change = CollectedBangumiChange(
        _generateCollectChangeIdLocked(),
        bangumiId,
        action,
        type,
        timestamp ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000),
      );
      await collectChanges.put(change.id, change);
      await collectChanges.flush();
      return change;
    });
  }

  /// Update an existing collect change
  static Future<void> putCollectChange(CollectedBangumiChange change) {
    return _runCollectChangesWriteExclusive(() async {
      _initializeNextCollectChangeIdLocked();
      if (change.id > _nextCollectChangeId) {
        _nextCollectChangeId = change.id;
      }
      await collectChanges.put(change.id, change);
      await collectChanges.flush();
    });
  }

  /// Put a collectible using the same write queue
  static Future<void> putCollectible(CollectedBangumi collectible) {
    return _runCollectChangesWriteExclusive(() async {
      await collectibles.put(collectible.bangumiItem.id, collectible);
      await collectibles.flush();
      collectiblesRevision.value++;
    });
  }

  /// Delete a collectible using the shared collect write queue.
  static Future<void> deleteCollectible(int bangumiId) {
    return _runCollectChangesWriteExclusive(() async {
      await collectibles.delete(bangumiId);
      // Batch 348a: a backup restore used to write collectibles
      // under the STRING id, invisible to every int-key lookup and
      // undeletable from the UI. Clean that legacy twin up too.
      await collectibles.delete(bangumiId.toString());
      await collectibles.flush();
      collectiblesRevision.value++;
    });
  }

  /// Batch 348a: type transition guarded inside the write queue.
  /// Auto-archive reads an entry, waits on the network, then used
  /// to write its stale snapshot back — resurrecting a collect the
  /// user deleted (or reverting a status they changed) meanwhile.
  /// Returns false when the stored entry is gone or no longer has
  /// [expectedType].
  static Future<bool> updateCollectibleTypeIfCurrent(
    int bangumiId, {
    required int expectedType,
    required int newType,
  }) {
    return _runCollectChangesWriteExclusive(() async {
      final current = collectibles.get(bangumiId);
      if (current == null || current.type != expectedType) return false;
      current.type = newType;
      current.time = DateTime.now();
      await collectibles.put(bangumiId, current);
      await collectibles.flush();
      collectiblesRevision.value++;
      return true;
    });
  }

  /// Batch 348a: backup-restore merge for collectibles, inside the
  /// write queue so a toggle racing the restore cannot be clobbered
  /// by (or clobber) it. Newer [CollectedBangumi.time] wins per id;
  /// keys are the int id every other path uses.
  static Future<void> applyRestoredCollectibles(
    List<CollectedBangumi> incoming,
  ) {
    return _runCollectChangesWriteExclusive(() async {
      final writes = <int, CollectedBangumi>{};
      for (final item in incoming) {
        final id = item.bangumiItem.id;
        final local = collectibles.get(id);
        if (local == null || item.time.isAfter(local.time)) {
          writes[id] = item;
        }
      }
      if (writes.isNotEmpty) {
        await collectibles.putAll(writes);
        await collectibles.flush();
        collectiblesRevision.value++;
      }
    });
  }

  // Batch 348a: coalesced durability flush. Hive's put future
  // completes once the frame reaches the OS, which survives a
  // process kill but not a power loss; flush() is the fsync.
  // Settings sliders write per tick, so fsync-per-write would
  // jank — instead each box flushes once, shortly after its
  // writes settle, and flushAll() runs when the app backgrounds.
  static final Map<Box<dynamic>, Timer> _flushTimers = {};

  static void flushSoon(Box<dynamic> box) {
    _flushTimers[box]?.cancel();
    _flushTimers[box] = Timer(const Duration(milliseconds: 500), () {
      _flushTimers.remove(box);
      unawaited(box.flush().catchError((_) {}));
    });
  }

  /// Flush every box now (app backgrounding / exit). Best-effort
  /// per box: one failing box must not block the rest.
  static Future<void> flushAll() async {
    // B376: land any debounced numeric settings first so the
    // flush below actually covers them.
    await flushPendingSettings();
    for (final timer in _flushTimers.values) {
      timer.cancel();
    }
    _flushTimers.clear();
    for (final box in <Box<dynamic>>[
      favorites,
      collectibles,
      histories,
      _setting,
      collectChanges,
      shieldList,
      searchHistory,
      downloads,
    ]) {
      try {
        await box.flush();
      } catch (_) {}
    }
  }

  static Future init() async {
    _hivePath = '${(await getApplicationSupportDirectory()).path}/hive';

    Hive.registerAdapters();

    // B376: open all boxes in parallel — they are distinct
    // files, and the sequential awaits serialized eight
    // disk opens on the cold-start path. Each still gets
    // its own corruption recovery. (The legacy favorites
    // box stays: CollectCrudRepository still reads it for
    // the old-version migration, so it cannot be dropped.)
    final opened = await Future.wait<Object>([
      _openBoxSafe<BangumiItem>(AppProfiles.boxName('favorites')),
      _openBoxSafe<CollectedBangumi>(AppProfiles.boxName('collectibles')),
      _openBoxSafe<History>(AppProfiles.boxName('histories')),
      _openBoxSafe<dynamic>(AppProfiles.boxName('setting')),
      _openBoxSafe<CollectedBangumiChange>(
          AppProfiles.boxName('collectchanges')),
      _openBoxSafe<String>(AppProfiles.boxName('shieldList')),
      _openBoxSafe<SearchHistory>(AppProfiles.boxName('searchHistory')),
      _openBoxSafe<DownloadRecord>(AppProfiles.boxName('downloads')),
    ]);
    favorites = opened[0] as Box<BangumiItem>;
    collectibles = opened[1] as Box<CollectedBangumi>;
    histories = opened[2] as Box<History>;
    _setting = opened[3] as Box<dynamic>;
    collectChanges = opened[4] as Box<CollectedBangumiChange>;
    shieldList = opened[5] as Box<String>;
    searchHistory = opened[6] as Box<SearchHistory>;
    downloads = opened[7] as Box<DownloadRecord>;
    if (Platform.isIOS) {
      await rebaseIosDownloadPaths(downloads);
    }
  }

  /// Open a Hive box with automatic recovery on corruption.
  /// If the box is corrupted, delete it and create a new empty one.
  static Future<Box<T>> _openBoxSafe<T>(String boxName) async {
    try {
      return await Hive.openBox<T>(boxName);
    } catch (e) {
      AnikumoLogger().e(
          'GStorage: Box "$boxName" corrupted, attempting recovery',
          error: e);

      // Delete the corrupted box files
      await _deleteBoxFiles(boxName);

      // Try to open again (will create a new empty box)
      try {
        final box = await Hive.openBox<T>(boxName);
        AnikumoLogger()
            .i('GStorage: Box "$boxName" recovered successfully (data lost)');
        return box;
      } catch (e2) {
        AnikumoLogger()
            .e('GStorage: Failed to recover box "$boxName"', error: e2);
        rethrow;
      }
    }
  }

  /// Delete Hive box files for a given box name
  static Future<void> _deleteBoxFiles(String boxName) async {
    if (_hivePath == null) return;

    final boxFile = File('$_hivePath/$boxName.hive');
    final lockFile = File('$_hivePath/$boxName.lock');

    try {
      if (await boxFile.exists()) {
        await boxFile.delete();
        AnikumoLogger().i('GStorage: Deleted corrupted box file: $boxName.hive');
      }
      if (await lockFile.exists()) {
        await lockFile.delete();
        AnikumoLogger().i('GStorage: Deleted lock file: $boxName.lock');
      }
    } catch (e) {
      AnikumoLogger()
          .e('GStorage: Failed to delete box files for "$boxName"', error: e);
    }
  }

  static Future<void> backupBox(String boxName, String backupFilePath) async {
    final appDocumentDir = await getApplicationSupportDirectory();
    final hiveBoxFile = File('${appDocumentDir.path}/hive/$boxName.hive');
    if (await hiveBoxFile.exists()) {
      await hiveBoxFile.copy(backupFilePath);
      AnikumoLogger().i('GStorage: backup success: $backupFilePath');
    } else {
      AnikumoLogger().w('GStorage: Hive box does not exist: $boxName');
    }
  }

  static Future<void> patchHistory(String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox = await Hive.openBox('tempHistoryBox', bytes: backupContent);
    try {
      final tempBoxItems = tempBox.toMap().entries;
      await HistoryStorageCoordinator().run(() async {
        for (final tempBoxItem in tempBoxItems) {
          final tempHistory = tempBoxItem.value as History;
          tempHistory.entryKind =
              HistoryEntryKind.normalize(tempHistory.entryKind);
          final targetKey = tempHistory.key;
          final existing = histories.get(targetKey);
          if (existing == null ||
              existing.lastWatchTime.isBefore(tempHistory.lastWatchTime)) {
            await histories.put(targetKey, tempHistory);
          }
        }
        await histories.flush();
      });
    } finally {
      await tempBox.close();
    }
  }

  static Future<void> restoreCollectibles(String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox =
        await Hive.openBox('tempCollectiblesBox', bytes: backupContent);
    try {
      final tempBoxItems = tempBox.toMap().entries;
      AnikumoLogger().i(
          'WebDav: restoring collectibles. tempCollectiblesBox length ${tempBoxItems.length}');

      // Batch 348a: replace without clear()-then-put — a crash or
      // throw between the two used to leave the collection empty
      // or half-restored. Write the new set first (int keys, the
      // only form lookups use), then drop keys it does not cover,
      // all inside the collect write queue.
      final restored = <int, CollectedBangumi>{
        for (final entry in tempBoxItems)
          (entry.value as CollectedBangumi).bangumiItem.id:
              entry.value as CollectedBangumi,
      };
      await _runCollectChangesWriteExclusive(() async {
        await collectibles.putAll(restored);
        final stale = collectibles.keys
            .where((key) => key is! int || !restored.containsKey(key))
            .toList();
        if (stale.isNotEmpty) await collectibles.deleteAll(stale);
        await collectibles.flush();
      });
    } finally {
      await tempBox.close();
    }
  }

  static Future<List<CollectedBangumi>> getCollectiblesFromFile(
      String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    // B424: unique name + try-finally + type filter. A
    // leaked same-name box made Hive return the OLD backup
    // on retry; a wrong-typed row crashed the cast.
    final name =
        'tempCollectiblesBox_${DateTime.now().microsecondsSinceEpoch}';
    final tempBox = await Hive.openBox(name, bytes: backupContent);
    try {
      final tempBoxItems = tempBox.toMap().entries;
      AnikumoLogger().i(
          'WebDav: get collectibles from file. tempCollectiblesBox length ${tempBoxItems.length}');
      return [
        for (final item in tempBoxItems)
          if (item.value is CollectedBangumi) item.value as CollectedBangumi,
      ];
    } finally {
      await tempBox.close();
      await Hive.deleteBoxFromDisk(name);
    }
  }

  static Future<List<CollectedBangumiChange>> getCollectChangesFromFile(
      String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final name =
        'tempCollectChangesBox_${DateTime.now().microsecondsSinceEpoch}';
    final tempBox = await Hive.openBox(name, bytes: backupContent);
    try {
      final tempBoxItems = tempBox.toMap().entries;
      AnikumoLogger().i(
          'WebDav: get collectChanges from file. tempCollectChangesBox length ${tempBoxItems.length}');
      return [
        for (final item in tempBoxItems)
          if (item.value is CollectedBangumiChange)
            item.value as CollectedBangumiChange,
      ];
    } finally {
      await tempBox.close();
      await Hive.deleteBoxFromDisk(name);
    }
  }

  static Future<void> patchCollectibles(
      List<CollectedBangumi> remoteCollectibles,
      List<CollectedBangumiChange> remoteChanges) async {
    await _runCollectChangesWriteExclusive(() async {
      final mergeResult = CollectSyncMerger.mergeWebDav(
        localCollectibles: collectibles.values.toList(),
        localChanges: collectChanges.values.toList(),
        remoteCollectibles: remoteCollectibles,
        remoteChanges: remoteChanges,
      );

      // Update local storage. Batch 348a: putAll-then-delete-stale
      // instead of clear()-then-put, so an interruption mid-sync
      // cannot leave either box empty or half-written.
      final mergedCollectibles = <int, CollectedBangumi>{
        for (var collect in mergeResult.collectibles)
          collect.bangumiItem.id: collect,
      };
      await collectibles.putAll(mergedCollectibles);
      final staleCollectibles = collectibles.keys
          .where((key) => key is! int || !mergedCollectibles.containsKey(key))
          .toList();
      if (staleCollectibles.isNotEmpty) {
        await collectibles.deleteAll(staleCollectibles);
      }
      await collectibles.flush();

      final mergedChanges = <int, CollectedBangumiChange>{
        for (var change in mergeResult.changes) change.id: change,
      };
      await collectChanges.putAll(mergedChanges);
      final staleChanges = collectChanges.keys
          .where((key) => key is! int || !mergedChanges.containsKey(key))
          .toList();
      if (staleChanges.isNotEmpty) {
        await collectChanges.deleteAll(staleChanges);
      }
      await collectChanges.flush();

      _collectChangeIdInitialized = false;
      _initializeNextCollectChangeIdLocked();
    });
  }

  static T getSetting<T>(
    SettingKey<T> key, {
    SettingContext context = const SettingContext(),
  }) {
    final defaultValue = key.resolveDefault(context);
    // B376: a debounced numeric write (slider drag) is the
    // newest value even before it lands in the box.
    // B388: guard with containsKey — when the call site's
    // context infers a nullable T (e.g. nested in a
    // String? parameter), `null is T` is true, so a bare
    // type check returned null for every unset pending /
    // stored value instead of the stored value / default.
    if (_pendingSettingValues.containsKey(key.name)) {
      final pending = _pendingSettingValues[key.name];
      if (pending is T) {
        return pending;
      }
    }
    if (_setting.containsKey(key.name)) {
      final storedValue = _setting.get(key.name);
      if (storedValue is T) {
        return storedValue;
      }
    }
    return defaultValue;
  }

  /// B379 （高5): whether the user ever stored [key], as
  /// opposed to reading its default — the startup-page
  /// merge needs this to tell an explicit choice from
  /// the legacy start-tab value.
  static bool hasStoredSetting(SettingKey<Object?> key) =>
      _pendingSettingValues.containsKey(key.name) ||
      _setting.containsKey(key.name);

  // B376: slider onChanged fires per tick and each tick used
  // to append a Hive frame. Numeric writes are coalesced:
  // the value is visible through getSetting immediately,
  // the box write lands 250 ms after the last tick (or at
  // once via flushPendingSettings on slider release /
  // backgrounding). Non-numeric writes stay immediate.
  static const Duration _settingDebounce = Duration(milliseconds: 250);
  static final Map<String, Object?> _pendingSettingValues = {};
  static final Map<String, Timer> _pendingSettingTimers = {};
  static final Map<String, DateTime> _lastNumericSettingWrite = {};

  static Future<void> putSetting<T>(SettingKey<T> key, T value) async {
    if (value is num) {
      final now = DateTime.now();
      final last = _lastNumericSettingWrite[key.name];
      // A lone write (or the first tick of a drag) lands
      // immediately, exactly as before; only rapid repeats
      // of the same key coalesce into one trailing write.
      if (last == null ||
          now.difference(last) >= _settingDebounce &&
              !_pendingSettingValues.containsKey(key.name)) {
        if (_lastNumericSettingWrite.length > 512) {
          _lastNumericSettingWrite.clear();
        }
        _lastNumericSettingWrite[key.name] = now;
        await _setting.put(key.name, value);
        flushSoon(_setting);
        return;
      }
      _pendingSettingValues[key.name] = value;
      _pendingSettingTimers[key.name]?.cancel();
      _pendingSettingTimers[key.name] = Timer(_settingDebounce, () {
        _pendingSettingTimers.remove(key.name);
        final latest = _pendingSettingValues.remove(key.name);
        _lastNumericSettingWrite[key.name] = DateTime.now();
        unawaited(_setting.put(key.name, latest).then((_) {
          flushSoon(_setting);
        }).catchError((_) {}));
      });
      return;
    }
    // An immediate write supersedes any pending one for the
    // same key so a stale timer cannot overwrite it later.
    _pendingSettingTimers.remove(key.name)?.cancel();
    _pendingSettingValues.remove(key.name);
    await _setting.put(key.name, value);
    flushSoon(_setting);
  }

  /// Land every debounced numeric setting now (slider
  /// onChangeEnd, app backgrounding via flushAll).
  static Future<void> flushPendingSettings() async {
    if (_pendingSettingValues.isEmpty) return;
    for (final timer in _pendingSettingTimers.values) {
      timer.cancel();
    }
    _pendingSettingTimers.clear();
    final pending = Map<String, Object?>.of(_pendingSettingValues);
    _pendingSettingValues.clear();
    try {
      await _setting.putAll(pending);
      flushSoon(_setting);
    } catch (_) {}
  }

  // B376: JSON-string settings are re-decoded on hot paths
  // (collect groups load per rebuild). Memoize the decoded
  // value per key, keyed by the raw string: an unchanged
  // string returns the same decoded object without a
  // re-decode. Callers must treat the result as read-only
  // (build fresh models from it, never mutate it).
  static final Map<String, (String, Object?)> _decodedSettingJson = {};
  static const int _decodedSettingJsonCap = 64;

  /// Decoded JSON for a JSON-string setting, or null when
  /// the stored string is empty / not valid JSON. The raw
  /// string is compared first; only a changed string pays
  /// for a decode.
  static Object? decodeSettingJson(SettingKey<String> key) {
    final raw = getSetting(key);
    if (raw.isEmpty) return null;
    final hit = _decodedSettingJson[key.name];
    if (hit != null && hit.$1 == raw) return hit.$2;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      decoded = null;
    }
    _decodedSettingJson.remove(key.name);
    _decodedSettingJson[key.name] = (raw, decoded);
    while (_decodedSettingJson.length > _decodedSettingJsonCap) {
      _decodedSettingJson.remove(_decodedSettingJson.keys.first);
    }
    return decoded;
  }

  static Stream<void> watchSettings(Iterable<SettingKey<Object?>> keys) {
    final names = keys.map((key) => key.name).toSet();
    return _setting.watch().where((event) => names.contains(event.key)).map((_) {});
  }

  static List<String> getStringListSettingByName(
    String key, {
    List<String> defaultValue = const [],
  }) {
    final storedValue = _setting.get(key);
    if (storedValue is List) {
      return storedValue.whereType<String>().toList();
    }
    return defaultValue;
  }

  static Future<void> putStringListSettingByName(
    String key,
    List<String> value,
  ) async {
    await _setting.put(key, value);
    flushSoon(_setting);
  }

  static Future<void> resetSettings(Iterable<SettingKey<Object?>> keys) async {
    // B376: drop pending debounced writes for reset keys,
    // or the timer would resurrect the deleted value.
    for (final key in keys) {
      _pendingSettingTimers.remove(key.name)?.cancel();
      _pendingSettingValues.remove(key.name);
      _decodedSettingJson.remove(key.name);
    }
    await _setting.deleteAll(keys.map((key) => key.name));
    await _setting.flush();
  }

  static Future<void> resetPlayerSettings() async {
    // B379 （高6): byGroup filters SettingsKeys.all, and
    // five player settings were never registered there
    // (playbackMode / bufferProfile / defaultOpSkipSeconds
    // / defaultEdSkipSeconds / doubleTapAction), so this
    // reset silently kept them. The registry is complete
    // now; the keys below share the player group but are
    // credentials, caches or user data, not playback
    // settings, and must survive a settings reset.
    const keep = <SettingKey<Object?>>{
      SettingsKeys.tmdbApiKey,
      SettingsKeys.tmdbMatchCache,
      SettingsKeys.onlineSubtitleApiKey,
      SettingsKeys.skipMemoryJson,
      SettingsKeys.roadPreferenceJson,
      SettingsKeys.videoBookmarksJson,
      SettingsKeys.playQueueJson,
    };
    await resetSettings(
      SettingsKeys.byGroup(
        SettingGroup.player,
      ).where((key) => !keep.contains(key)),
    );
  }

  static Future<void> resetDanmakuSettings() async {
    // B379 （高6): same registry completion — the DanDan
    // credentials and locally sent danmaku share the
    // danmaku group but are not display settings.
    const keep = <SettingKey<Object?>>{
      SettingsKeys.danmakuAppId,
      SettingsKeys.danmakuAppKey,
      SettingsKeys.danmakuLocalSentJson,
    };
    await resetSettings(
      SettingsKeys.byGroup(
        SettingGroup.danmaku,
      ).where((key) => !keep.contains(key)),
    );
  }

  GStorage._();
}
