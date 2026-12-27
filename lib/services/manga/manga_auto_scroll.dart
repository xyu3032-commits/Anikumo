/// B323 (#8): pure auto-scroll timing + speed-tier helpers for
/// the continuous (webtoon) manga reader. Kept free of Flutter
/// imports so the mapping and tick stepping are unit-testable.
abstract final class MangaAutoScroll {
  static const int slowTier = 0;
  static const int mediumTier = 1;
  static const int fastTier = 2;
  static const int defaultTier = mediumTier;

  static const int slowSpeed = 80;
  static const int mediumSpeed = 240;
  static const int fastSpeed = 600;
  static const int minSpeed = 20;
  static const int maxSpeed = 1500;

  /// 60 Hz tick: small enough that per-tick [ScrollController.jumpTo]
  /// reads as continuous motion instead of the old 50 ms stutter.
  static const Duration tickInterval = Duration(milliseconds: 16);

  /// (tier value, Chinese UI label) pairs for the settings rows.
  static const List<(int, String)> tiers = [
    (slowTier, '慢'),
    (mediumTier, '中'),
    (fastTier, '快'),
  ];

  static int normalizeTier(int tier) =>
      tier < slowTier ? slowTier : (tier > fastTier ? fastTier : tier);

  static int speedForTier(int tier) => switch (normalizeTier(tier)) {
        slowTier => slowSpeed,
        fastTier => fastSpeed,
        _ => mediumSpeed,
      };

  /// Nearest tier for a free-form slider speed, so the tier row and
  /// the slider always agree after either one changes.
  static int tierForSpeed(int speed) {
    if (speed <= (slowSpeed + mediumSpeed) ~/ 2) return slowTier;
    if (speed >= (mediumSpeed + fastSpeed) ~/ 2) return fastTier;
    return mediumTier;
  }

  static String labelForTier(int tier) =>
      tiers[normalizeTier(tier)].$2;

  static int clampSpeed(int speed) =>
      speed < minSpeed ? minSpeed : (speed > maxSpeed ? maxSpeed : speed);

  /// B351 (#9): whether reaching the chapter end while
  /// auto-scrolling should load the next chapter and keep
  /// scrolling. Only a live auto-scroll session counts —
  /// a paused session stays paused, and the last chapter
  /// has nowhere to continue to.
  static bool shouldContinueNextChapter({
    required bool enabled,
    required bool wasAutoScrolling,
    required bool hasNextChapter,
  }) => enabled && wasAutoScrolling && hasNextChapter;

  /// Converts elapsed milliseconds at [speed] px/s into whole pixels
  /// to scroll now plus the fractional remainder carried to the next
  /// tick. Long stalls are capped at 4 ticks so a paused app does not
  /// jump several pages on resume.
  static (int pixels, double residual) step(
    int speedPxPerSec,
    double elapsedMs,
    double residual,
  ) {
    final clampedMs = elapsedMs.clamp(0.0, tickInterval.inMilliseconds * 4.0);
    final total = residual + speedPxPerSec * clampedMs / 1000.0;
    final pixels = total.floor();
    return (pixels, total - pixels);
  }
}
