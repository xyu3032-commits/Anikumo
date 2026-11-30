/// Batch 289 (#6): user-tunable novel reader line
/// height and paragraph spacing.
///
/// 口径 (decided here, applied by the reader page and
/// the settings tab alike): both settings are
/// *overrides*. An unset override follows whatever the
/// reader would have used before this batch — the
/// paper theme's line height (1.85) or the built-in
/// fallback (1.75) for line height, and
/// [kNovelParagraphSpacingDefault] for paragraph
/// spacing — so an untouched install renders exactly
/// as before. The moment the user drags a slider the
/// override sticks and wins over the theme preset.
library;

/// Slider range for the line-height override.
const double kNovelLineHeightMin = 1.4;
const double kNovelLineHeightMax = 2.2;

/// The paragraph gap the reader used before it became
/// tunable (the bottom padding under every block).
const double kNovelParagraphSpacingDefault = 14;
const double kNovelParagraphSpacingMin = 0;
const double kNovelParagraphSpacingMax = 32;

/// Sentinel stored while the user has never touched
/// the line-height slider: follow the preset.
const double kNovelLineHeightUnset = 0;

/// Sentinel stored while the user has never touched
/// the paragraph-spacing slider: follow the default.
const double kNovelParagraphSpacingUnset = -1;

double clampNovelLineHeight(double value) {
  if (value.isNaN) return kNovelLineHeightMin;
  return value.clamp(kNovelLineHeightMin, kNovelLineHeightMax).toDouble();
}

double clampNovelParagraphSpacing(double value) {
  if (value.isNaN) return kNovelParagraphSpacingDefault;
  return value
      .clamp(kNovelParagraphSpacingMin, kNovelParagraphSpacingMax)
      .toDouble();
}

/// The line height the reader actually renders with:
/// a positive override wins (clamped to the slider
/// range); anything else follows [preset] untouched.
double effectiveNovelLineHeight({
  required double override,
  required double preset,
}) {
  if (override <= 0 || override.isNaN) return preset;
  return clampNovelLineHeight(override);
}

/// The paragraph gap the reader actually renders
/// with: a non-negative override wins (clamped);
/// the unset sentinel (or any negative) yields the
/// historical default.
double effectiveNovelParagraphSpacing(double override) {
  if (override < 0 || override.isNaN) return kNovelParagraphSpacingDefault;
  return clampNovelParagraphSpacing(override);
}

/// Whether [override] counts as "user has customized"
/// — drives the settings tab's 跟随预设/自定义 label.
bool novelLineHeightIsCustom(double override) =>
    override > 0 && !override.isNaN;

bool novelParagraphSpacingIsCustom(double override) =>
    override >= 0 && !override.isNaN;
