import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:anikumo/bean/theme/signature.dart';
import 'package:anikumo/bean/widget/mini_player_overlay.dart';
import 'package:anikumo/bean/widget/pin_lock_gate.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/app_extras.dart';
import 'package:anikumo/services/ui/custom_font.dart';
import 'package:anikumo/services/ui/theme_color_choice.dart';
import 'package:anikumo/services/ui/theme_custom.dart';
import 'package:anikumo/services/ui/accessibility.dart';
import 'package:anikumo/services/ui/tv_big_screen.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/network/metered_network_service.dart';
import 'package:anikumo/bean/widget/guest_time_limit_gate.dart';
import 'package:anikumo/services/platform/app_exit.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/platform/clipboard_link_watch.dart';
import 'package:anikumo/services/platform/tray_service.dart';
import 'package:window_manager/window_manager.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/dialog/exit_confirmation_dialog.dart';
import 'package:anikumo/bean/settings/theme_provider.dart';
import 'package:anikumo/services/i18n/app_language.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/utils/theme.dart';

class AppWidget extends StatefulWidget {
  const AppWidget({super.key});

  @override
  State<AppWidget> createState() => _AppWidgetState();
}

class _AppWidgetState extends State<AppWidget>
    with TrayListener, WidgetsBindingObserver, WindowListener {
  final TrayManager trayManager = TrayManager.instance;
  bool _isHandlingWindowClose = false;
  bool _didApplyStoredThemeSettings = false;
  StreamSubscription<void>? _a11ySubscription;
  Timer? _scheduledDarkTimer;
  Brightness? _lastTitleBarBrightness;

  /// B396 (#16): keyboard / gamepad / TV-remote input
  /// is activity for the privacy-space idle auto-lock,
  /// not just pointer down. Observe only — never
  /// consume the event.
  bool _noteKeyActivity(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      PrivacySpace.noteActivity();
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    trayManager.addListener(this);
    windowManager.addListener(this);
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_noteKeyActivity);
    // Batch 306 (#13): accessibility toggles apply
    // app-wide without a restart.
    _a11ySubscription = GStorage.watchSettings([
      SettingsKeys.a11yHighContrast,
      SettingsKeys.a11yReduceMotion,
      SettingsKeys.a11yLargeText,
      SettingsKeys.a11yScreenReaderMode,
      SettingsKeys.textScaleFactor,
      SettingsKeys.globalLineHeight,
      SettingsKeys.tvBigScreenMode,
      // B353 (#20): theme pack extras apply live.
      SettingsKeys.themeCoverRadius,
      SettingsKeys.themeDensityLevel,
      SettingsKeys.themeBackgroundTone,
      // B379 （中）: toggling 定时深色 re-themes at once;
      // it used to wait for an unrelated rebuild/restart.
      SettingsKeys.scheduledDark,
    ]).listen((_) {
      if (!mounted) return;
      setState(() {});
      _armScheduledDarkTimer();
    });
    _armScheduledDarkTimer();
    _initializePlatformIntegrations();
  }

  Future<void> _initializePlatformIntegrations() async {
    if (isDesktop()) {
      await windowManager.setPreventClose(true);
      await TrayService.initialize();
    }
    await _configurePreferredDisplayMode();
  }

  Future<void> _configurePreferredDisplayMode() async {
    if (!Platform.isAndroid) return;

    try {
      final modes = await FlutterDisplayMode.supported;
      final storageDisplay = GStorage.getSetting(SettingsKeys.displayMode);
      DisplayMode selectedMode = DisplayMode.auto;
      if (storageDisplay != null) {
        selectedMode = modes.firstWhere(
          (e) => e.toString() == storageDisplay,
          orElse: () => DisplayMode.auto,
        );
      }
      final preferred = modes.firstWhere(
        (el) => el == selectedMode,
        orElse: () => DisplayMode.auto,
      );
      await FlutterDisplayMode.setPreferredMode(preferred);
    } catch (e) {
      AnikumoLogger().e('DisPlay: set preferred mode failed', error: e);
    }
  }

  /// B379 （中）: flip the theme at the 21:00 / 06:00
  /// boundary while the app stays open.
  void _armScheduledDarkTimer() {
    _scheduledDarkTimer?.cancel();
    _scheduledDarkTimer = null;
    if (!GStorage.getSetting(SettingsKeys.scheduledDark)) return;
    final now = DateTime.now();
    _scheduledDarkTimer = Timer(
      nextScheduledDarkBoundary(now).difference(now) +
          const Duration(seconds: 1),
      () {
        if (!mounted) return;
        setState(() {});
        _armScheduledDarkTimer();
      },
    );
  }

  @override
  void dispose() {
    _scheduledDarkTimer?.cancel();
    _a11ySubscription?.cancel();
    HardwareKeyboard.instance.removeHandler(_noteKeyActivity);
    trayManager.removeListener(this);
    windowManager.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final themeProvider = context.watch<ThemeProvider>();
    _applyStoredThemeSettings(themeProvider);
    _syncWindowsTitleBarBrightness(themeProvider);
  }

  void _applyStoredThemeSettings(ThemeProvider themeProvider) {
    if (_didApplyStoredThemeSettings) return;
    _didApplyStoredThemeSettings = true;

    themeProvider.setThemeMode(_storedThemeMode(), notify: false);
    themeProvider.setDynamic(
      GStorage.getSetting(SettingsKeys.useDynamicColor),
      notify: false,
    );
    themeProvider.setFontFamily(
      GStorage.getSetting(SettingsKeys.useSystemFont),
      notify: false,
    );
    // Batch 84: re-register a user-imported font, if any
    // (font families do not survive process restarts).
    // Fire-and-forget: it applies itself when ready and
    // never throws.
    CustomFontService.restore(themeProvider);

    final color = _storedThemeColor();
    final oledEnhance = GStorage.getSetting(SettingsKeys.oledEnhance);
    final defaultDarkTheme = _buildAppTheme(
      brightness: Brightness.dark,
      color: color,
      fontFamily: themeProvider.currentFontFamily,
    );
    themeProvider.setTheme(
      _buildAppTheme(
        brightness: Brightness.light,
        color: color,
        fontFamily: themeProvider.currentFontFamily,
      ),
      oledEnhance ? oledDarkTheme(defaultDarkTheme) : defaultDarkTheme,
      notify: false,
    );
  }

  ThemeMode _storedThemeMode() {
    return switch (GStorage.getSetting(SettingsKeys.themeMode)) {
      'dark' => ThemeMode.dark,
      'light' => ThemeMode.light,
      _ => ThemeMode.system,
    };
  }

  /// Scheduled dark (batch 15, G4): when enabled and the user
  /// follows the system theme, the 21:00-06:00 window decides.
  ThemeMode _effectiveThemeMode(ThemeMode mode) {
    if (mode == ThemeMode.system &&
        GStorage.getSetting(SettingsKeys.scheduledDark)) {
      return isScheduledDark(DateTime.now())
          ? ThemeMode.dark
          : ThemeMode.light;
    }
    return mode;
  }

  Color _storedThemeColor() {
    // 'default' (or a malformed stored value) reads as
    // the signature iris violet; a picked preset/custom
    // color is kept untouched (batch 297, #18).
    return parseThemeColorSetting(
          GStorage.getSetting(SettingsKeys.themeColor),
        ) ??
        Signature.primary;
  }

  ThemeData _buildAppTheme({
    required Brightness brightness,
    required String? fontFamily,
    Color? color,
    ColorScheme? colorScheme,
  }) {
    // Batch 29 visual overhaul (UI only — no behavior changes):
    // the signature palette tints the surfaces when the user is
    // on anikumo's default color; the component language below
    // (rounder shapes, bolder type, borderless filled inputs,
    // floating snackbars, 28-radius sheets/dialogs) applies to
    // every color choice, custom and dynamic included.
    final signaturePalette = colorScheme == null && color == Signature.primary;
    var scheme = colorScheme ??
        ColorScheme.fromSeed(
          seedColor: color ?? Signature.primary,
          brightness: brightness,
        );
    if (signaturePalette) {
      scheme = brightness == Brightness.light
          ? Signature.tintLight(scheme)
          : Signature.tintDark(scheme);
    }
    // B353 (#20): contrast guard — a custom seed can
    // never leave foreground text unreadable.
    scheme = scheme.copyWith(
      onSurface: ThemeCustom.readableForeground(
        scheme.onSurface,
        scheme.surface,
      ),
      onSurfaceVariant: ThemeCustom.readableForeground(
        scheme.onSurfaceVariant,
        scheme.surface,
      ),
    );
    final coverRadius = ThemeCustom.normalizeCoverRadius(
      GStorage.getSetting(SettingsKeys.themeCoverRadius),
    );
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: fontFamily,
      brightness: brightness,
      colorScheme: scheme,
      visualDensity: ThemeCustom.visualDensityFor(
        GStorage.getSetting(SettingsKeys.themeDensityLevel),
      ),
      progressIndicatorTheme: progressIndicatorTheme2024,
      sliderTheme: sliderTheme2024,
      pageTransitionsTheme: pageTransitionsTheme2024,
    );
    final textTheme = base.textTheme.copyWith(
      headlineMedium:
          base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
      headlineSmall:
          base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
      titleLarge: base.textTheme.titleLarge
          ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.2),
      titleMedium:
          base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      titleSmall:
          base.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      labelLarge:
          base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    );
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    return base.copyWith(
      textTheme: textTheme,
      scaffoldBackgroundColor:
          ThemeCustom.scaffoldFor(
            GStorage.getSetting(SettingsKeys.themeBackgroundTone),
            scheme,
          ) ??
          (signaturePalette ? Signature.scaffoldOf(brightness) : null),
      appBarTheme: AppBarThemeData(
        backgroundColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: textTheme.titleLarge,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainer,
        elevation: 0,
        indicatorColor: scheme.primaryContainer,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.primaryContainer,
        selectedLabelTextStyle: TextStyle(
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontWeight: FontWeight.w500,
          color: scheme.onSurfaceVariant,
        ),
      ),
      cardTheme: CardThemeData(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(coverRadius),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: const StadiumBorder(),
        side: BorderSide.none,
        // Batch 32: the label color must be EXPLICIT. A
        // colorless labelStyle suppresses the M3 default
        // (chip.dart resolves theme.labelStyle ?? defaults —
        // a non-null style wins wholesale, color included),
        // and labels then fall back to whatever ambient text
        // color the page provides: on the info page the tag
        // names rendered WHITE on the light background and
        // vanished (ninth-build screenshot). The explicit
        // fill also restores the visible chip body that the
        // borderless shape had dissolved.
        backgroundColor: scheme.surfaceContainerHigh,
        labelStyle: TextStyle(
          fontWeight: FontWeight.w600,
          color: scheme.onSurfaceVariant,
        ),
        secondaryLabelStyle: TextStyle(
          fontWeight: FontWeight.w600,
          color: scheme.onSecondaryContainer,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: buttonShape,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          shape: buttonShape,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: buttonShape,
          side: BorderSide(color: scheme.outlineVariant),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        modalBackgroundColor: scheme.surfaceContainerLow,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        iconColor: scheme.onSurfaceVariant,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelStyle: textTheme.titleSmall,
        unselectedLabelStyle:
            textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w500),
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.6),
        thickness: 1,
        space: 1,
      ),
      searchBarTheme: SearchBarThemeData(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        elevation: const WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        hintStyle: WidgetStatePropertyAll(
          TextStyle(color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }

  void _syncWindowsTitleBarBrightness(ThemeProvider themeProvider) {
    if (!Platform.isWindows) return;

    final brightness =
        themeProvider.isEffectiveDark() ? Brightness.dark : Brightness.light;
    if (_lastTitleBarBrightness == brightness) return;

    _lastTitleBarBrightness = brightness;
    windowManager.setBrightness(brightness).catchError((e) {
      AnikumoLogger().w('Window: set title bar brightness failed', error: e);
    });
  }

  @override
  void onTrayIconMouseDown() {
    windowManager.show();
  }

  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show_window':
        windowManager.show();
      case 'exit':
        AppExit.quit();
    }
  }

  // windowManager.close() triggers this handler; exit() bypasses confirmation.
  @override
  Future<void> onWindowClose() async {
    if (_isHandlingWindowClose || !mounted) return;
    _isHandlingWindowClose = true;
    try {
      var action = switch (GStorage.getSetting(SettingsKeys.exitBehavior)) {
        0 => ExitDialogAction.exit,
        1 => ExitDialogAction.minimizeToTray,
        _ => null,
      };
      if (action == null) {
        final result = await AnikumoDialog.show<ExitDialogResult>(
          builder: (_) => const ExitConfirmationDialog(),
        );
        if (result == null || !mounted) return;

        action = result.action;
        if (result.rememberChoice) {
          await GStorage.putSetting(
            SettingsKeys.exitBehavior,
            switch (action) {
              ExitDialogAction.exit => 0,
              ExitDialogAction.minimizeToTray => 1,
            },
          );
        }
      }

      if (!mounted) return;
      switch (action) {
        case ExitDialogAction.exit:
          await AppExit.quit();
        case ExitDialogAction.minimizeToTray:
          await windowManager.hide();
      }
    } finally {
      _isHandlingWindowClose = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // Batch 348a: backgrounding is the last reliable moment
      // before a swipe-kill; fsync every box so the latest
      // settings/history/collect writes are durable.
      unawaited(GStorage.flushAll());
    }
    if (state == AppLifecycleState.paused) {
      AnikumoLogger()
          .i("AppLifecycleState.paused: Application moved to background");
    } else if (state == AppLifecycleState.resumed) {
      AnikumoLogger()
          .i("AppLifecycleState.resumed: Application moved to foreground");
      await MeteredNetworkService.refresh();
      // Batch 300 (#17): clipboard work-link prompt.
      ClipboardLinkWatch.check();
    } else if (state == AppLifecycleState.inactive) {
      AnikumoLogger().i("AppLifecycleState.inactive: Application is inactive");
    }
  }

  @override
  Future<void> didChangePlatformBrightness() async {
    super.didChangePlatformBrightness();
    final ThemeProvider themeProvider = context.read<ThemeProvider>();
    AnikumoLogger().i(
        "Platform brightness changed, themeMode: ${themeProvider.themeMode}");

    _syncWindowsTitleBarBrightness(themeProvider);
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    super.didChangeLocales(locales);
    // Batch 262: keep a "follow system" language selection in
    // sync with the platform locale.
    context.read<LocaleProvider>().refreshSystemLocale();
  }

  /// Batch 306 (#13): foreground extremes for the
  /// high-contrast accessibility mode.
  ThemeData _boostContrast(ThemeData theme) {
    final dark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme.copyWith(
      onSurface: dark ? Colors.white : Colors.black,
      onSurfaceVariant: dark
          ? const Color(0xFFE3E0EC)
          : const Color(0xFF1C1B20),
      outline: dark ? const Color(0xFFC9C6D4) : const Color(0xFF3A3842),
    );
    return theme.copyWith(
      colorScheme: scheme,
      textTheme: theme.textTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      ),
    );
  }

  /// B353 (#20): theme pack extras over whatever base
  /// theme is active (provider-cached, dynamic or
  /// high-contrast), so slider changes apply live.
  ThemeData _applyThemeCustom(ThemeData theme) {
    final radius = ThemeCustom.normalizeCoverRadius(
      GStorage.getSetting(SettingsKeys.themeCoverRadius),
    );
    final tone = ThemeCustom.scaffoldFor(
      GStorage.getSetting(SettingsKeys.themeBackgroundTone),
      theme.colorScheme,
    );
    return theme.copyWith(
      visualDensity: ThemeCustom.visualDensityFor(
        GStorage.getSetting(SettingsKeys.themeDensityLevel),
      ),
      cardTheme: theme.cardTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
      scaffoldBackgroundColor: tone ?? theme.scaffoldBackgroundColor,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeProvider themeProvider = context.watch<ThemeProvider>();
    final LocaleProvider localeProvider = context.watch<LocaleProvider>();
    // Batch 262: the source-keyed string table (S) reads its
    // language from here; a locale change rebuilds the whole
    // MaterialApp below, so lookups refresh app-wide.
    S.applyLocale(localeProvider.locale);
    bool oledEnhance = GStorage.getSetting(SettingsKeys.oledEnhance);

    var app = DynamicColorBuilder(
      builder: (theme, darkTheme) {
        final useDynamicColor =
            themeProvider.useDynamicColor && theme != null && darkTheme != null;
        final lightTheme = useDynamicColor
            ? _buildAppTheme(
                brightness: Brightness.light,
                colorScheme: theme,
                fontFamily: themeProvider.currentFontFamily,
              )
            : themeProvider.light;
        final dynamicDarkTheme = useDynamicColor
            ? _buildAppTheme(
                brightness: Brightness.dark,
                colorScheme: darkTheme,
                fontFamily: themeProvider.currentFontFamily,
              )
            : themeProvider.dark;
        final effectiveDarkTheme = useDynamicColor && oledEnhance
            ? oledDarkTheme(dynamicDarkTheme)
            : dynamicDarkTheme;
        // Batch 306 (#13): high-contrast accessibility
        // mode pushes foreground colors to the extremes
        // on both app themes (immersive pages derive
        // their own boosted palette).
        final highContrastTheme =
            GStorage.getSetting(SettingsKeys.a11yHighContrast);
        final appLightTheme = _applyThemeCustom(
          highContrastTheme ? _boostContrast(lightTheme) : lightTheme,
        );
        final appDarkTheme = _applyThemeCustom(
          highContrastTheme
              ? _boostContrast(effectiveDarkTheme)
              : effectiveDarkTheme,
        );
        // B320 #1: TV big-screen mode boosts focus/highlight colors.
        final bigScreen = GStorage.getSetting(SettingsKeys.tvBigScreenMode);
        final appLightThemeFinal = applyBigScreenTheme(
          appLightTheme,
          enabled: bigScreen,
        );
        final appDarkThemeFinal = applyBigScreenTheme(
          appDarkTheme,
          enabled: bigScreen,
        );

        return MaterialApp.router(
          // Batch 266: keyed by the UI language so a language
          // switch recreates the app shell and remounts the
          // whole route tree — every page re-renders in the
          // new language immediately (including any page that
          // cached strings in its State), no restart needed.
          key: ValueKey('app-locale-${localeProvider.languageCode}'),
          title: "Anikumo",
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: kSupportedAppLocales,
          locale: localeProvider.locale,
          theme: appLightThemeFinal,
          darkTheme: appDarkThemeFinal,
          themeMode: _effectiveThemeMode(themeProvider.themeMode),
          builder: (context, child) {
            // Batch 15: global text scale (G2) + PIN lock (G10).
            final scale = GStorage.getSetting(SettingsKeys.textScaleFactor);
            final bigScreenMode =
                GStorage.getSetting(SettingsKeys.tvBigScreenMode);
            // Batch 306 (#13): accessibility — reduce
            // motion kills page/rail animation via
            // MediaQuery.disableAnimations (Material and
            // the collect tabs already honor it), high
            // contrast is announced to the platform and
            // applied in the themes below + immersive
            // derivation.
            final reduceMotion =
                GStorage.getSetting(SettingsKeys.a11yReduceMotion);
            final highContrast =
                GStorage.getSetting(SettingsKeys.a11yHighContrast);
            // B395 (#39): screen-reader mode forces
            // accessible navigation + still animation so
            // TalkBack/VoiceOver traversal is stable.
            final screenReader =
                GStorage.getSetting(SettingsKeys.a11yScreenReaderMode);
            final scaled = MediaQuery.of(context).copyWith(
              accessibleNavigation:
                  screenReader ||
                  MediaQuery.of(context).accessibleNavigation,
              boldText: screenReader || MediaQuery.of(context).boldText,
              // B320 #1: big-screen mode multiplies the text scale.
              textScaler: TextScaler.linear(
                effectiveTextScale(
                  scale,
                  largeText:
                      GStorage.getSetting(SettingsKeys.a11yLargeText),
                  bigScreen: bigScreenMode,
                ),
              ),
              disableAnimations: reduceMotion ||
                  screenReader ||
                  MediaQuery.of(context).disableAnimations,
              highContrast: highContrast,
            );
            return PinLockGate(
              // Batch 275 (#46): biometric lock for the
              // no-PIN case (the PIN gate offers the
              // biometric shortcut itself when a PIN is set).
              child: BiometricLockGate(
                child: MediaQuery(
                  data: scaled,
                  // Batch 113: the in-app mini player floats above
                  // every page (inside the PIN gate, so it never shows
                  // over the lock screen).
                  // B363 (#60): global line height (0 =
                  // theme default) via DefaultTextStyle.
                  child: Builder(
                    builder: (context) {
                      final lineHeight = snapLineHeight(
                        GStorage.getSetting(SettingsKeys.globalLineHeight),
                      );
                      // B392 (#17): pointer activity feeds
                      // the privacy-space idle auto-lock
                      // (B396 #16: keyboard/gamepad too,
                      // via _noteKeyActivity);
                      // (#18) the guest time-limit gate
                      // overlays its PIN exit when expired.
                      final stack = GuestTimeLimitGate(
                        child: Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (_) =>
                              PrivacySpace.noteActivity(),
                          child: Stack(
                            children: [
                              child!,
                              const MiniPlayerHost(),
                            ],
                          ),
                        ),
                      );
                      // B414: a11y tap targets >=48dp when
                      // screen-reader / large-text is on.
                      final a11yTargets = screenReader ||
                          GStorage.getSetting(SettingsKeys.a11yLargeText);
                      final themed = a11yTargets
                          ? IconButtonTheme(
                              data: IconButtonThemeData(
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                  tapTargetSize:
                                      MaterialTapTargetSize.padded,
                                ),
                              ),
                              child: stack,
                            )
                          : stack;
                      if (lineHeight <= 0) return themed;
                      return DefaultTextStyle.merge(
                        style: TextStyle(height: lineHeight),
                        child: themed,
                      );
                    },
                  ),
                ),
              ),
            );
          },
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          routerConfig: ModularApp.routerConfigOf(context),
        );
      },
    );

    return app;
  }
}
