import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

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
String? shortcutConflict(
  Map<String, List<String>> shortcuts,
  String exceptAction,
  String keyLabel,
) {
  for (final e in shortcuts.entries) {
    if (e.key == exceptAction) continue;
    if (e.value.contains(keyLabel)) return e.key;
  }
  return null;
}

/// B395 (#40): default button label per action, for
/// display in the remap section.
const Map<GamepadAction, String> defaultGamepadLabels = {
  GamepadAction.confirm: 'Game Button A',
  GamepadAction.back: 'Game Button B',
  GamepadAction.playPause: 'Game Button Start',
  GamepadAction.seekForward: 'Game Button Right 1',
  GamepadAction.seekBack: 'Game Button Left 1',
  GamepadAction.nextEpisode: 'Game Button Right 2',
  GamepadAction.prevEpisode: 'Game Button Left 2',
  GamepadAction.fullscreen: 'Game Button X',
  GamepadAction.danmakuToggle: 'Game Button Mode',
};

/// B395 (#40): custom gamepad bindings, key label ->
/// action name ('none' disables that button). Custom
/// bindings win over [gamepadActionFor] defaults.
abstract final class GamepadBindings {
  static Map<String, String> decode(String raw) {
    if (raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final valid = {for (final a in GamepadAction.values) a.name, 'none'};
      return {
        for (final e in decoded.entries)
          if (e.key.toString().trim().isNotEmpty &&
              valid.contains(e.value.toString()))
            e.key.toString().trim(): e.value.toString(),
      };
    } catch (_) {
      return const {};
    }
  }

  static String encode(Map<String, String> bindings) => jsonEncode(bindings);

  static Map<String, String> load() =>
      decode(readSettingOrDefault(SettingsKeys.gamepadBindingsJson));

  static Future<void> save(Map<String, String> bindings) =>
      GStorage.putSetting(SettingsKeys.gamepadBindingsJson, encode(bindings));

  /// Label currently bound to [action] in [bindings],
  /// or null when the default still applies.
  static String? labelFor(Map<String, String> bindings, GamepadAction action) {
    for (final e in bindings.entries) {
      if (e.value == action.name) return e.key;
    }
    return null;
  }

  /// B396 (#14): the label that actually triggers
  /// [action] right now — the custom label, else the
  /// default unless that default button was displaced
  /// ('none' or taken by another action), in which case
  /// the action is unbound and this returns null. The
  /// settings page displays exactly this, so what it
  /// shows is what [resolveGamepadAction] does.
  static String? effectiveLabel(
    Map<String, String> bindings,
    GamepadAction action,
  ) {
    final custom = labelFor(bindings, action);
    if (custom != null) return custom;
    final fallback = defaultGamepadLabels[action]!;
    return bindings.containsKey(fallback) ? null : fallback;
  }

  /// Returns a copy with [label] bound to [action].
  /// B396 (#14): the action's previous effective label
  /// (custom or default) is written as 'none' instead
  /// of removed — removing it let the built-in default
  /// resurrect, so the old button kept triggering the
  /// action while the settings page showed only the
  /// new one. Another action that held [label] loses
  /// it and falls back to its own default (or unbound,
  /// per [effectiveLabel]).
  static Map<String, String> rebind(
    Map<String, String> bindings,
    GamepadAction action,
    String label,
  ) {
    final previous = effectiveLabel(bindings, action);
    final next = {...bindings}..removeWhere((k, v) => v == action.name);
    if (previous != null && previous != label) {
      next[previous] = 'none';
    }
    next[label] = action.name;
    return next;
  }
}

/// B395 (#40): resolve a key through custom bindings
/// first, then the built-in defaults.
GamepadAction? resolveGamepadAction(
  LogicalKeyboardKey key,
  Map<String, String> bindings,
) {
  final label = key.keyLabel.isNotEmpty ? key.keyLabel : key.debugName ?? '';
  final custom = bindings[label];
  if (custom == 'none') return null;
  if (custom != null) {
    for (final action in GamepadAction.values) {
      if (action.name == custom) return action;
    }
  }
  return gamepadActionFor(key);
}
