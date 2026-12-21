import 'package:anikumo/services/ui/tv_big_screen.dart';

/// B338 (#40): screen-reader / accessibility decisions.
///
/// Coverage, stated plainly in settings: semantic labels on
/// the main navigation, discover entries, settings rows and
/// the source speed ranking; logical focus order following
/// visual order; large-text mode plus the existing font
/// scale, high contrast and reduce-motion switches. Player
/// gesture areas and canvas-drawn surfaces (danmaku, video)
/// cannot be read by a screen reader and are not claimed.
const double kLargeTextMultiplier = 1.3;
const double kMaxEffectiveTextScale = 2.0;
const double kMinEffectiveTextScale = 0.8;

/// Combined text scale: user font scale, TV big-screen
/// multiplier and large-text mode, clamped so cards do not
/// overflow. Pure.
double effectiveTextScale(
  double base, {
  required bool largeText,
  required bool bigScreen,
}) {
  final scaled = bigScreenTextScale(base, enabled: bigScreen);
  if (!largeText) return scaled;
  return (scaled * kLargeTextMultiplier).clamp(
    kMinEffectiveTextScale,
    kMaxEffectiveTextScale,
  );
}

enum FontScaleRisk { ok, tight, overflow }

/// Layout risk at a given effective scale, used by the
/// settings page to warn before text starts clipping.
/// Pure.
FontScaleRisk fontScaleRisk(double scale) {
  if (!scale.isFinite || scale <= 1.3) return FontScaleRisk.ok;
  if (scale <= 1.6) return FontScaleRisk.tight;
  return FontScaleRisk.overflow;
}

/// Minimum recommended touch target (dp) for reader and
/// motor accessibility. Pure.
const double kMinTouchTargetDp = 48;

bool touchTargetOk(double widthDp, double heightDp) =>
    widthDp >= kMinTouchTargetDp && heightDp >= kMinTouchTargetDp;

/// Semantic label keys (for S.t) that key surfaces must
/// expose to a screen reader. The settings page lists the
/// coverage from this table so the claim and the wiring
/// stay in one place.
const List<String> kA11ySemanticLabelKeys = [
  '主导航',
  '发现',
  '收藏',
  '我的',
  '设置',
  '源站测速排行',
  '一键测速',
  '播放',
  '暂停',
  '下一集',
  '返回',
];

/// Focus traversal landmarks in reading order on the main
/// shell: navigation first, then page content actions.
const List<String> kA11yFocusOrderKeys = ['主导航', '搜索', '发现', '收藏', '我的', '设置'];
