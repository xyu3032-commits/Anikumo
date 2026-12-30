import 'dart:io';

import 'package:hive_ce/hive.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/modules/collect/collect_change_module.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/modules/search/search_history_module.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/services/collect/collect_groups.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/profile/app_profiles.dart';
import 'package:anikumo/services/profile/profile_copy_sensitive.dart';

export 'package:anikumo/services/profile/profile_copy_sensitive.dart'
    show isCopyableSettingKey, isSensitiveCopyTable, isSensitiveSettingKey;

/// B392 (#16): copy data between local profiles.
///
/// Each profile owns Hive boxes named by
/// [ProfileRegistry.boxName]; copying opens the source
/// and target boxes for the chosen categories and merges
/// entries into the target (same key overwritten,
/// target-only entries kept, source never deleted).
/// Boxes already open in this process (the active
/// profile, engine tables) are reused and never closed
/// here; boxes this copy opened are closed in a
/// `finally`, success or failure.
///
/// B396 hardening:
///  * Settings copy is whitelist-first — see
///    profile_copy_sensitive.dart. Credentials, cookie
///    jars, sessions, user-filled addresses, device ids
///    and PIN/privacy/guest state never travel.
///  * Privacy-space hidden markers travel with the
///    copy (merged into the target, target PIN fields
///    preserved), so a hidden work never becomes
///    visible just because it was copied.
///  * Download records copy as records only, pointing
///    at an isolated per-target directory that holds
///    no files: deleting the copy can never delete the
///    source profile's files, and re-downloading in
///    the target writes only into the isolated dir.
///  * A failure mid-copy rolls back every target entry
///    already written (prior value restored, new keys
///    removed) and closes every box this copy opened,
///    so no half-copied profile is left behind.
enum ProfileCopyCategory {
  favorites,
  history,
  settings,
  downloads,
  film,
}

/// Fixed box bases per category. The film category also
/// discovers `liuguang_<table>` boxes from the Hive
/// directory, since table names belong to the engine.
const Map<ProfileCopyCategory, List<String>> profileCopyBoxes = {
  ProfileCopyCategory.favorites: ['collectibles', 'favorites'],
  ProfileCopyCategory.history: ['histories', 'searchHistory'],
  ProfileCopyCategory.settings: ['setting'],
  ProfileCopyCategory.downloads: ['downloads', 'shieldList'],
  ProfileCopyCategory.film: ['moyuan_store'],
};

/// Merge plan for one box: entries to write into the
/// target. With [skipSensitive] (the settings box) only
/// whitelist-copyable keys survive. Pure — unit-tested.
Map<Object, Object?> profileCopyMerge(
  Map<Object, Object?> source, {
  bool skipSensitive = false,
}) => {
  for (final entry in source.entries)
    if (!skipSensitive || isCopyableSettingKey('${entry.key}'))
      entry.key: entry.value,
};

/// B396 (#2): a download record rewritten for the
/// target profile. The copy owns no files: every
/// episode points at [isolatedRoot] (a per-target
/// directory under the default download root, so the
/// existing delete/resume root guards accept it),
/// carries no local file path, and is paused at 0% —
/// deleting it removes only the isolated directory,
/// never the source profile's files. The signed
/// network URL is dropped; the episode page URL stays
/// so the target can re-resolve and re-download.
/// Pure — unit-tested.
DownloadRecord profileCopyIsolateDownload(
  DownloadRecord record, {
  required String isolatedRoot,
}) {
  final plugin = record.pluginName.replaceAll(
    RegExp(r'[\\/:*?"<>|]'),
    '_',
  );
  return DownloadRecord(
    record.bangumiId,
    record.bangumiName,
    record.bangumiCover,
    record.pluginName,
    {
      for (final entry in record.episodes.entries)
        entry.key: DownloadEpisode(
          entry.value.episodeNumber,
          entry.value.episodeName,
          entry.value.road,
          entry.value.status == DownloadStatus.failed
              ? DownloadStatus.failed
              : DownloadStatus.paused,
          0,
          entry.value.totalSegments,
          0,
          '',
          '$isolatedRoot/${record.bangumiId}_$plugin/${entry.key}',
          '',
          null,
          '',
          0,
          entry.value.episodePageUrl,
          danmakuData: entry.value.danmakuData,
          danDanBangumiID: entry.value.danDanBangumiID,
        ),
    },
    record.createdAt,
  );
}

/// B396 (#2): merge the source profile's hidden
/// markers into the target's privacy-space document.
/// Hidden keys/groups union; the target's PIN hash,
/// salt and attempt limiter are preserved exactly —
/// the source PIN never travels. Returns null when
/// the source hides nothing. Pure — unit-tested.
String? profileCopyMergeHiddenMarkers({
  required String sourcePrivacyJson,
  required String targetPrivacyJson,
}) {
  final source = PrivacySpaceState.decode(sourcePrivacyJson);
  if (!source.hasHidden) return null;
  final target = PrivacySpaceState.decode(targetPrivacyJson);
  target.hiddenKeys.addAll(source.hiddenKeys);
  target.hiddenGroupIds.addAll(source.hiddenGroupIds);
  return target.encode();
}

/// B396 (#2): merge collect-group definitions and
/// assignments so group-hidden works stay hidden in
/// the target even when the settings category (which
/// carries collectGroupsJson wholesale) was not
/// chosen. Target group definitions win on id clash;
/// assignments union. Pure — unit-tested.
String profileCopyMergeCollectGroups({
  required String sourceGroupsJson,
  required String targetGroupsJson,
}) {
  final source = CollectGroupsState.decode(sourceGroupsJson);
  final target = CollectGroupsState.decode(targetGroupsJson);
  final known = {for (final g in target.groups) g.id};
  for (final group in source.groups) {
    if (known.add(group.id)) target.groups.add(group);
  }
  for (final entry in source.groupOf.entries) {
    final mine = target.groupOf.putIfAbsent(entry.key, () => []);
    for (final id in entry.value) {
      if (!mine.contains(id)) mine.add(id);
    }
  }
  for (final entry in source.tagsOf.entries) {
    target.tagsOf.putIfAbsent(entry.key, () => entry.value);
  }
  return target.encode();
}

/// One undo step: restore [key] in [box] to its prior
/// state (delete when it did not exist before).
class _Undo {
  const _Undo(this.box, this.key, this.existed, this.prior);
  final Box<dynamic> box;
  final Object key;
  final bool existed;
  final Object? prior;
}

abstract final class ProfileCopy {
  static bool _copying = false;

  /// Opens [base] for [profileId] with the same value
  /// type the app opens it with, so an already-open
  /// active-profile box is reused instead of clashing.
  /// Boxes this call opened are recorded in [openedHere]
  /// (by box name) so the caller can close exactly
  /// those — never a box the app already had open.
  static Future<Box<dynamic>> _open(
    String base,
    String profileId,
    Map<String, Box<dynamic>> openedHere,
  ) async {
    final name = ProfileRegistry.boxName(base, profileId);
    final alreadyOpen = Hive.isBoxOpen(name);
    final Box<dynamic> box;
    switch (base) {
      case 'collectibles':
        box = await Hive.openBox<CollectedBangumi>(name);
      case 'favorites':
        box = await Hive.openBox<BangumiItem>(name);
      case 'histories':
        box = await Hive.openBox<History>(name);
      case 'searchHistory':
        box = await Hive.openBox<SearchHistory>(name);
      case 'downloads':
        box = await Hive.openBox<DownloadRecord>(name);
      case 'collectchanges':
        box = await Hive.openBox<CollectedBangumiChange>(name);
      case 'shieldList':
      case 'moyuan_store':
        box = await Hive.openBox<String>(name);
      default:
        if (base.startsWith('liuguang_')) {
          box = await Hive.openBox<String>(name);
        } else {
          box = await Hive.openBox<dynamic>(name);
        }
    }
    if (!alreadyOpen) openedHere[name] = box;
    return box;
  }

  static Future<void> _closeOpened(
    Map<String, Box<dynamic>> openedHere,
  ) async {
    for (final box in openedHere.values) {
      try {
        if (box.isOpen) await box.close();
      } catch (_) {
        // Best effort: a close failure must not mask the
        // copy result or stop the remaining closes.
      }
    }
    openedHere.clear();
  }

  /// `liuguang_<table>` box bases that exist on disk for
  /// [profileId] (the engine creates them lazily).
  /// Sensitive tables (downloads, sync, settings-like)
  /// never copy — see [isSensitiveCopyTable].
  static Future<List<String>> _filmTables(String profileId) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final hiveDir = Directory('${dir.path}/hive');
      if (!await hiveDir.exists()) return const [];
      final suffix = profileId == AppProfiles.defaultId
          ? ''
          : '_$profileId';
      final bases = <String>[];
      await for (final entity in hiveDir.list()) {
        if (entity is! File) continue;
        var name = entity.path.split('/').last;
        if (!name.endsWith('.hive')) continue;
        name = name.substring(0, name.length - '.hive'.length);
        if (suffix.isNotEmpty) {
          if (!name.endsWith(suffix)) continue;
          name = name.substring(0, name.length - suffix.length);
        } else if (RegExp(r'_p\d+$').hasMatch(name)) {
          continue;
        }
        if (name.startsWith('liuguang_') &&
            !isSensitiveCopyTable(name)) {
          bases.add(name);
        }
      }
      return bases;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> _basesFor(
    ProfileCopyCategory category,
    String sourceId,
  ) async {
    final bases = [...?profileCopyBoxes[category]];
    if (category == ProfileCopyCategory.film) {
      bases.addAll(await _filmTables(sourceId));
    }
    return bases;
  }

  /// Entries of one source box that may copy, after the
  /// per-box vetoes: settings whitelist, engine-store
  /// sensitive entry keys, download isolation (and
  /// never overwriting a download record the target
  /// already owns). [target] is null for preview, where
  /// the existing-record skip cannot be known yet.
  static Map<Object, Object?> _planBox(
    String base,
    Box<dynamic> source, {
    Box<dynamic>? target,
    String isolatedRoot = '',
  }) {
    final raw = <Object, Object?>{
      for (final key in source.keys) key as Object: source.get(key)
    };
    if (base == 'setting') {
      return profileCopyMerge(raw, skipSensitive: true);
    }
    if (base == 'downloads') {
      return {
        for (final entry in raw.entries)
          if (entry.value is DownloadRecord &&
              !(target?.containsKey(entry.key) ?? false))
            entry.key: profileCopyIsolateDownload(
              entry.value as DownloadRecord,
              isolatedRoot: isolatedRoot,
            ),
      };
    }
    if (base == 'moyuan_store' || base.startsWith('liuguang_')) {
      // Engine stores keyed by the engine: an entry
      // whose key names a credential / cookie / session
      // never travels, whatever its value holds.
      return {
        for (final entry in raw.entries)
          if (!isSensitiveSettingKey('${entry.key}'))
            entry.key: entry.value,
      };
    }
    return raw;
  }

  /// Entry counts per category in the source profile,
  /// for the confirmation dialog. Counts match what a
  /// copy would write (settings whitelist, sensitive
  /// engine entries/tables excluded), except download
  /// records the target already owns are skipped at
  /// copy time and cannot be known here.
  static Future<Map<ProfileCopyCategory, int>> preview({
    required String sourceId,
    required Set<ProfileCopyCategory> categories,
  }) async {
    final openedHere = <String, Box<dynamic>>{};
    try {
      final counts = <ProfileCopyCategory, int>{};
      for (final category in categories) {
        var total = 0;
        for (final base in await _basesFor(category, sourceId)) {
          final box = await _open(base, sourceId, openedHere);
          total += _planBox(base, box).length;
        }
        counts[category] = total;
      }
      return counts;
    } finally {
      await _closeOpened(openedHere);
    }
  }

  /// Copies [categories] from [sourceId] into
  /// [targetId]. Returns copied entry counts per
  /// category. Source data is never deleted. On any
  /// failure every target write is rolled back and
  /// every box this copy opened is closed before the
  /// error propagates.
  static Future<Map<ProfileCopyCategory, int>> copy({
    required String sourceId,
    required String targetId,
    required Set<ProfileCopyCategory> categories,
  }) async {
    if (sourceId == targetId) return const {};
    if (_copying) {
      throw StateError('profile copy already in progress');
    }
    _copying = true;
    final openedHere = <String, Box<dynamic>>{};
    final undo = <_Undo>[];
    final journaled = <(Box<dynamic>, Object)>{};
    Future<void> write(
      Box<dynamic> box,
      Object key,
      Object? value,
    ) async {
      if (journaled.add((box, key))) {
        undo.add(
          _Undo(box, key, box.containsKey(key), box.get(key)),
        );
      }
      await box.put(key, value);
    }

    try {
      final support = await getApplicationSupportDirectory();
      final safeTarget = targetId.replaceAll(
        RegExp(r'[^A-Za-z0-9_-]'),
        '_',
      );
      final isolatedRoot =
          '${support.path}/downloads/.profilecopy_$safeTarget';
      final counts = <ProfileCopyCategory, int>{};
      for (final category in categories) {
        var total = 0;
        for (final base in await _basesFor(category, sourceId)) {
          final source = await _open(base, sourceId, openedHere);
          final target = await _open(base, targetId, openedHere);
          final merge = _planBox(
            base,
            source,
            target: target,
            isolatedRoot: isolatedRoot,
          );
          // Per-entry put: the boxes are typed
          // (Box<CollectedBangumi> etc.) behind
          // Box<dynamic>, and a Map<Object, Object?>
          // putAll would fail their runtime type check.
          for (final entry in merge.entries) {
            await write(target, entry.key, entry.value);
          }
          total += merge.length;
        }
        counts[category] = total;
      }
      await _copyHiddenMarkers(
        sourceId: sourceId,
        targetId: targetId,
        openedHere: openedHere,
        write: write,
      );
      return counts;
    } catch (_) {
      // B396 (#12): roll back in reverse write order,
      // best effort per entry, then rethrow the
      // original failure. Boxes stay open until the
      // rollback is done; the finally closes them.
      for (final step in undo.reversed) {
        try {
          if (step.existed) {
            await step.box.put(step.key, step.prior);
          } else {
            await step.box.delete(step.key);
          }
        } catch (_) {
          // Keep rolling back the rest.
        }
      }
      rethrow;
    } finally {
      await _closeOpened(openedHere);
      _copying = false;
    }
  }

  /// B396 (#2): carry the source profile's hidden
  /// markers (and the group definitions they refer to)
  /// into the target setting box, whatever categories
  /// were chosen — a copied hidden work must stay
  /// hidden. Journaled through [write], so a failure
  /// here rolls the whole copy back too.
  static Future<void> _copyHiddenMarkers({
    required String sourceId,
    required String targetId,
    required Map<String, Box<dynamic>> openedHere,
    required Future<void> Function(
      Box<dynamic> box,
      Object key,
      Object? value,
    )
    write,
  }) async {
    final source = await _open('setting', sourceId, openedHere);
    final target = await _open('setting', targetId, openedHere);
    String stringOf(Box<dynamic> box, String key) {
      final value = box.get(key);
      return value is String ? value : '';
    }

    final mergedPrivacy = profileCopyMergeHiddenMarkers(
      sourcePrivacyJson: stringOf(source, 'privacySpaceJson'),
      targetPrivacyJson: stringOf(target, 'privacySpaceJson'),
    );
    if (mergedPrivacy == null) return;
    final sourceState = PrivacySpaceState.decode(
      stringOf(source, 'privacySpaceJson'),
    );
    if (sourceState.hiddenGroupIds.isNotEmpty) {
      await write(
        target,
        'collectGroupsJson',
        profileCopyMergeCollectGroups(
          sourceGroupsJson: stringOf(source, 'collectGroupsJson'),
          targetGroupsJson: stringOf(target, 'collectGroupsJson'),
        ),
      );
    }
    await write(target, 'privacySpaceJson', mergedPrivacy);
    if (targetId == AppProfiles.activeId) {
      // The merged markers are already in the active
      // setting box; re-save through PrivacySpace so
      // its revision bumps and built lists re-filter
      // at once instead of showing the copied works.
      await PrivacySpace.save(
        PrivacySpaceState.decode(mergedPrivacy),
      );
    }
  }
}
