import 'package:flutter/material.dart';

/// B353 (#18): manga page image enhancement.
///
/// Honest scope: there is no on-device super-resolution
/// model in the app, so this is an enhancement filter
/// (contrast / saturation / black-point lift) applied as
/// a color matrix over the decoded page — it makes old
/// scans look crisper, it does not invent detail. The
/// settings copy says exactly that. Cost is one GPU
/// color pass per page; strength is user-scaled and the
/// mode defaults off.
abstract final class MangaImageEnhance {
  /// (key, label) pairs for the settings dropdown.
  static const modes = <(String, String)>[
    ('', '关闭'),
    ('sharpen', '锐化观感'),
    ('denoise', '去噪柔和'),
    ('contrast', '对比增强'),
    ('combo', '综合增强'),
  ];

  static bool isValidMode(String mode) => modes.any((m) => m.$1 == mode);

  static String normalizeMode(String? raw) =>
      raw != null && isValidMode(raw) ? raw : '';

  /// Strength is stored 0..1; clamp defensively.
  static double normalizeStrength(double? raw) =>
      (raw ?? 0.5).clamp(0.0, 1.0).toDouble();

  /// The 4x5 color matrix for [mode] at [strength]
  /// (0..1). Pure. Null when off. Each mode is a
  /// contrast scale around mid-grey plus a saturation
  /// scale and a small brightness/black-point offset:
  /// - sharpen: contrast + saturation up (edge pop)
  /// - denoise: contrast slightly down, saturation
  ///   down, blacks lifted (softens scan noise)
  /// - contrast: contrast up only
  /// - combo: contrast + saturation + black lift
  static List<double>? matrixFor(String mode, double strength) {
    final s = normalizeStrength(strength);
    final (contrast, saturation, lift) = switch (normalizeMode(mode)) {
      'sharpen' => (1 + 0.35 * s, 1 + 0.25 * s, 0.0),
      'denoise' => (1 - 0.12 * s, 1 - 0.20 * s, 14.0 * s),
      'contrast' => (1 + 0.45 * s, 1.0, 0.0),
      'combo' => (1 + 0.30 * s, 1 + 0.18 * s, 8.0 * s),
      _ => (1.0, 1.0, 0.0),
    };
    if (contrast == 1 && saturation == 1 && lift == 0) return null;
    // Saturation matrix (Rec. 601 luma weights).
    const lr = 0.299, lg = 0.587, lb = 0.114;
    final inv = 1 - saturation;
    final sr = inv * lr, sg = inv * lg, sb = inv * lb;
    // Contrast around 128 plus the black-point lift.
    final offset = 128 * (1 - contrast) + lift;
    double c(double v) => v * contrast;
    return <double>[
      c(sr + saturation),
      c(sg),
      c(sb),
      0,
      offset,
      c(sr),
      c(sg + saturation),
      c(sb),
      0,
      offset,
      c(sr),
      c(sg),
      c(sb + saturation),
      0,
      offset,
      0,
      0,
      0,
      1,
      0,
    ];
  }

  static ColorFilter? filterFor(String mode, double strength) {
    final matrix = matrixFor(mode, strength);
    return matrix == null ? null : ColorFilter.matrix(matrix);
  }
}
