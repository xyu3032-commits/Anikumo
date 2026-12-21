import 'package:flutter/services.dart';

/// B310 #8 gamepad / TV remote mapping. Direction keys use
/// Flutter focus traversal (clear focus highlight comes from
/// the theme); buttons map to player actions. No gamepad =
/// no behaviour change.
enum GamepadAction {
  confirm,
  back,
  playPause,
  seekForward,
  seekBack,
  nextEpisode,
  prevEpisode,
  fullscreen,
  danmakuToggle,
}

GamepadAction? gamepadActionFor(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.gameButtonA ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter) {
    return GamepadAction.confirm;
  }
  if (key == LogicalKeyboardKey.gameButtonB ||
      key == LogicalKeyboardKey.goBack ||
      key == LogicalKeyboardKey.escape) {
    return GamepadAction.back;
  }
  if (key == LogicalKeyboardKey.gameButtonStart ||
      key == LogicalKeyboardKey.mediaPlayPause ||
      key == LogicalKeyboardKey.gameButtonY) {
    return GamepadAction.playPause;
  }
  if (key == LogicalKeyboardKey.gameButtonRight1 ||
      key == LogicalKeyboardKey.mediaFastForward) {
    return GamepadAction.seekForward;
  }
  if (key == LogicalKeyboardKey.gameButtonLeft1 ||
      key == LogicalKeyboardKey.mediaRewind) {
    return GamepadAction.seekBack;
  }
  if (key == LogicalKeyboardKey.gameButtonRight2 ||
      key == LogicalKeyboardKey.mediaTrackNext) {
    return GamepadAction.nextEpisode;
  }
  if (key == LogicalKeyboardKey.gameButtonLeft2 ||
      key == LogicalKeyboardKey.mediaTrackPrevious) {
    return GamepadAction.prevEpisode;
  }
  if (key == LogicalKeyboardKey.gameButtonX) {
    return GamepadAction.fullscreen;
  }
  if (key == LogicalKeyboardKey.gameButtonMode) {
    return GamepadAction.danmakuToggle;
  }
  return null;
}

bool isGamepadKey(LogicalKeyboardKey key) =>
    key.keyLabel.startsWith('Game Button') ||
    gamepadActionFor(key) != null &&
        key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.escape;

/// B310 #9 shortcut conflict check: a key label already bound
/// to another action (other than [exceptAction]) conflicts.
String? shortcutConflict(Map<String, List<String>> shortcuts,
    String exceptAction, String keyLabel) {
  for (final e in shortcuts.entries) {
    if (e.key == exceptAction) continue;
    if (e.value.contains(keyLabel)) return e.key;
  }
  return null;
}
