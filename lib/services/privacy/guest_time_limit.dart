import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B392 (#18): guest-mode time limit.
///
/// When a limit is set, entering guest mode stamps the
/// start time; once it expires the shell overlays a
/// PIN-gated exit screen (see GuestTimeLimitGate) —
/// guest mode cannot simply continue past the limit,
/// and leaving still needs the privacy-space PIN (or
/// the no-PIN warning path). Limit 0 = unlimited, the
/// default.
abstract final class GuestTimeLimit {
  static int get limitMinutes {
    try {
      return readSettingOrDefault(SettingsKeys.guestModeLimitMinutes);
    } catch (_) {
      return 0;
    }
  }

  static int get startedAtMs {
    try {
      return readSettingOrDefault(SettingsKeys.guestModeStartedAtMs);
    } catch (_) {
      return 0;
    }
  }

  /// Pure expiry decision, unit-tested. A missing start
  /// stamp never expires (the gate stamps it on sight).
  static bool isExpired({
    required int startedAtMs,
    required int nowMs,
    required int limitMinutes,
  }) {
    if (limitMinutes <= 0 || startedAtMs <= 0) return false;
    return nowMs - startedAtMs >= limitMinutes * 60 * 1000;
  }

  /// Whole minutes left, or null when unlimited.
  static int? remainingMinutes({
    required int startedAtMs,
    required int nowMs,
    required int limitMinutes,
  }) {
    if (limitMinutes <= 0) return null;
    if (startedAtMs <= 0) return limitMinutes;
    final leftMs = startedAtMs + limitMinutes * 60 * 1000 - nowMs;
    return leftMs <= 0 ? 0 : (leftMs / 60000).ceil();
  }

  static bool get expiredNow => isExpired(
    startedAtMs: startedAtMs,
    nowMs: DateTime.now().millisecondsSinceEpoch,
    limitMinutes: limitMinutes,
  );

  /// Stamps the session start if guest mode is on and
  /// no stamp exists (cold start into guest mode, or a
  /// limit set after entering).
  static Future<void> stampIfMissing() async {
    if (startedAtMs > 0) return;
    try {
      await GStorage.putSetting(
        SettingsKeys.guestModeStartedAtMs,
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}
  }
}
