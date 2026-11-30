import 'package:flutter/material.dart';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 285 (#18): user-customizable subtitle style.
///
/// One settings value object feeds both render paths:
/// the media_kit [SubtitleViewConfiguration] (embedded
/// and external-file tracks alike — both are rendered
/// by the player's subtitle view) and the app's own
/// live-translation overlay line.
///
/// The defaults reproduce the pre-B285 hard-coded look
/// exactly (48px pink bold text, white outline shadows,
/// no background, 24dp padding), so installing the
/// feature changes nothing until the user opts in.
class SubtitleStyleSettings {
  final double fontScale;
  final String colorPreset;
  final bool outline;
  final String background;
  final double bottomPadding;

  const SubtitleStyleSettings({
    this.fontScale = 1.0,
    this.colorPreset = 'pink',
    this.outline = true,
    this.background = 'none',
    this.bottomPadding = 24,
  });

  /// The unscaled media_kit subtitle font size the
  /// player has always used.
  static const double baseFontSize = 48.0;

  /// Selectable font scales offered in settings.
  static const List<double> fontScaleOptions = [0.8, 1.0, 1.25, 1.5];

  /// Selectable bottom paddings (dp) offered in settings.
  static const List<double> bottomPaddingOptions = [12, 24, 48, 72];

  static SubtitleStyleSettings fromStorage() => SubtitleStyleSettings(
        fontScale: GStorage.getSetting(SettingsKeys.subtitleFontScale),
        colorPreset: GStorage.getSetting(SettingsKeys.subtitleColorPreset),
        outline: GStorage.getSetting(SettingsKeys.subtitleOutline),
        background: GStorage.getSetting(SettingsKeys.subtitleBackground),
        bottomPadding:
            GStorage.getSetting(SettingsKeys.subtitleBottomPadding),
      );

  /// Text color for a preset name; unknown names fall
  /// back to the default pink.
  static Color colorForPreset(String preset) {
    switch (preset) {
      case 'white':
        return Colors.white;
      case 'yellow':
        return const Color(0xFFFFE14D);
      case 'black':
        return Colors.black;
      case 'pink':
      default:
        return Colors.pink;
    }
  }

  Color get textColor => colorForPreset(colorPreset);

  /// The outline shadow color contrasts with the text:
  /// dark text gets a light outline and vice versa.
  /// Pink keeps the white outline of the pre-B285
  /// hard-coded style.
  Color get outlineColor {
    switch (colorPreset) {
      case 'black':
      case 'pink':
        return Colors.white;
      default:
        return Colors.black;
    }
  }

  double get fontSize => baseFontSize * fontScale;

  /// Highlight painted behind the glyphs; only the
  /// 'translucent' background paints one.
  Color get backgroundColor => background == 'translucent'
      ? Colors.black.withValues(alpha: 0.55)
      : Colors.transparent;

  /// Outline shadows in the four diagonal directions,
  /// matching the spread of the pre-B285 hard-coded
  /// style. Empty when the outline is switched off.
  List<Shadow> get shadows {
    if (!outline) return const [];
    final color = outlineColor.withValues(alpha: 0.9);
    return [
      Shadow(offset: const Offset(1.0, 1.0), blurRadius: 3.0, color: color),
      Shadow(offset: const Offset(-1.0, -1.0), blurRadius: 3.0, color: color),
      Shadow(offset: const Offset(1.0, -1.0), blurRadius: 3.0, color: color),
      Shadow(offset: const Offset(-1.0, 1.0), blurRadius: 3.0, color: color),
    ];
  }

  /// The text style handed to the player's subtitle
  /// view.
  TextStyle toTextStyle() => TextStyle(
        color: textColor,
        fontSize: fontSize,
        backgroundColor: backgroundColor,
        decoration: TextDecoration.none,
        fontWeight: FontWeight.bold,
        shadows: shadows,
      );

  /// Padding for the subtitle view: the historical
  /// 24dp on the sides/top, user-chosen at the bottom.
  EdgeInsets get viewPadding =>
      EdgeInsets.fromLTRB(24, 24, 24, bottomPadding);
}
