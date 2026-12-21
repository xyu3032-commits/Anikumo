import 'package:flutter/foundation.dart';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B331 (#26): focus mode — while watching, hide danmaku,
/// comments and recommendation entries, suppress notification
/// toasts, and keep only playback controls. An optional goal
/// duration drives the end reminder. State is persisted so it
/// survives leaving and re-entering the player.
class FocusModeState {
  const FocusModeState({
    this.enabled = false,
    this.goalMinutes = 0,
    this.startedAtMs = 0,
  });

  final bool enabled;

  /// 0 = no goal, focus until manually turned off.
  final int goalMinutes;
  final int startedAtMs;

  bool get active => enabled;

  Duration elapsedAt(int nowMs) {
    // startedAtMs == 0 is a valid start instant; only a negative
    // value means unset (setEnabled always stamps a real time).
    if (!enabled || startedAtMs < 0 || nowMs <= startedAtMs) {
      return Duration.zero;
    }
    return Duration(milliseconds: nowMs - startedAtMs);
  }

  Duration? remainingAt(int nowMs) {
    if (!enabled || goalMinutes <= 0) return null;
    final left = Duration(minutes: goalMinutes) - elapsedAt(nowMs);
    return left.isNegative ? Duration.zero : left;
  }

  bool goalReachedAt(int nowMs) {
    final remaining = remainingAt(nowMs);
    return remaining != null && remaining == Duration.zero;
  }

  // What the player hides while focus mode is on.
  bool get hidesDanmaku => active;
  bool get hidesComments => active;
  bool get hidesRecommendations => active;
  bool get suppressesPopups => active;

  FocusModeState copyWith({
    bool? enabled,
    int? goalMinutes,
    int? startedAtMs,
  }) => FocusModeState(
    enabled: enabled ?? this.enabled,
    goalMinutes: goalMinutes ?? this.goalMinutes,
    startedAtMs: startedAtMs ?? this.startedAtMs,
  );
}

abstract final class FocusMode {
  /// Live mirror for popup suppression outside the player page.
  static final ValueNotifier<bool> activeNotifier = ValueNotifier<bool>(
    false,
  );

  static FocusModeState load() {
    final state = FocusModeState(
      enabled: readSettingOrDefault(SettingsKeys.focusModeEnabled),
      goalMinutes: readSettingOrDefault(SettingsKeys.focusModeGoalMinutes),
      startedAtMs: readSettingOrDefault(SettingsKeys.focusModeStartedAtMs),
    );
    activeNotifier.value = state.active;
    return state;
  }

  static Future<void> save(FocusModeState state) async {
    activeNotifier.value = state.active;
    await GStorage.putSetting(SettingsKeys.focusModeEnabled, state.enabled);
    await GStorage.putSetting(
      SettingsKeys.focusModeGoalMinutes,
      state.goalMinutes,
    );
    await GStorage.putSetting(
      SettingsKeys.focusModeStartedAtMs,
      state.startedAtMs,
    );
  }

  /// Turn on (starting the goal clock) or off (clearing it).
  static Future<FocusModeState> setEnabled(
    bool enabled, {
    int? nowMs,
  }) async {
    final current = load();
    final next = enabled
        ? current.copyWith(
            enabled: true,
            startedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
          )
        : current.copyWith(enabled: false, startedAtMs: 0);
    await save(next);
    return next;
  }

  static Future<FocusModeState> setGoalMinutes(int minutes) async {
    final next = load().copyWith(goalMinutes: minutes.clamp(0, 600));
    await save(next);
    return next;
  }
}
