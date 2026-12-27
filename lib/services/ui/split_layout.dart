/// B357 (#35): split-screen decision for the player page.
///
/// On wide windows (tablets, foldables unfolded, desktop
/// split view) the player and the detail tabs sit side by
/// side instead of stacked. Fullscreen and PiP always
/// fill; the in-app mini window already drags and scales
/// (pipOffset/pipScale), so this only governs the page.
enum PlayerPageLayout { stacked, sideBySide, fillsWindow }

/// Minimum width for side-by-side: below this the tabs
/// column would be too narrow to read.
const double kSplitMinWidth = 840;

/// Player share of the width in side-by-side, clamped so
/// neither column starves.
const double kSplitPlayerFlex = 3;
const double kSplitTabsFlex = 2;

PlayerPageLayout decidePlayerPageLayout({
  required double width,
  required double height,
  required bool fullscreen,
  required bool isPip,
  required bool splitEnabled,
}) {
  if (fullscreen || isPip) return PlayerPageLayout.fillsWindow;
  if (!splitEnabled) {
    return width > height
        ? PlayerPageLayout.fillsWindow
        : PlayerPageLayout.stacked;
  }
  if (width >= kSplitMinWidth && width > height) {
    return PlayerPageLayout.sideBySide;
  }
  return width > height
      ? PlayerPageLayout.fillsWindow
      : PlayerPageLayout.stacked;
}
