import 'dart:convert';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 305 (#19): customizable player gestures.
///
/// The stored map is empty until the user changes
/// something in settings; while empty the player keeps
/// the exact legacy behavior (the 双击动作 setting,
/// long-press speed boost, left-brightness /
/// right-volume vertical drags). The settings page
/// shows the effective defaults derived from that
/// legacy setting, and the first change persists the
/// whole map — from then on the map alone decides.
///
/// One gesture holds exactly one action by construction
/// (a map); [PlayerGestureMap.conflicts] additionally
/// flags the one real clash the UI must prevent: both
/// vertical zones driving the same adjustment.
enum PlayerGesture {
  doubleTapLeft('doubleTapLeft'),
  doubleTapCenter('doubleTapCenter'),
  doubleTapRight('doubleTapRight'),
  longPress('longPress'),
  verticalLeft('verticalLeft'),
  verticalRight('verticalRight'),

  /// B389: fast horizontal swipes (finger moves left /
  /// right). Default none — the ordinary horizontal
  /// drag stays a seek drag; see PlayerGestureDetector
  /// for the fast-swipe threshold and its degradation.
  horizontalSwipeLeft('horizontalSwipeLeft'),
  horizontalSwipeRight('horizontalSwipeRight'),
  twoFingerTap('twoFingerTap');

  const PlayerGesture(this.id);
  final String id;

  static PlayerGesture? fromId(String id) {
    for (final gesture in values) {
      if (gesture.id == id) return gesture;
    }
    return null;
  }

  bool get isVertical =>
      this == PlayerGesture.verticalLeft || this == PlayerGesture.verticalRight;
}

enum PlayerGestureAction {
  none('none'),
  playPause('playPause'),
  seekBack('seekBack'),
  seekForward('seekForward'),
  speedBoost('speedBoost'),
  speedCycle('speedCycle'),
  brightness('brightness'),
  volume('volume'),
  screenshot('screenshot'),
  lock('lock'),
  nextEpisode('nextEpisode'),
  prevEpisode('prevEpisode'),
  danmakuToggle('danmakuToggle'),
  fullscreen('fullscreen');

  const PlayerGestureAction(this.id);
  final String id;

  static PlayerGestureAction? fromId(String id) {
    for (final action in values) {
      if (action.id == id) return action;
    }
    return null;
  }
}

/// Actions offered per gesture in settings. Vertical
/// drags are continuous adjustments, so only
/// brightness / volume / none make sense there;
/// speedBoost is a hold, so only long-press offers it.
List<PlayerGestureAction> gestureActionsFor(PlayerGesture gesture) {
  if (gesture.isVertical) {
    return const [
      PlayerGestureAction.brightness,
      PlayerGestureAction.volume,
      PlayerGestureAction.none,
    ];
  }
  return [
    PlayerGestureAction.none,
    PlayerGestureAction.playPause,
    PlayerGestureAction.seekBack,
    PlayerGestureAction.seekForward,
    if (gesture == PlayerGesture.longPress) PlayerGestureAction.speedBoost,
    PlayerGestureAction.speedCycle,
    PlayerGestureAction.screenshot,
    PlayerGestureAction.lock,
    PlayerGestureAction.nextEpisode,
    PlayerGestureAction.prevEpisode,
    PlayerGestureAction.danmakuToggle,
    PlayerGestureAction.fullscreen,
  ];
}

class PlayerGestureMap {
  final Map<PlayerGesture, PlayerGestureAction> actions;

  const PlayerGestureMap(this.actions);

  PlayerGestureAction actionFor(PlayerGesture gesture) =>
      actions[gesture] ?? PlayerGestureAction.none;

  PlayerGestureMap withAction(
    PlayerGesture gesture,
    PlayerGestureAction action,
  ) => PlayerGestureMap({...actions, gesture: action});

  /// The effective defaults for the legacy 双击动作
  /// setting ('toggle' / 'seek' / 'fullscreen'), matching
  /// what the player did before this batch.
  static PlayerGestureMap defaultsForLegacy(String doubleTapAction) {
    final (left, center, right) = switch (doubleTapAction) {
      'seek' => (
        PlayerGestureAction.seekBack,
        PlayerGestureAction.playPause,
        PlayerGestureAction.seekForward,
      ),
      'fullscreen' => (
        PlayerGestureAction.fullscreen,
        PlayerGestureAction.fullscreen,
        PlayerGestureAction.fullscreen,
      ),
      _ => (
        PlayerGestureAction.playPause,
        PlayerGestureAction.playPause,
        PlayerGestureAction.playPause,
      ),
    };
    return PlayerGestureMap({
      PlayerGesture.doubleTapLeft: left,
      PlayerGesture.doubleTapCenter: center,
      PlayerGesture.doubleTapRight: right,
      PlayerGesture.longPress: PlayerGestureAction.speedBoost,
      PlayerGesture.verticalLeft: PlayerGestureAction.brightness,
      PlayerGesture.verticalRight: PlayerGestureAction.volume,
      // B389: unmapped by default, so the legacy
      // horizontal seek drag is untouched.
      PlayerGesture.horizontalSwipeLeft: PlayerGestureAction.none,
      PlayerGesture.horizontalSwipeRight: PlayerGestureAction.none,
      PlayerGesture.twoFingerTap: PlayerGestureAction.none,
    });
  }

  /// Human-readable conflict keys, empty when the map
  /// is usable. Both vertical zones on the same
  /// adjustment is the clash worth blocking; sharing an
  /// action across tap gestures is fine.
  List<String> conflicts() {
    final left = actionFor(PlayerGesture.verticalLeft);
    final right = actionFor(PlayerGesture.verticalRight);
    if (left != PlayerGestureAction.none && left == right) {
      return ['verticalDuplicate'];
    }
    return const [];
  }

  String encode() => jsonEncode({
    for (final entry in actions.entries) entry.key.id: entry.value.id,
  });

  /// Null for empty / corrupt / unknown-only payloads —
  /// the caller falls back to legacy behavior.
  static PlayerGestureMap? decode(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final actions = <PlayerGesture, PlayerGestureAction>{};
      for (final entry in decoded.entries) {
        final gesture = PlayerGesture.fromId('${entry.key}');
        final action = PlayerGestureAction.fromId('${entry.value}');
        if (gesture == null || action == null) continue;
        if (!gestureActionsFor(gesture).contains(action)) continue;
        actions[gesture] = action;
      }
      return actions.isEmpty ? null : PlayerGestureMap(actions);
    } catch (_) {
      return null;
    }
  }
}

abstract final class PlayerGestures {
  /// The user's map, or null while uncustomized
  /// (legacy behavior). Never throws.
  static PlayerGestureMap? customMap() => PlayerGestureMap.decode(
    readSettingOrDefault(SettingsKeys.playerGestureMapJson),
  );

  /// What settings should display: the custom map, or
  /// the defaults the legacy setting implies.
  static PlayerGestureMap effectiveMap() =>
      customMap() ??
      PlayerGestureMap.defaultsForLegacy(
        readSettingOrDefault(SettingsKeys.doubleTapAction),
      );

  static int get seekSeconds {
    final value = readSettingOrDefault(SettingsKeys.playerGestureSeekSeconds);
    return value > 0 ? value : 10;
  }

  static Future<void> save(PlayerGestureMap map) =>
      GStorage.putSetting(SettingsKeys.playerGestureMapJson, map.encode());

  /// Back to legacy behavior.
  static Future<void> reset() =>
      GStorage.putSetting(SettingsKeys.playerGestureMapJson, '');
}
