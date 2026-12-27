import 'package:flutter/foundation.dart';

import '../storage/safe_settings.dart';
import 'focus_stats.dart';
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

/// B349 (#1): danmaku initial state for a playback session.
/// Focus mode wins over the danmaku-by-default preference in
/// every zone (anime and film share the player page), so an
/// episode switch or a fresh player cannot resurrect danmaku
/// while focus is on.
bool danmakuEnabledForSession({
  required FocusModeState focus,
  required bool defaultEnabled,
}) => focus.hidesDanmaku ? false : defaultEnabled;

/// B349 (#1): what a zone's player surface must hide while
/// focus is on. Film sessions have no Bangumi comments but
/// still carry danmaku, a reviews tab and recommendation
/// entries, so the policy is identical across zones.
({bool danmaku, bool comments, bool recommendations, bool popups})
focusHidePolicy(FocusModeState focus) => (
  danmaku: focus.hidesDanmaku,
  comments: focus.hidesComments,
  recommendations: focus.hidesRecommendations,
  popups: focus.suppressesPopups,
);

/// B367 (#1): pure transition plan for [FocusMode.setEnabled].
/// [bookMs] is the finished session length to record into the
/// focus stats ledger before [next] takes over (null = nothing
/// to book). Re-applying the current state is a no-op: turning
/// focus on while it is already on must not reset the goal
/// clock or drop the running session's elapsed time (watch-env
/// presets call setEnabled on every apply).
({FocusModeState next, int? bookMs}) focusTransitionFor({
  required FocusModeState current,
  required bool enabled,
  required int nowMs,
}) {
  if (enabled == current.enabled) {
    // Already in the requested state. A stale start stamp on a
    // disabled state (interrupted save) is still booked before
    // it can be overwritten, then cleared.
    if (!enabled && current.startedAtMs > 0) {
      return (
        next: current.copyWith(startedAtMs: 0),
        bookMs: nowMs - current.startedAtMs,
      );
    }
    return (next: current, bookMs: null);
  }
  if (!enabled) {
    // On -> off: book the finished session, clear the clock.
    return (
      next: current.copyWith(enabled: false, startedAtMs: 0),
      bookMs: current.startedAtMs > 0 ? nowMs - current.startedAtMs : null,
    );
  }
  // Off -> on: book any stale leftover session first so its
  // time is not lost when the clock restarts.
  return (
    next: current.copyWith(enabled: true, startedAtMs: nowMs),
    bookMs: current.startedAtMs > 0 ? nowMs - current.startedAtMs : null,
  );
}

abstract final class FocusMode {
  /// Live mirror for popup suppression outside the player page.
  static final ValueNotifier<bool> activeNotifier = ValueNotifier<bool>(false);

  /// B367 (#1): full live state, so a player page already on
  /// screen can apply focus changes made elsewhere (watch-env
  /// preset, settings) without waiting for re-entry.
  static final ValueNotifier<FocusModeState> stateNotifier =
      ValueNotifier<FocusModeState>(const FocusModeState());

  static void _publish(FocusModeState state) {
    activeNotifier.value = state.active;
    final old = stateNotifier.value;
    if (old.enabled != state.enabled ||
        old.goalMinutes != state.goalMinutes ||
        old.startedAtMs != state.startedAtMs) {
      stateNotifier.value = state;
    }
  }

  static FocusModeState load() {
    final state = FocusModeState(
      enabled: readSettingOrDefault(SettingsKeys.focusModeEnabled),
      goalMinutes: readSettingOrDefault(SettingsKeys.focusModeGoalMinutes),
      startedAtMs: readSettingOrDefault(SettingsKeys.focusModeStartedAtMs),
    );
    _publish(state);
    return state;
  }

  static Future<void> save(FocusModeState state) async {
    _publish(state);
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
  /// B367 (#1): same-state calls are no-ops (the running clock
  /// is kept); real transitions book the finished session into
  /// the focus stats ledger first (B365 #68; sub-minute toggles
  /// are ignored inside bookFocusSession).
  static Future<FocusModeState> setEnabled(bool enabled, {int? nowMs}) async {
    final current = load();
    final endMs = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final plan = focusTransitionFor(
      current: current,
      enabled: enabled,
      nowMs: endMs,
    );
    if (plan.bookMs != null && plan.bookMs! > 0) {
      await FocusStatsStore.recordSession(
        endedAt: DateTime.fromMillisecondsSinceEpoch(endMs),
        duration: Duration(milliseconds: plan.bookMs!),
      );
    }
    if (plan.next.enabled != current.enabled ||
        plan.next.startedAtMs != current.startedAtMs) {
      await save(plan.next);
    }
    return plan.next;
  }

  static Future<FocusModeState> setGoalMinutes(int minutes) async {
    final next = load().copyWith(goalMinutes: minutes.clamp(0, 600));
    await save(next);
    return next;
  }
}
