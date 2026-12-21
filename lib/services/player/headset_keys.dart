import 'dart:convert';

import 'package:anikumo/services/player/player_gesture_map.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 314 (#30): Bluetooth / wired headset button
/// customization.
///
/// Headset hook presses arrive through audio_service's
/// `click()` (single press = play/pause toggle on most
/// systems; double/triple presses are reported by the
/// OS as next/previous on some ROMs and as repeated
/// hook clicks on others). The classifier below groups
/// hook clicks inside a short window into
/// single/double/triple, and a long gap-held press is
/// reported by the platform as [HeadsetPress.long] when
/// it surfaces at all — where the OS swallows it, the
/// mapping simply never fires and system behavior
/// stands. Everything is opt-in: with the toggle off
/// (the default) the handler keeps exact system
/// behavior.
enum HeadsetPress {
  single('single'),
  double('double'),
  triple('triple'),
  long('long');

  const HeadsetPress(this.id);
  final String id;

  static HeadsetPress? fromId(String id) {
    for (final press in values) {
      if (press.id == id) return press;
    }
    return null;
  }
}

/// Actions a headset press can run. A subset of the
/// gesture actions — continuous adjustments (brightness
/// / volume drags, hold-to-boost) make no sense here.
const List<PlayerGestureAction> headsetActions = [
  PlayerGestureAction.none,
  PlayerGestureAction.playPause,
  PlayerGestureAction.seekBack,
  PlayerGestureAction.seekForward,
  PlayerGestureAction.speedCycle,
  PlayerGestureAction.screenshot,
  PlayerGestureAction.nextEpisode,
  PlayerGestureAction.danmakuToggle,
  PlayerGestureAction.fullscreen,
];

class HeadsetKeyMap {
  const HeadsetKeyMap(this.actions);

  final Map<HeadsetPress, PlayerGestureAction> actions;

  /// System-like defaults: single toggles play, double
  /// goes next, triple goes previous (seekBack stands
  /// in for previous-episode in the shared action set —
  /// the player maps it to the previous episode when it
  /// comes from the headset), long toggles danmaku.
  static const HeadsetKeyMap defaults = HeadsetKeyMap({
    HeadsetPress.single: PlayerGestureAction.playPause,
    HeadsetPress.double: PlayerGestureAction.nextEpisode,
    HeadsetPress.triple: PlayerGestureAction.seekBack,
    HeadsetPress.long: PlayerGestureAction.danmakuToggle,
  });

  PlayerGestureAction actionFor(HeadsetPress press) =>
      actions[press] ?? defaults.actions[press]!;

  HeadsetKeyMap withAction(HeadsetPress press, PlayerGestureAction action) =>
      HeadsetKeyMap({...actions, press: action});

  String encode() =>
      jsonEncode({for (final e in actions.entries) e.key.id: e.value.id});

  /// Tolerant decode: unknown presses/actions drop out,
  /// missing presses fall back to [defaults].
  static HeadsetKeyMap decode(String raw) {
    if (raw.trim().isEmpty) return defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return defaults;
      final actions = <HeadsetPress, PlayerGestureAction>{};
      decoded.forEach((key, value) {
        final press = HeadsetPress.fromId(key.toString());
        final action = PlayerGestureAction.fromId(value.toString());
        if (press != null &&
            action != null &&
            headsetActions.contains(action)) {
          actions[press] = action;
        }
      });
      return HeadsetKeyMap(actions);
    } catch (_) {
      return defaults;
    }
  }
}

abstract final class HeadsetKeys {
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.headsetKeysEnabled);

  static HeadsetKeyMap load() =>
      HeadsetKeyMap.decode(readSettingOrDefault(SettingsKeys.headsetKeysJson));

  static Future<void> save(HeadsetKeyMap map) =>
      GStorage.putSetting(SettingsKeys.headsetKeysJson, map.encode());

  static Future<void> resetToSystem() async {
    await GStorage.putSetting(SettingsKeys.headsetKeysEnabled, false);
    await GStorage.putSetting(SettingsKeys.headsetKeysJson, '');
  }
}

/// Groups hook clicks into single/double/triple. Feed
/// click timestamps; [flush] returns the classified
/// press once the window has passed (or immediately at
/// triple, which cannot grow further).
class HeadsetClickClassifier {
  HeadsetClickClassifier({this.window = const Duration(milliseconds: 450)});

  final Duration window;
  final List<DateTime> _clicks = [];

  int get pendingCount => _clicks.length;

  /// Registers a click at [now]. Returns a press when
  /// this click completes a triple (fires immediately),
  /// otherwise null — call [flush] after the window.
  HeadsetPress? addClick(DateTime now) {
    if (_clicks.isNotEmpty && now.difference(_clicks.last) > window) {
      _clicks.clear();
    }
    _clicks.add(now);
    if (_clicks.length >= 3) {
      _clicks.clear();
      return HeadsetPress.triple;
    }
    return null;
  }

  /// Returns the pending press if the window elapsed
  /// since the last click, else null.
  HeadsetPress? flush(DateTime now) {
    if (_clicks.isEmpty) return null;
    if (now.difference(_clicks.last) < window) return null;
    final count = _clicks.length;
    _clicks.clear();
    return count >= 3
        ? HeadsetPress.triple
        : count == 2
        ? HeadsetPress.double
        : HeadsetPress.single;
  }

  void reset() => _clicks.clear();
}
