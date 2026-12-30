/// Two-page spread math for the manga reader's landscape
/// paged modes (batch 14). Pages are paired (0,1), (2,3), …
/// A spread's identity page is its first (even) page; progress
/// is always recorded against real page indexes, never spread
/// indexes.
library;

/// How many spreads [pageCount] pages make.
int spreadCount(int pageCount) => pageCount <= 0 ? 0 : (pageCount + 1) ~/ 2;

/// The spread a real page belongs to.
int spreadIndexOfPage(int page) => page ~/ 2;

/// The first (identity) page of a spread.
int spreadFirstPage(int spreadIndex) => spreadIndex * 2;

/// The real pages shown in [spreadIndex], in left-to-right
/// VISUAL order: LTR reading shows (even, odd); RTL reading
/// puts the earlier page on the right, so the visual order is
/// (odd, even). A trailing odd spread yields a single page.
List<int> spreadVisualPages(
  int spreadIndex,
  int pageCount, {
  required bool rtl,
}) {
  final first = spreadFirstPage(spreadIndex);
  if (first < 0 || first >= pageCount) return const [];
  final second = first + 1;
  if (second >= pageCount) return [first];
  return rtl ? [second, first] : [first, second];
}

/// Double pages are opt-in and never affect continuous/webtoon mode.
/// A wide portrait tablet also qualifies; a narrow portrait phone does not.
bool mangaSpreadEnabled({
  required bool enabled,
  required bool continuous,
  required double width,
  required double height,
}) =>
    enabled &&
    !continuous &&
    width > 0 &&
    height > 0 &&
    (width > height || width >= 720);

/// Returns null at a chapter boundary. An odd restored page is first
/// normalized to its spread so advancing cannot skip a page pair.
int? mangaTurnTarget(
  int page,
  int pageCount, {
  required bool spread,
  required bool forward,
}) {
  if (pageCount <= 0) return null;
  final current = page.clamp(0, pageCount - 1);
  final anchor = spread ? spreadFirstPage(spreadIndexOfPage(current)) : current;
  final target = anchor + (forward ? 1 : -1) * (spread ? 2 : 1);
  return target < 0 || target >= pageCount ? null : target;
}

/// B393 (#25): double-page fit modes. 'auto' is the
/// historical behavior (landscape or wide screen),
/// 'always' spreads even in portrait, 'off' never.
/// The stored mode '' derives from the legacy boolean
/// so existing users keep their setting.
abstract final class MangaDoublePageMode {
  static const off = 'off';
  static const auto = 'auto';
  static const always = 'always';
  static const modes = <String>[off, auto, always];

  static String resolve(String? stored, {required bool legacyEnabled}) {
    if (modes.contains(stored)) return stored!;
    return legacyEnabled ? auto : off;
  }
}

/// Whether spreads are active right now. [wideOrLandscape]
/// is the auto-mode geometry verdict (see
/// [mangaSpreadEnabled] with enabled: true).
bool mangaSpreadActive({
  required String mode,
  required bool continuous,
  required bool panelMode,
  required bool wideOrLandscape,
  required int pageCount,
}) {
  if (continuous || panelMode || pageCount <= 1) return false;
  return switch (mode) {
    MangaDoublePageMode.always => true,
    MangaDoublePageMode.auto => wideOrLandscape,
    _ => false,
  };
}
