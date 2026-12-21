/// Batch 309 (#4): dual-subtitle （双语对照） decisions.
/// Primary/secondary selection itself shipped in B273;
/// this batch adds placement/scale styling, online
/// subtitles as the secondary track, and honest
/// one-track messaging. Pure helpers live here.

/// Where the secondary track sits relative to the
/// primary. Maps to mpv's `secondary-sub-pos`
/// (0 = top of frame, 100 = bottom; mpv 0.38+).
library;

enum DualSubtitlePosition { top, abovePrimary, bottom }

extension DualSubtitlePositionX on DualSubtitlePosition {
  String get storageValue => name;

  /// mpv secondary-sub-pos value. Primary subtitles sit
  /// near the bottom (~95), so abovePrimary parks the
  /// secondary just over them for stacked bilingual
  /// reading; bottom overlaps the primary zone for
  /// users who prefer both lines low.
  int get mpvPos => switch (this) {
    DualSubtitlePosition.top => 8,
    DualSubtitlePosition.abovePrimary => 82,
    DualSubtitlePosition.bottom => 95,
  };
}

DualSubtitlePosition dualSubtitlePositionFromStorage(String? raw) {
  for (final value in DualSubtitlePosition.values) {
    if (value.name == raw) return value;
  }
  return DualSubtitlePosition.top;
}

enum DualSubtitlePairing {
  /// Both tracks chosen and different.
  ok,

  /// Secondary not chosen yet.
  noSecondary,

  /// Secondary equals primary — showing the same track
  /// twice is never what the user meant.
  sameTrack,

  /// Fewer than two tracks exist and no external file
  /// is mounted: dual display is impossible.
  onlyOneTrack,
}

/// Classifies a primary/secondary selection. Pure.
DualSubtitlePairing dualSubtitlePairing({
  required String? primaryId,
  required String? secondaryId,
  required int trackCount,
  required bool hasExternalFile,
}) {
  if (secondaryId != null && secondaryId == primaryId) {
    return DualSubtitlePairing.sameTrack;
  }
  if (secondaryId == null) {
    return (trackCount < 2 && !hasExternalFile)
        ? DualSubtitlePairing.onlyOneTrack
        : DualSubtitlePairing.noSecondary;
  }
  return DualSubtitlePairing.ok;
}

/// Secondary font scale clamp (mpv secondary-sub-scale
/// accepts a multiplier; keep it readable). Pure.
double clampDualSubtitleScale(double scale) => scale.clamp(0.6, 1.6).toDouble();
