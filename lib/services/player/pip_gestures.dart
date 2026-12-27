// B362 (#54): mini-window (in-app PiP) gesture decisions,
// split out of the overlay as pure logic so the zones and
// clamps are unit-testable. The overlay keeps rendering
// and HUD; this file only decides what a gesture means:
// double-tap left/right thirds seek, centre toggles play;
// a committed vertical side drag adjusts volume (right)
// or brightness (left); pinch scales the window.

enum PipDoubleTapOutcome { seekBackward, seekForward, togglePlay }

/// [fractionX] is the tap position across the window
/// (0 left edge, 1 right edge). When [seekEnabled] is off
/// every double tap toggles play (the pre-B362 default
/// behaviour, still selectable in the PiP sheet).
PipDoubleTapOutcome pipDoubleTapOutcome({
  required double fractionX,
  required bool seekEnabled,
}) {
  if (!seekEnabled) return PipDoubleTapOutcome.togglePlay;
  if (fractionX < 0.38) return PipDoubleTapOutcome.seekBackward;
  if (fractionX > 0.62) return PipDoubleTapOutcome.seekForward;
  return PipDoubleTapOutcome.togglePlay;
}

/// Accumulated seek label seconds after one more side
/// double tap; flipping direction restarts the count.
int pipSeekAccumulated({
  required int accumulated,
  required int direction,
  required int stepSeconds,
}) {
  final base = (accumulated != 0 && (accumulated > 0) != (direction > 0))
      ? 0
      : accumulated;
  return base + direction * stepSeconds;
}

/// Volume (0–100) after a vertical side drag of [dy]
/// logical pixels (up is negative and raises volume);
/// 240px spans the full range, matching the overlay HUD.
double pipVolumeAfterDrag({required double startVolume, required double dy}) =>
    (startVolume - dy / 240 * 100).clamp(0.0, 100.0);

/// Brightness (0.05–1) after the same drag on the left.
double pipBrightnessAfterDrag({
  required double startBrightness,
  required double dy,
}) => (startBrightness - dy / 240).clamp(0.05, 1.0);

/// Window scale after a pinch, clamped to the overlay's
/// 0.7–2.0 range; a non-positive gesture scale (a stray
/// one-finger update) keeps the starting scale.
double pipScaleAfterPinch({
  required double startScale,
  required double gestureScale,
}) {
  if (gestureScale <= 0) return startScale.clamp(0.7, 2.0);
  return (startScale * gestureScale).clamp(0.7, 2.0);
}

/// Which side a drag starting at [fractionX] of the
/// screen adjusts: left third brightness, right third
/// volume, middle neither (window move).
String? pipSideKindFor(double fractionX) {
  if (fractionX < 0.33) return 'brightness';
  if (fractionX > 0.67) return 'volume';
  return null;
}
