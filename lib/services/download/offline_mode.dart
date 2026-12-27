import 'package:flutter/foundation.dart';

import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/repositories/download_repository.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B363 (#58): offline mode master switch. When on,
/// zone favorite lists filter to works with downloaded
/// content and say so with a banner; the offline
/// library page lists everything already on device.
/// It never deletes or hides data permanently —
/// turning it off restores the full lists.
abstract final class OfflineMode {
  static final ValueNotifier<bool> revision = ValueNotifier(false);

  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.offlineModeEnabled);

  static Future<void> setEnabled(bool value) async {
    await GStorage.putSetting(SettingsKeys.offlineModeEnabled, value);
    revision.value = value;
  }

  /// Pure visibility rule shared by every zone list.
  static bool visible({required bool offline, required bool downloaded}) =>
      !offline || downloaded;

  /// Anime works with at least one completed episode.
  static Set<int> downloadedAnimeIds(IDownloadRepository repository) {
    try {
      return {
        for (final record in repository.getAllRecords())
          if (record.episodes.values.any(
            (e) => e.status == DownloadStatus.completed,
          ))
            record.bangumiId,
      };
    } catch (_) {
      return const {};
    }
  }
}
