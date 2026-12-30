import '../i18n/app_strings.dart';
import '../logging/logger.dart';
import '../notifications/daily_digest.dart';
import '../notifications/notification_inbox.dart';
import '../privacy/guest_temp_favorites.dart';
import '../privacy/hidden_titles.dart';
import '../novel/tts_service.dart';
import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B384 (#23): car-mode voice broadcast of today's
/// updates. Reads the last 24 hours of update reminders
/// aloud through the system TTS channel so the driver
/// never has to look at the screen. Off by default;
/// entering car mode with the switch on speaks once,
/// and the car page also offers a manual replay tile.
/// No updates means a short spoken "nothing new" only
/// on manual replay — auto entry stays silent.
abstract final class CarVoiceBroadcast {
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.carVoiceBroadcastEnabled);

  static Future<void> setEnabled(bool value) =>
      GStorage.putSetting(SettingsKeys.carVoiceBroadcastEnabled, value);

  /// Pure speech text, unit-tested. [manual] controls
  /// whether an empty day is announced at all.
  static String speechText(
    List<NotificationInboxEntry> entries,
    DateTime now, {
    bool manual = false,
  }) {
    final updates = DailyDigest.todaysUpdates(entries, now);
    if (updates.isEmpty) {
      return manual ? S.t('今天暂无更新') : '';
    }
    final lines = [
      S.f('今日更新 {} 条', [updates.length]),
      for (final e in updates.take(6))
        e.body.isEmpty ? e.title : '${e.title}，${e.body}',
    ];
    if (updates.length > 6) {
      lines.add(S.f('等共 {} 条更新', [updates.length]));
    }
    return lines.join('。');
  }

  /// Speaks the summary. Returns false when there was
  /// nothing to say or TTS is unavailable (the caller
  /// shows a toast so the failure is not silent).
  static Future<bool> speak({bool manual = false}) async {
    // B387 (#6): guests never hear personal updates, and
    // locked-hidden works stay out of the broadcast.
    if (GuestTempFavorites.guestActive) return false;
    final text = speechText(
      visibleNotificationEntries(NotificationInbox.entries()),
      DateTime.now(),
      manual: manual,
    );
    if (text.isEmpty) return false;
    try {
      await TtsPlayer.instance.speakParagraphs([text]);
      return true;
    } catch (e) {
      AnikumoLogger().w('CarVoice: speak failed', error: e);
      return false;
    }
  }

  /// Auto entry hook for the car page.
  static Future<void> speakOnEnter() async {
    if (!enabled) return;
    await speak();
  }
}
