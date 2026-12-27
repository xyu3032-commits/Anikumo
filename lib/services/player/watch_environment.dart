import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'focus_mode.dart';
import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B357 (#33): watch-environment presets — one tap applies
/// brightness, volume, danmaku density (area + opacity),
/// playback speed and focus mode as a set. Three built-ins
/// （影院/通勤/睡前） plus user-saved customs.
///
/// The service owns the persisted half (danmaku + focus +
/// active id); brightness/volume/speed are returned as an
/// [WatchEnvPlan] for the player surface to apply through
/// its own controllers, so no zone reaches into another.
class WatchEnvPreset {
  const WatchEnvPreset({
    required this.id,
    required this.name,
    required this.brightness,
    required this.volume,
    required this.danmakuArea,
    required this.danmakuOpacity,
    required this.speed,
    required this.focus,
    this.builtin = false,
  });

  final String id;

  /// Built-ins carry their Chinese source string (i18n key);
  /// customs carry the user's own name verbatim.
  final String name;

  /// 0..1 application brightness.
  final double brightness;

  /// 0..100 player volume.
  final double volume;

  /// Danmaku density: screen fraction + opacity.
  final double danmakuArea;
  final double danmakuOpacity;

  /// Playback speed multiplier.
  final double speed;

  /// Whether focus mode turns on with the preset.
  final bool focus;
  final bool builtin;

  WatchEnvPreset clamped() => WatchEnvPreset(
    id: id,
    name: name,
    brightness: brightness.clamp(0.05, 1.0).toDouble(),
    volume: volume.clamp(0, 100).toDouble(),
    danmakuArea: danmakuArea.clamp(0.1, 1.0).toDouble(),
    danmakuOpacity: danmakuOpacity.clamp(0.1, 1.0).toDouble(),
    speed: speed.clamp(0.25, 3.0).toDouble(),
    focus: focus,
    builtin: builtin,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'brightness': brightness,
    'volume': volume,
    'danmakuArea': danmakuArea,
    'danmakuOpacity': danmakuOpacity,
    'speed': speed,
    'focus': focus,
  };

  static WatchEnvPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      return null;
    }
    double num_(String key, double fallback) {
      final v = raw[key];
      return v is num ? v.toDouble() : fallback;
    }

    return WatchEnvPreset(
      id: id,
      name: name,
      brightness: num_('brightness', 0.7),
      volume: num_('volume', 60),
      danmakuArea: num_('danmakuArea', 0.5),
      danmakuOpacity: num_('danmakuOpacity', 0.8),
      speed: num_('speed', 1.0),
      focus: raw['focus'] == true,
    ).clamped();
  }
}

/// What the player surface must apply itself.
typedef WatchEnvPlan = ({double brightness, double volume, double speed});

abstract final class WatchEnvironment {
  static const List<WatchEnvPreset> builtins = [
    WatchEnvPreset(
      id: 'cinema',
      name: '影院',
      brightness: 0.85,
      volume: 85,
      danmakuArea: 0.35,
      danmakuOpacity: 0.6,
      speed: 1.0,
      focus: true,
      builtin: true,
    ),
    WatchEnvPreset(
      id: 'commute',
      name: '通勤',
      brightness: 1.0,
      volume: 70,
      danmakuArea: 0.6,
      danmakuOpacity: 0.9,
      speed: 1.25,
      focus: false,
      builtin: true,
    ),
    WatchEnvPreset(
      id: 'bedtime',
      name: '睡前',
      brightness: 0.25,
      volume: 35,
      danmakuArea: 0.3,
      danmakuOpacity: 0.5,
      speed: 1.0,
      focus: true,
      builtin: true,
    ),
  ];

  static const int maxCustoms = 12;

  /// B367 (#1): bumped after every [apply] so the player
  /// surface already on screen re-reads the persisted danmaku
  /// density (area + opacity) immediately instead of only at
  /// player init. Focus changes ride FocusMode.stateNotifier.
  static final ValueNotifier<int> appliedRevision = ValueNotifier<int>(0);

  static List<WatchEnvPreset> decodeCustoms(String raw) {
    if (raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final seen = <String>{};
      final out = <WatchEnvPreset>[];
      for (final entry in decoded) {
        final preset = WatchEnvPreset.fromJson(entry);
        if (preset == null || !seen.add(preset.id)) continue;
        if (builtins.any((b) => b.id == preset.id)) continue;
        out.add(preset);
        if (out.length >= maxCustoms) break;
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static String encodeCustoms(List<WatchEnvPreset> presets) => jsonEncode([
    for (final p in presets.take(maxCustoms)) p.clamped().toJson(),
  ]);

  static List<WatchEnvPreset> customs() =>
      decodeCustoms(readSettingOrDefault(SettingsKeys.watchEnvCustomJson));

  static List<WatchEnvPreset> all() => [...builtins, ...customs()];

  static String activeId() =>
      readSettingOrDefault(SettingsKeys.watchEnvActiveId);

  /// Persist [preset] as a custom (same id replaces).
  static Future<void> saveCustom(WatchEnvPreset preset) async {
    final next = [
      preset.clamped(),
      ...customs().where((p) => p.id != preset.id),
    ];
    await GStorage.putSetting(
      SettingsKeys.watchEnvCustomJson,
      encodeCustoms(next),
    );
  }

  static Future<void> deleteCustom(String id) async {
    await GStorage.putSetting(
      SettingsKeys.watchEnvCustomJson,
      encodeCustoms(customs().where((p) => p.id != id).toList()),
    );
    if (activeId() == id) {
      await GStorage.putSetting(SettingsKeys.watchEnvActiveId, '');
    }
  }

  /// Apply the persisted half and return the surface plan.
  static Future<WatchEnvPlan> apply(WatchEnvPreset preset) async {
    final p = preset.clamped();
    await GStorage.putSetting(SettingsKeys.danmakuArea, p.danmakuArea);
    await GStorage.putSetting(SettingsKeys.danmakuOpacity, p.danmakuOpacity);
    await FocusMode.setEnabled(p.focus);
    await GStorage.putSetting(SettingsKeys.watchEnvActiveId, p.id);
    // Notify after the persisted writes so listeners re-read
    // the new values, not the old ones.
    appliedRevision.value++;
    return (brightness: p.brightness, volume: p.volume, speed: p.speed);
  }
}
