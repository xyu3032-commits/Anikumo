import 'package:hive_ce/hive.dart';

import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/services/profile/app_profiles.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 312 (#15): family profile sharing.
///
/// Per-profile sync target: sync credentials already live
/// in the per-profile setting box (B306), but the remote
/// root was shared — two profiles on one WebDAV account
/// overwrote each other. The default profile keeps the
/// legacy `/anikumoSync` root (zero migration); other
/// profiles sync under `/anikumoSync-<profileId>`.
///
/// Family mirror: one profile can be designated the
/// family main profile. Other profiles may subscribe to
/// a read-only mirror of its collectibles — pulled from
/// the main profile's local box, never written back.
abstract final class ProfileSyncTarget {
  static String syncRoot(String profileId) =>
      profileId == AppProfiles.defaultId
          ? '/anikumoSync'
          : '/anikumoSync-$profileId';

  static String get activeRoot => syncRoot(AppProfiles.activeId);
}

abstract final class FamilySync {
  /// Profile id designated as family main ('' = none).
  /// Stored in the active profile's settings; each
  /// profile decides for itself whether it mirrors.
  static String get mainProfileId {
    try {
      return GStorage.getSetting(SettingsKeys.familyMainProfileId);
    } catch (_) {
      return '';
    }
  }

  static bool get mirrorEnabled {
    try {
      return GStorage.getSetting(SettingsKeys.familyMirrorEnabled);
    } catch (_) {
      return false;
    }
  }

  static Future<void> setMainProfile(String profileId) =>
      GStorage.putSetting(SettingsKeys.familyMainProfileId, profileId);

  static Future<void> setMirrorEnabled(bool enabled) =>
      GStorage.putSetting(SettingsKeys.familyMirrorEnabled, enabled);

  /// True when the active profile mirrors another one.
  static bool get mirroring =>
      mirrorEnabled &&
      mainProfileId.isNotEmpty &&
      mainProfileId != AppProfiles.activeId;

  /// Read-only mirror of the main profile's collectibles.
  /// Opens the main profile's box by its suffixed name;
  /// the box stays open for the process (Hive caches it)
  /// and nothing here ever writes to it.
  static Future<List<CollectedBangumi>> mirrorCollectibles() async {
    final mainId = mainProfileId;
    if (mainId.isEmpty || mainId == AppProfiles.activeId) return const [];
    try {
      final box = await Hive.openBox<CollectedBangumi>(
        ProfileRegistry.boxName('collectibles', mainId),
      );
      final items = box.values.toList()
        ..sort((a, b) => b.time.compareTo(a.time));
      return items;
    } catch (_) {
      return const [];
    }
  }
}
