import 'package:anikumo/services/storage/storage.dart';

/// B372 (#26): long-session rest reminder.
///
/// Continuous *playing* time accumulates in-session.
/// When the threshold is reached the reminder does not
/// interrupt mid-episode: it fires at the next pause or
/// episode end. If playback runs [maxDeferMinutes] past
/// the threshold without a break, it fires anyway (the
/// player shows a dialog the user can snooze/dismiss).
/// Snoozing re-arms after [snoozeMinutes] more playing;
/// taking a break resets the session counter.
enum RestDecision { none, remindNow }

class RestReminderLogic {
  RestReminderLogic({
    required this.thresholdMinutes,
    this.snoozeMinutes = 15,
    this.maxDeferMinutes = 30,
  });

  final int thresholdMinutes;
  final int snoozeMinutes;
  final int maxDeferMinutes;

  int _playingSeconds = 0;
  int _nextRemindAtSeconds = -1;
  bool _pending = false;

  int get playingMinutes => _playingSeconds ~/ 60;
  bool get pending => _pending;

  int get _thresholdSeconds => (_nextRemindAtSeconds >= 0
      ? _nextRemindAtSeconds
      : thresholdMinutes * 60);

  /// Feed one second of playback state. Returns
  /// [RestDecision.remindNow] exactly once per arming.
  RestDecision tick({
    required bool playing,
    required bool paused,
    required bool episodeEnded,
  }) {
    if (thresholdMinutes <= 0) return RestDecision.none;
    if (playing) _playingSeconds++;
    if (!_pending && _playingSeconds >= _thresholdSeconds) {
      _pending = true;
    }
    if (!_pending) return RestDecision.none;
    final overdue = _playingSeconds - _thresholdSeconds >= maxDeferMinutes * 60;
    if (paused || episodeEnded || overdue) {
      _pending = false;
      // Re-arm from here so ignoring the dialog does
      // not retrigger every tick.
      _nextRemindAtSeconds = _playingSeconds + snoozeMinutes * 60;
      return RestDecision.remindNow;
    }
    return RestDecision.none;
  }

  /// User took a break / dismissed for this session.
  void reset() {
    _playingSeconds = 0;
    _nextRemindAtSeconds = -1;
    _pending = false;
  }

  /// Explicit snooze from the dialog.
  void snooze() {
    _pending = false;
    _nextRemindAtSeconds = _playingSeconds + snoozeMinutes * 60;
  }
}

abstract final class RestReminder {
  static RestReminderLogic? _logic;

  static bool get enabled {
    try {
      return GStorage.getSetting(SettingsKeys.restReminderEnabled);
    } catch (_) {
      return true;
    }
  }

  static int get thresholdMinutes {
    try {
      return GStorage.getSetting(SettingsKeys.restReminderMinutes);
    } catch (_) {
      return 60;
    }
  }

  /// Session-wide logic; rebuilt when settings change.
  static RestReminderLogic logic() {
    final current = _logic;
    if (current == null || current.thresholdMinutes != thresholdMinutes) {
      _logic = RestReminderLogic(thresholdMinutes: thresholdMinutes);
    }
    return _logic!;
  }

  static void resetSession() => _logic?.reset();

  /// B375: the one entry every playback surface feeds
  /// once a second. Anime and film （影视区） playback
  /// share the same player page (film sessions arrive
  /// as external playback on it), so both accumulate
  /// into the same session here — switching zones does
  /// not reset the continuous-watching clock, and film
  /// playback is covered exactly like anime playback.
  /// Returns the decision plus the accumulated playing
  /// minutes for the dialog copy.
  static ({RestDecision decision, int playingMinutes}) tickPlayback({
    required bool playing,
    required bool episodeEnded,
  }) {
    if (!enabled) {
      return (decision: RestDecision.none, playingMinutes: 0);
    }
    final current = logic();
    final decision = current.tick(
      playing: playing,
      paused: !playing,
      episodeEnded: episodeEnded,
    );
    return (decision: decision, playingMinutes: current.playingMinutes);
  }
}
