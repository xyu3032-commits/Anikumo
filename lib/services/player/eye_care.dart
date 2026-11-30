import 'package:flutter/material.dart';

/// Batch 285 (#13): player eye-care warm filter.
///
/// The filter is a warm translucent layer painted over
/// the video frame (under the danmaku canvas and the
/// control layer, so neither is tinted). [level] is the
/// persisted setting: 0 off, 1 weak, 2 medium, 3 strong.
abstract final class EyeCare {
  static const int maxLevel = 3;

  /// Warm amber tint laid over the picture.
  static const Color tintColor = Color(0xFFFF9A3C);

  /// Opacity of the tint for [level]; out-of-range
  /// levels clamp to the nearest valid one.
  static double opacityForLevel(int level) {
    switch (level.clamp(0, maxLevel)) {
      case 1:
        return 0.10;
      case 2:
        return 0.18;
      case 3:
        return 0.28;
      default:
        return 0.0;
    }
  }

  static bool isEnabled(int level) => opacityForLevel(level) > 0;
}
