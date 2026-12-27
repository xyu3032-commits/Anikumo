import 'dart:io';

import 'package:flutter/services.dart';

import 'package:anikumo/services/storage/storage.dart';

/// B373 (#31): low-battery playback mode.
///
/// Battery level is read through the app's own Android
/// channel (BatteryManager sticky intent). Other
/// platforms have no reader wired, so [read] returns
/// null there and the settings copy says so instead of
/// pretending. Actions are individually configurable;
/// entering the low state applies them once, charging
/// (or rising above the threshold) restores.
class BatterySnapshot {
  const BatterySnapshot({required this.level, required this.charging});

  /// 0-100.
  final int level;
  final bool charging;
}

class LowBatteryConfig {
  const LowBatteryConfig({
    required this.enabled,
    required this.threshold,
    required this.dimBrightness,
    required this.disableDanmaku,
    required this.lowerQuality,
  });

  final bool enabled;
  final int threshold;
  final bool dimBrightness;
  final bool disableDanmaku;
  final bool lowerQuality;

  static LowBatteryConfig load() {
    bool readBool(SettingKey<bool> key, bool fallback) {
      try {
        return GStorage.getSetting(key);
      } catch (_) {
        return fallback;
      }
    }

    var threshold = 20;
    try {
      threshold = GStorage.getSetting(SettingsKeys.lowBatteryThreshold);
    } catch (_) {}
    return LowBatteryConfig(
      enabled: readBool(SettingsKeys.lowBatteryEnabled, false),
      threshold: threshold.clamp(5, 50),
      dimBrightness: readBool(SettingsKeys.lowBatteryDim, true),
      disableDanmaku: readBool(SettingsKeys.lowBatteryDanmaku, true),
      lowerQuality: readBool(SettingsKeys.lowBatteryQuality, true),
    );
  }
}

enum LowBatteryTransition { none, entered, exited }

/// Pure state decision, unit-tested: low means enabled,
/// not charging, level at or below the threshold. A
/// null snapshot (unsupported platform / read failure)
/// never changes state.
LowBatteryTransition lowBatteryTransition({
  required bool wasLow,
  required LowBatteryConfig config,
  required BatterySnapshot? snapshot,
}) {
  if (snapshot == null) return LowBatteryTransition.none;
  final isLow =
      config.enabled &&
      !snapshot.charging &&
      snapshot.level <= config.threshold;
  if (isLow && !wasLow) return LowBatteryTransition.entered;
  if (!isLow && wasLow) return LowBatteryTransition.exited;
  return LowBatteryTransition.none;
}

class LowBattery {
  static const _channel = MethodChannel('com.anikumo.app/battery');

  /// Only Android has a native reader; elsewhere the
  /// feature honestly reports unsupported.
  static bool get supported => Platform.isAndroid;

  static Future<BatterySnapshot?> read() async {
    if (!supported) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'getBattery',
      );
      if (result == null) return null;
      final level = (result['level'] as num?)?.round();
      if (level == null || level < 0 || level > 100) return null;
      return BatterySnapshot(
        level: level,
        charging: result['charging'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}
