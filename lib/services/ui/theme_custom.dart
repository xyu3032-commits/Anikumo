import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// B353 (#20): theme customization pack.
///
/// Accent color, dark mode, OLED, dynamic color and the
/// imported font already existed; this adds cover corner
/// radius, interface density and background tone, plus
/// JSON export/import of the whole pack and a contrast
/// guard so a custom pack can never make foreground text
/// unreadable on its own surfaces (immersive pages keep
/// their scoped palette untouched).
abstract final class ThemeCustom {
  static const defaultCoverRadius = 20.0;
  static const minCoverRadius = 0.0;
  static const maxCoverRadius = 32.0;

  /// Density levels -2 (roomy) .. 2 (compact).
  static const minDensity = -2;
  static const maxDensity = 2;

  static const backgroundTones = <String>['', 'deep', 'soft'];

  static double normalizeCoverRadius(double? raw) => (raw ?? defaultCoverRadius)
      .clamp(minCoverRadius, maxCoverRadius)
      .toDouble();

  static int normalizeDensity(int? raw) =>
      (raw ?? 0).clamp(minDensity, maxDensity).toInt();

  static String normalizeBackgroundTone(String? raw) =>
      backgroundTones.contains(raw) ? raw! : '';

  static VisualDensity visualDensityFor(int level) {
    final step = normalizeDensity(level) * 0.5;
    return VisualDensity(horizontal: step, vertical: step);
  }

  /// Scaffold background for [tone] over the scheme's
  /// surface; '' keeps the scheme/signature default.
  static Color? scaffoldFor(String tone, ColorScheme scheme) {
    return switch (normalizeBackgroundTone(tone)) {
      'deep' =>
        scheme.brightness == Brightness.dark
            ? const Color(0xFF0B0B10)
            : Color.alphaBlend(
                scheme.primary.withValues(alpha: 0.06),
                scheme.surface,
              ),
      'soft' => Color.alphaBlend(
        scheme.primary.withValues(alpha: 0.10),
        scheme.surface,
      ),
      _ => null,
    };
  }

  /// WCAG contrast ratio between two colors (1..21).
  static double contrastRatio(Color a, Color b) {
    double luminance(Color c) {
      double channel(double v) => v <= 0.03928
          ? v / 12.92
          : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * channel(c.r) +
          0.7152 * channel(c.g) +
          0.0722 * channel(c.b);
    }

    final la = luminance(a);
    final lb = luminance(b);
    final hi = math.max(la, lb);
    final lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }

  /// [foreground] if it reads on [background] at 4.5:1,
  /// else black or white — whichever reads better.
  static Color readableForeground(Color foreground, Color background) {
    if (contrastRatio(foreground, background) >= 4.5) return foreground;
    return contrastRatio(Colors.black, background) >=
            contrastRatio(Colors.white, background)
        ? Colors.black
        : Colors.white;
  }
}

/// One exportable theme pack. Every field is optional in
/// the JSON; import applies what is present and valid,
/// ignores the rest, and never throws on bad input.
class ThemePack {
  const ThemePack({
    this.color = 'default',
    this.mode = 'system',
    this.oled = false,
    this.dynamicColor = false,
    this.systemFont = false,
    this.coverRadius = ThemeCustom.defaultCoverRadius,
    this.density = 0,
    this.backgroundTone = '',
  });

  final String color;
  final String mode;
  final bool oled;
  final bool dynamicColor;
  final bool systemFont;
  final double coverRadius;
  final int density;
  final String backgroundTone;

  Map<String, Object> toJson() => {
    'app': 'anikumo',
    'kind': 'theme',
    'version': 1,
    'color': color,
    'mode': mode,
    'oled': oled,
    'dynamicColor': dynamicColor,
    'systemFont': systemFont,
    'coverRadius': coverRadius,
    'density': density,
    'backgroundTone': backgroundTone,
  };

  String encode() => jsonEncode(toJson());

  /// Parses an exported pack; null when the text is not
  /// a theme pack at all. Values are clamped/normalized.
  static ThemePack? tryParse(String raw) {
    dynamic data;
    try {
      data = jsonDecode(raw.trim());
    } catch (_) {
      return null;
    }
    if (data is! Map) return null;
    if (data['kind'] != null && data['kind'] != 'theme') return null;
    final color = data['color']?.toString() ?? 'default';
    final mode = data['mode']?.toString() ?? 'system';
    return ThemePack(
      color: color.isEmpty ? 'default' : color,
      mode: const {'system', 'light', 'dark'}.contains(mode) ? mode : 'system',
      oled: data['oled'] == true,
      dynamicColor: data['dynamicColor'] == true,
      systemFont: data['systemFont'] == true,
      coverRadius: ThemeCustom.normalizeCoverRadius(
        (data['coverRadius'] as num?)?.toDouble(),
      ),
      density: ThemeCustom.normalizeDensity((data['density'] as num?)?.toInt()),
      backgroundTone: ThemeCustom.normalizeBackgroundTone(
        data['backgroundTone']?.toString(),
      ),
    );
  }
}
