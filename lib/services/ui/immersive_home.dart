import 'package:flutter/material.dart';
import 'package:anikumo/services/ui/home_sections.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 290: scheme-1 「沉浸海报流」 home + navigation.
/// Batch 292 extends the same language to the anime
/// detail page and the My page (and aligns the
/// manga / novel / film detail pages' palette).
///
/// The immersive dark treatment is scoped to those
/// pages and the floating capsule nav — it is NOT a
/// global theme change. This file carries the palette
/// (from the approved demo) and the pure layout logic
/// so both can be unit-tested without widgets.

abstract final class ImmersivePalette {
  /// Page background behind the hero and rails.
  static const Color background = Color(0xFF0B0B10);

  /// Card / soft surface on the dark home.
  static const Color soft = Color(0xFF1B1B23);

  /// Warm sand accent (selected nav, primary button,
  /// progress bars, rank numerals).
  static const Color accent = Color(0xFFDCBFA0);

  /// Text on the accent fill.
  static const Color onAccent = Color(0xFF211A13);

  static const Color ink = Color(0xFFF2EEEE);
  static const Color muted = Color(0xFF96939D);

  /// Floating capsule fill (alpha applied at use site
  /// so the BackdropFilter frost shows through).
  static const Color capsule = Color(0xFF25242B);
}

/// What the hero's primary button does, by source.
enum ImmersiveHeroAction {
  /// Anime continue entry: 「继续播放 第N集」.
  resumeEpisode,

  /// Film continue entry: 「继续播放」.
  resume,

  /// Manga / novel continue entry: 「继续阅读」.
  read,

  /// No continue entry; hero is the trending pick:
  /// 「立即播放」.
  playNow,
}

/// Picks the hero action. [zone] is the continue
/// entry's zone ('anime' | 'manga' | 'novel' |
/// 'film'), or null when the hero falls back to the
/// trending list. Pure.
ImmersiveHeroAction immersiveHeroAction(String? zone) {
  return switch (zone) {
    'anime' => ImmersiveHeroAction.resumeEpisode,
    'film' => ImmersiveHeroAction.resume,
    'manga' || 'novel' => ImmersiveHeroAction.read,
    _ => ImmersiveHeroAction.playNow,
  };
}

/// Whether the hero renders at all: the B289 section
/// config still governs visibility, but the hero's
/// position is pinned to the top (see
/// [immersiveRailOrder]). Pure.
bool immersiveHeroShown(List<String> visibleSectionIds) =>
    visibleSectionIds.contains(kHomeSectionHero);

/// The rails below the hero, in the user's configured
/// order. The hero id is removed wherever the config
/// placed it — in the immersive layout the hero is
/// always the top block, and the remaining sections
/// (continue / ranking / feed) map to horizontal
/// rails in config order. Pure.
List<String> immersiveRailOrder(List<String> visibleSectionIds) => [
  for (final id in visibleSectionIds)
    if (id != kHomeSectionHero) id,
];

/// Normalises a continue-entry progress fraction for
/// the rail's progress bar. Entries whose zone stores
/// no total (anime episode position, novel chapter
/// index) carry null and render no bar — never a
/// fabricated fraction. Pure.
double? clampImmersiveProgress(double? progress) {
  if (progress == null || progress.isNaN) return null;
  if (progress <= 0) return 0;
  if (progress >= 1) return 1;
  return progress;
}

/// Hero height for a viewport [width]: a tall poster
/// block on phones, capped on wide windows so the
/// rails stay reachable without a long scroll. Pure.
double immersiveHeroHeight(double width) {
  if (width <= 0) return 400;
  return (width * 1.05).clamp(360.0, 480.0);
}

/// Batch 292: the detail page's primary play action,
/// from the latest online history's last watched
/// episode. A positive episode resumes there
/// (「继续播放 第N集」); no history (null / 0) starts
/// fresh (「立即播放」). Pure.
ImmersiveHeroAction immersiveDetailAction(int? lastWatchEpisode) =>
    (lastWatchEpisode ?? 0) > 0
    ? ImmersiveHeroAction.resumeEpisode
    : ImmersiveHeroAction.playNow;

/// Batch 292: detail hero (full-bleed cover) height
/// for a viewport [width]: tall on phones so the
/// cover owns the first screen, capped on wide
/// windows. Pure.
double immersiveDetailHeroHeight(double width) {
  if (width <= 0) return 420;
  return (width * 1.08).clamp(380.0, 460.0);
}

/// Floating capsule geometry (portrait shell).
const double kCapsuleHeight = 60;
const double kCapsuleBottomMargin = 14;
const double kCapsuleSideMargin = 12;

/// Bottom inset scrollable content needs so its tail
/// can clear the floating capsule. Pure.
double capsuleContentInset(double safeBottom) =>
    safeBottom + kCapsuleBottomMargin + kCapsuleHeight + 16;

/// Batch 302: hero poster size inside the hero block.
/// Covers are portrait (2:3) while the hero is wide, so
/// stretching the cover full-bleed crops it into a giant
/// face (device report). The hero now paints a blurred
/// backdrop plus a centered 2:3 poster of this size —
/// sized large enough to carry the visual on a phone while
/// retaining a portrait aspect ratio. Pure.
({double width, double height}) immersiveHeroPosterSize(
  double viewportWidth,
  double heroHeight,
) {
  final maxH = heroHeight * 0.72;
  final maxW = viewportWidth * 0.62;
  var h = maxH;
  var w = h * 2 / 3;
  if (w > maxW) {
    w = maxW;
    h = w * 3 / 2;
  }
  return (width: w, height: h);
}

/// Batch 302: feed grid items after the poster rail.
/// The rail shows the first [railCount] titles; the grid
/// below must not repeat them (device report: the same
/// three titles twice). Short lists keep everything in
/// the grid instead of leaving it empty. Pure.
List<T> immersiveFeedGridItems<T>(List<T> items, int railCount) {
  if (railCount <= 0 || items.length <= railCount) return items;
  return items.sublist(railCount);
}

/// Batch 302: which entry a zone home hero shows —
/// the zone's most recent continue entry first, else
/// the zone's hot-list head, else nothing. Indices into
/// the two lists; -1 means "not from this list". Pure.
({int continueIndex, int hotIndex}) immersiveZoneHeroPick(
  int continueCount,
  int hotCount,
) {
  if (continueCount > 0) return (continueIndex: 0, hotIndex: -1);
  if (hotCount > 0) return (continueIndex: -1, hotIndex: 0);
  return (continueIndex: -1, hotIndex: -1);
}

/// Batch 308: a cover URL the hero can actually paint.
/// Empty / whitespace means the entry has no poster —
/// the hero must not blow the placeholder paw up into
/// a full-bleed main visual (device screenshot). Pure.
bool immersiveCoverUsable(String? coverUrl) =>
    coverUrl != null && coverUrl.trim().isNotEmpty;

/// Batch 308: hero choice across the zone's continue
/// list and its hot list, by cover availability:
/// first continue entry WITH a poster, else first hot
/// entry with a poster, else the first continue entry
/// as a compact text card ([compact] true — title and
/// action only, no giant placeholder), else the hot
/// head compact, else nothing. Indices are -1 when a
/// list does not supply the hero. Pure.
({int continueIndex, int hotIndex, bool compact}) immersiveHeroChoice({
  required List<String> continueCovers,
  required List<String> hotCovers,
}) {
  final continueWithCover = continueCovers.indexWhere(immersiveCoverUsable);
  if (continueWithCover >= 0) {
    return (continueIndex: continueWithCover, hotIndex: -1, compact: false);
  }
  final hotWithCover = hotCovers.indexWhere(immersiveCoverUsable);
  if (hotWithCover >= 0) {
    return (continueIndex: -1, hotIndex: hotWithCover, compact: false);
  }
  if (continueCovers.isNotEmpty) {
    return (continueIndex: 0, hotIndex: -1, compact: true);
  }
  if (hotCovers.isNotEmpty) {
    return (continueIndex: -1, hotIndex: 0, compact: true);
  }
  return (continueIndex: -1, hotIndex: -1, compact: false);
}

/// Batch 308: hero / continue-card meta must never leak
/// an internal storage key (device screenshot:
/// 'cms_208111fe::109969::0::0' under the title).
/// Anything key-shaped — '::' joined ids, a
/// 'prefix_hex' source id, or a bare number — is
/// dropped; human meta （第N集 / chapter label / year)
/// passes through. Pure.
String immersiveSafeMeta(String meta) {
  final text = meta.trim();
  if (text.isEmpty) return '';
  if (text.contains('::')) return '';
  if (RegExp(r'^[A-Za-z]+_[0-9a-fA-F]{6,}').hasMatch(text)) return '';
  if (RegExp(r'^\d+$').hasMatch(text)) return '';
  return text;
}

/// A dark [ThemeData] derived from [base] for the
/// immersive subtree only: same fonts and component
/// shapes, immersive palette. Other pages keep the
/// app theme.
///
/// Batch 302: the derivation must repaint EVERY
/// foreground surface, not just the scheme — B290-292
/// only swapped background/scheme, so textTheme, chips,
/// list tiles and friends kept their light-theme colors
/// and rendered dark grey on near-black across the
/// detail / My / home pages (device screenshots).
ThemeData immersiveHomeTheme(ThemeData base) {
  // Batch 306 (#13): high-contrast accessibility mode
  // pushes ink to pure white and muted well past the
  // 4.5:1 floor the B302 tests assert.
  var highContrast = false;
  try {
    highContrast = GStorage.getSetting(SettingsKeys.a11yHighContrast);
  } catch (_) {
    highContrast = false;
  }
  final ink = highContrast ? Colors.white : ImmersivePalette.ink;
  final muted = highContrast ? const Color(0xFFD6D3E0) : ImmersivePalette.muted;
  final accent = highContrast
      ? const Color(0xFFF0D9B5)
      : ImmersivePalette.accent;
  final scheme = ColorScheme.dark(
    primary: accent,
    onPrimary: ImmersivePalette.onAccent,
    primaryContainer: Color(0xFF3A2E22),
    onPrimaryContainer: accent,
    secondary: accent,
    onSecondary: ImmersivePalette.onAccent,
    secondaryContainer: Color(0xFF2A2A34),
    onSecondaryContainer: ink,
    tertiary: accent,
    onTertiary: ImmersivePalette.onAccent,
    surface: ImmersivePalette.background,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: Color(0xFF08080C),
    surfaceContainerLow: Color(0xFF121218),
    surfaceContainer: Color(0xFF17171F),
    surfaceContainerHigh: ImmersivePalette.soft,
    surfaceContainerHighest: Color(0xFF23232D),
    outline: Color(0xFF8A8794),
    outlineVariant: Color(0xFF2C2C36),
    inverseSurface: ink,
    onInverseSurface: ImmersivePalette.background,
    shadow: Colors.black,
    scrim: Colors.black,
  );
  // Every text style recolored: primary ink, with the
  // small/label styles muted. Font family, sizes and
  // weights come from the base theme untouched.
  TextStyle? inkStyle(TextStyle? s) => s?.copyWith(color: ink);
  TextStyle? mutedStyle(TextStyle? s) => s?.copyWith(color: muted);
  final t = base.textTheme;
  final textTheme = t.copyWith(
    displayLarge: inkStyle(t.displayLarge),
    displayMedium: inkStyle(t.displayMedium),
    displaySmall: inkStyle(t.displaySmall),
    headlineLarge: inkStyle(t.headlineLarge),
    headlineMedium: inkStyle(t.headlineMedium),
    headlineSmall: inkStyle(t.headlineSmall),
    titleLarge: inkStyle(t.titleLarge),
    titleMedium: inkStyle(t.titleMedium),
    titleSmall: inkStyle(t.titleSmall),
    bodyLarge: inkStyle(t.bodyLarge),
    bodyMedium: inkStyle(t.bodyMedium),
    bodySmall: mutedStyle(t.bodySmall),
    labelLarge: inkStyle(t.labelLarge),
    labelMedium: mutedStyle(t.labelMedium),
    labelSmall: mutedStyle(t.labelSmall),
  );
  return base.copyWith(
    brightness: Brightness.dark,
    colorScheme: scheme,
    textTheme: textTheme,
    primaryTextTheme: textTheme,
    scaffoldBackgroundColor: ImmersivePalette.background,
    canvasColor: ImmersivePalette.background,
    cardColor: ImmersivePalette.soft,
    dividerColor: scheme.outlineVariant,
    hintColor: muted,
    disabledColor: muted.withValues(alpha: 0.5),
    iconTheme: base.iconTheme.copyWith(color: ink),
    primaryIconTheme: base.primaryIconTheme.copyWith(color: ink),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: ImmersivePalette.background,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      iconTheme: IconThemeData(color: ink),
      titleTextStyle: inkStyle(t.titleLarge),
    ),
    tabBarTheme: base.tabBarTheme.copyWith(
      labelColor: accent,
      unselectedLabelColor: muted,
      indicatorColor: accent,
      dividerColor: scheme.outlineVariant,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: ImmersivePalette.soft,
      disabledColor: ImmersivePalette.soft.withValues(alpha: 0.5),
      selectedColor: scheme.primaryContainer,
      secondarySelectedColor: scheme.primaryContainer,
      labelStyle: TextStyle(color: ink),
      secondaryLabelStyle: TextStyle(color: ink),
      side: const BorderSide(color: Color(0xFF2C2C36)),
      iconTheme: IconThemeData(color: accent),
      checkmarkColor: accent,
    ),
    listTileTheme: base.listTileTheme.copyWith(
      textColor: ink,
      iconColor: muted,
      tileColor: Colors.transparent,
      selectedTileColor: scheme.primaryContainer,
      selectedColor: accent,
    ),
    expansionTileTheme: base.expansionTileTheme.copyWith(
      textColor: ink,
      collapsedTextColor: ink,
      iconColor: muted,
      collapsedIconColor: muted,
      backgroundColor: Colors.transparent,
      collapsedBackgroundColor: Colors.transparent,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: ImmersivePalette.soft,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: const Color(0xFF17171F),
      surfaceTintColor: Colors.transparent,
      titleTextStyle: inkStyle(t.titleLarge),
      contentTextStyle: inkStyle(t.bodyMedium),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: const Color(0xFF17171F),
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: const Color(0xFF17171F),
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      color: const Color(0xFF1E1E27),
      surfaceTintColor: Colors.transparent,
      textStyle: TextStyle(color: ink),
      iconColor: ink,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(Color(0xFF1E1E27)),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    snackBarTheme: base.snackBarTheme.copyWith(
      backgroundColor: const Color(0xFF2A2A34),
      contentTextStyle: TextStyle(color: ink),
      actionTextColor: accent,
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      hintStyle: TextStyle(color: muted),
      labelStyle: TextStyle(color: muted),
      floatingLabelStyle: TextStyle(color: accent),
      fillColor: ImmersivePalette.soft,
      enabledBorder: const OutlineInputBorder(
        borderSide: BorderSide(color: Color(0xFF2C2C36)),
      ),
      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: accent)),
    ),
    textSelectionTheme: base.textSelectionTheme.copyWith(
      cursorColor: accent,
      selectionColor: accent.withValues(alpha: 0.35),
      selectionHandleColor: accent,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: ImmersivePalette.onAccent,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: ImmersivePalette.soft,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: const BorderSide(color: Color(0xFF3A3A46)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: accent),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: ink),
    ),
    floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(
      backgroundColor: accent,
      foregroundColor: ImmersivePalette.onAccent,
    ),
    switchTheme: base.switchTheme.copyWith(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? ImmersivePalette.onAccent
            : muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? accent : const Color(0xFF2A2A34),
      ),
    ),
    checkboxTheme: base.checkboxTheme.copyWith(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? accent : Colors.transparent,
      ),
      checkColor: const WidgetStatePropertyAll(ImmersivePalette.onAccent),
      side: BorderSide(color: muted),
    ),
    radioTheme: base.radioTheme.copyWith(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? accent : muted,
      ),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: accent,
      thumbColor: accent,
      inactiveTrackColor: const Color(0xFF2A2A34),
      valueIndicatorColor: accent,
      valueIndicatorTextStyle: const TextStyle(
        color: ImmersivePalette.onAccent,
      ),
    ),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: accent,
      linearTrackColor: const Color(0xFF2A2A34),
      circularTrackColor: const Color(0xFF2A2A34),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        foregroundColor: muted,
        selectedForegroundColor: ImmersivePalette.onAccent,
        selectedBackgroundColor: accent,
        side: const BorderSide(color: Color(0xFF2C2C36)),
      ),
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(
      backgroundColor: ImmersivePalette.capsule,
      surfaceTintColor: Colors.transparent,
      indicatorColor: accent.withValues(alpha: 0.18),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          color: s.contains(WidgetState.selected) ? accent : muted,
          fontSize: 11,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? accent : muted,
        ),
      ),
    ),
    searchBarTheme: base.searchBarTheme.copyWith(
      backgroundColor: const WidgetStatePropertyAll(ImmersivePalette.soft),
      textStyle: WidgetStatePropertyAll(TextStyle(color: ink)),
      hintStyle: WidgetStatePropertyAll(TextStyle(color: muted)),
    ),
    dividerTheme: base.dividerTheme.copyWith(color: scheme.outlineVariant),
    tooltipTheme: base.tooltipTheme.copyWith(
      decoration: BoxDecoration(
        color: const Color(0xFF2A2A34),
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: TextStyle(color: ink, fontSize: 12),
    ),
  );
}


// ---- B340: artwork readability helpers --------------------------------------

/// Strong scrim over cover art for detail headers: near-opaque behind the
/// title/metadata band so white text stays readable even on near-white art.
class ImmersiveDetailScrim extends StatelessWidget {
  const ImmersiveDetailScrim({
    super.key,
    this.topOpacity = 0.72,
    this.midOpacity = 0.55,
    this.bottomOpacity = 0.96,
    this.midStop = 0.34,
    this.bottomStart = 0.52,
  });

  final double topOpacity;
  final double midOpacity;
  final double bottomOpacity;
  final double midStop;
  final double bottomStart;

  /// Base dark scrim color (matches [ImmersivePalette.background]).
  static const Color base = Color(0xFF0B0B10);

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              base.withValues(alpha: topOpacity),
              base.withValues(alpha: midOpacity),
              base.withValues(alpha: bottomOpacity),
              base,
            ],
            stops: [0, midStop, bottomStart, 1],
          ),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// Circular dark backdrop for app-bar icons floating over bright artwork.
class ImmersiveIconBackdrop extends StatelessWidget {
  const ImmersiveIconBackdrop({
    super.key,
    required this.child,
    this.diameter = 40,
    this.margin = const EdgeInsets.symmetric(horizontal: 4),
  });

  final Widget child;
  final double diameter;
  final EdgeInsetsGeometry margin;

  static const Color backdrop = Color(0xB80B0B10);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: diameter,
      height: diameter,
      margin: margin,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: backdrop,
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// Text shadows for white-on-art labels (title/metadata).
const List<Shadow> kImmersiveTextShadows = [
  Shadow(color: Color(0xCC000000), blurRadius: 10, offset: Offset(0, 1)),
  Shadow(color: Color(0x99000000), blurRadius: 3, offset: Offset(0, 1)),
];
