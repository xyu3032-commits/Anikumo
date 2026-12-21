import 'package:flutter/material.dart';

/// B320 #1: TV big-screen mode. Pure decisions live here so the
/// layout rules are unit-testable; the widgets just call them.
///
/// Enabling the mode:
///   * scales text up (on top of the user's textScaleFactor),
///   * adapts poster-wall columns to the available width
///     (wider screens get more columns),
///   * boosts the focus/highlight color so a remote or
///     gamepad focus ring is easy to see on a TV.
/// Direction-key traversal reuses Flutter's existing
/// FocusTraversalGroup + gamepad key map (no second system).

/// Extra text multiplier applied when big-screen mode is on.
const double kBigScreenTextMultiplier = 1.18;

/// Upper clamp for the combined text scale in big-screen mode.
const double kBigScreenMaxTextScale = 1.6;

/// Combined text scale: user's [base] scale times the big-screen
/// multiplier, clamped so huge system scales don't overflow cards.
double bigScreenTextScale(double base, {required bool enabled}) {
  final normalized = base.isFinite && base > 0 ? base : 1.0;
  if (!enabled) return normalized.clamp(0.8, 1.4);
  return (normalized * kBigScreenTextMultiplier)
      .clamp(0.8, kBigScreenMaxTextScale);
}

/// Adaptive poster-wall column count for a viewport [width].
///
/// When [enabled] is false the [fallback] count (the page's
/// existing breakpoint logic) is returned unchanged. When on,
/// columns track width at ~170dp per tile, clamped to 3..10,
/// so a 1080p TV gets more columns than a phone.
int bigScreenGridColumns(
  double width, {
  required bool enabled,
  int fallback = 3,
}) {
  if (!enabled) return fallback;
  if (!width.isFinite || width <= 0) return fallback;
  final columns = (width / 170).round();
  return columns.clamp(3, 10);
}

/// Minimum tile width used by the collect poster wall when
/// big-screen mode is on (slightly denser than the default 172).
double bigScreenMinTileWidth({required bool enabled}) =>
    enabled ? 136.0 : 172.0;

/// Boost the focus / highlight overlay on [theme] so keyboard,
/// D-pad and gamepad focus is clearly visible on a TV.
ThemeData applyBigScreenTheme(ThemeData theme, {required bool enabled}) {
  if (!enabled) return theme;
  final scheme = theme.colorScheme;
  final focus = scheme.primary.withValues(alpha: 0.42);
  return theme.copyWith(
    focusColor: focus,
    highlightColor: scheme.primary.withValues(alpha: 0.18),
    hoverColor: scheme.primary.withValues(alpha: 0.12),
    splashColor: scheme.primary.withValues(alpha: 0.22),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) return focus;
          if (states.contains(WidgetState.hovered)) {
            return scheme.primary.withValues(alpha: 0.12);
          }
          return null;
        }),
      ),
    ),
  );
}
