import 'package:anikumo/services/download/download_organizer.dart';
import 'package:anikumo/services/download/download_scheduler.dart';
import 'package:anikumo/services/network/metered_network_service.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 282 (#25): the Wi-Fi-only download gate.
///
/// Pure decision, shared by the anime download
/// manager, the manga download queue and the auto
/// sync (#24): when the user turned on 仅 Wi-Fi 下载
/// and the current network is metered (mobile data),
/// no NEW download or sync work may start. Work
/// already running is never interrupted — the gate is
/// only consulted at start points — and queued work
/// simply waits until the network turns unmetered.
abstract final class DownloadGate {
  static bool startAllowed({required bool wifiOnly, required bool metered}) =>
      !wifiOnly || !metered;

  /// Live decision from the current settings + the
  /// metered-network tracker's latest state. Batch 352
  /// (#14): also honors the night-only start window.
  static bool blockedNow() {
    try {
      // B382 (#14): outside the download window nothing
      // starts either (running work is paused by the
      // manager's window timer).
      if (GStorage.getSetting(SettingsKeys.downloadWindowPauseOutside) &&
          !inDownloadWindow(
            DateTime.now(),
            GStorage.getSetting(SettingsKeys.downloadWindowStartMinute),
            GStorage.getSetting(SettingsKeys.downloadWindowEndMinute),
          )) {
        return true;
      }
      return !DownloadScheduler.decide(
        wifiOnly: GStorage.getSetting(SettingsKeys.wifiOnlyDownloads),
        metered: MeteredNetworkService.isMetered,
        nightOnly: GStorage.getSetting(SettingsKeys.downloadNightOnly),
        window: NightWindow(
          startHour: GStorage.getSetting(SettingsKeys.downloadNightStartHour),
          endHour: GStorage.getSetting(SettingsKeys.downloadNightEndHour),
        ),
        now: DateTime.now(),
      ).allowed;
    } catch (_) {
      return !startAllowed(
        wifiOnly: GStorage.getSetting(SettingsKeys.wifiOnlyDownloads),
        metered: MeteredNetworkService.isMetered,
      );
    }
  }
}
