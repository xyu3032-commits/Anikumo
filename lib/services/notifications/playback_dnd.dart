import 'package:flutter/foundation.dart';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B374 (#36): playback do-not-disturb.
///
/// While a video is actually playing, in-app toasts are
/// queued instead of popping over the picture; when
/// playback pauses or the player exits, the queue flushes
/// as one summary toast. Forced toasts (essential
/// feedback) always show. The inbox still records
/// everything as usual — only the pop-over is deferred.
abstract final class PlaybackDnd {
  /// Hard cap so a chatty background lane cannot grow the
  /// queue without bound during a long film.
  static const int maxQueued = 20;

  static bool _playing = false;
  static final List<String> _queue = [];

  /// Set by the player surface on play/pause transitions.
  /// Leaving playback (pause or dispose) flushes through
  /// [onFlush], wired by the dialog layer to avoid a
  /// service -> widget import cycle.
  static void Function(List<String> messages)? onFlush;

  static bool get playing => _playing;
  static int get queuedCount => _queue.length;

  static bool get enabled {
    try {
      return readSettingOrDefault(SettingsKeys.playbackDndEnabled);
    } catch (_) {
      return false;
    }
  }

  /// Pure decision, unit-tested. B375: a toast carrying
  /// an action (skip intro, undo, …) is never queued —
  /// by flush time the action would be meaningless, so
  /// queueing it silently swallows the user's chance
  /// to act.
  static bool shouldQueue({
    required bool enabled,
    required bool playing,
    required bool force,
    bool hasAction = false,
  }) => enabled && playing && !force && !hasAction;

  static bool get active =>
      shouldQueue(enabled: enabled, playing: _playing, force: false);

  /// Returns true when [message] was queued (caller must
  /// not show it now).
  static bool offer(
    String message, {
    bool force = false,
    bool hasAction = false,
  }) {
    if (!shouldQueue(
      enabled: enabled,
      playing: _playing,
      force: force,
      hasAction: hasAction,
    )) {
      return false;
    }
    if (_queue.length >= maxQueued) _queue.removeAt(0);
    _queue.add(message);
    return true;
  }

  static void setPlaying(bool playing) {
    if (_playing == playing) return;
    _playing = playing;
    if (!playing) flush();
  }

  /// Drains the queue into the summary callback. Safe to
  /// call when empty or when no callback is wired (the
  /// messages are then simply dropped, never replayed
  /// stale into a later session).
  static void flush() {
    if (_queue.isEmpty) return;
    final messages = List<String>.of(_queue);
    _queue.clear();
    onFlush?.call(messages);
  }

  @visibleForTesting
  static void resetForTest() {
    _playing = false;
    _queue.clear();
    onFlush = null;
  }
}
