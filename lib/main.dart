import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:anikumo/app_module.dart';
import 'package:anikumo/app_widget.dart';
import 'package:anikumo/splash_gate.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/settings/theme_provider.dart';
import 'package:anikumo/services/i18n/app_language.dart';
import 'package:path_provider/path_provider.dart';
import 'package:anikumo/services/deep_links/app_deep_links.dart';
import 'package:anikumo/services/platform/share_intent.dart';
import 'package:anikumo/services/storage/cache_budget_trimmer.dart';
import 'package:anikumo/services/hotfix/hotfix_service.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/profile/app_profiles.dart';
import 'package:anikumo/services/download/download_directory_service.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:anikumo/services/network/metered_network_service.dart';
import 'package:anikumo/services/network/ech_http_licenses.dart';
import 'package:anikumo/services/network/proxy_manager.dart';
import 'package:anikumo/services/network/system_proxy_service.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'package:anikumo/pages/error/storage_error_page.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/services/platform/desktop_window_config.dart';
import 'package:anikumo/services/platform/platform_companions.dart';
import 'package:anikumo/services/platform/webview_feature_service.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/services/player/mini_player_session.dart';
import 'package:anikumo/services/dlna/dlna_startup_restore.dart';
import 'package:anikumo/services/gap29/gap29_system.dart';
import 'package:anikumo/services/mcp/mcp_server.dart';
import 'package:anikumo/services/gap29/gap29_wiring.dart';
import 'package:anikumo/services/manga/manga_sources.dart';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Batch 18: the default image cache (1000 images / 100 MB)
  // evicts covers aggressively on cover-dense screens (anime
  // grids, manga rails), forcing re-decode on every revisit.
  // 2000 images / 256 MB keeps a working set of covers hot;
  // entries are still evicted under memory pressure.
  // Batch 239: 2000 -> 1500 objects alongside the byte
  // trim below (the user's "less cache" pass).
  // B416: 1500 -> 1200 objects, 96 -> 72 MB (memory pass;
  // decode-capped covers mean the visible working set is
  // a few hundred entries — the tail was stale pages).
  PaintingBinding.instance.imageCache.maximumSize = 1200;
  // Batch 32: byte cap trimmed 256 -> 192 MB (still ~2x the
  // framework default). Covers are decode-capped at 2x their
  // display width by the cover widgets, so the resident set
  // holds MORE covers in fewer bytes; the old cap mostly
  // bought headroom for a few oversized decodes.
  // Batch 145: 192 -> 128 MB for long-session memory: still
  // above the framework default, and the width-capped
  // decodes mean the working set of covers/pages fits
  // comfortably — the trimmed headroom was mostly occupied
  // by pages from chapters read long ago in the session.
  // Batch 239: 128 -> 96 MB, same reasoning — the width
  // caps keep the visible working set resident; what got
  // trimmed is the tail of pages nobody scrolls back to.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 72 * 1024 * 1024;
  AppDeepLinks().start();
  // Batch 307 (#25): desktop multi-window sibling instance.
  final launchRoute = DesktopMultiWindow.routeFromArgs(args);
  if (launchRoute != null) {
    AppDeepLinks().receiveExternal(launchRoute);
  }
  // Batch 300 (#16): Android share-sheet receiver.
  ShareIntent.start();
  registerEchHttpLicenses();
  MediaKit.ensureInitialized();
  if (Platform.isAndroid || Platform.isIOS) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        statusBarColor: Colors.transparent,
      ),
    );
  }

  if (Platform.isAndroid) {
    await WebViewFeatureService.initialize();
  }

  try {
    final hivePath = '${(await getApplicationSupportDirectory()).path}/hive';
    await Hive.initFlutter(hivePath);
    // Batch 306 (#15): profile registry decides which
    // Hive boxes open (default profile = legacy names).
    await AppProfiles.load(defaultName: '默认档案');
    await GStorage.init();
  // B406: signed hotfix — load applied pointer, then
      // check in background (never blocks startup).
      unawaited(HotfixService.loadApplied().then((_) {
        return HotfixService.checkAndApply();
      }).catchError((_) => ''));
  } catch (e) {
    debugPrint('Storage initialization failed: $e');

    if (isDesktop()) {
      await windowManager.ensureInitialized();
      windowManager.waitUntilReadyToShow(null, () async {
        // window_manager controls desktop visibility to avoid startup flicker.
        await windowManager.show();
        await windowManager.focus();
      });
    }
    runApp(
      MaterialApp(
        title: '初始化失败',
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [
          Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hans',
            countryCode: "CN",
          ),
        ],
        locale: const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hans',
          countryCode: "CN",
        ),
        builder: (context, child) {
          return const StorageErrorPage();
        },
      ),
    );
    return;
  }
  // B376: macOS bookmark restore is IO that nothing on
  // the first frame reads (download state itself restores
  // deferred in InitPage) — don't block runApp on it.
  // B414: crash log hooks + source health patrol.
  gapInstallCrashHooks();
  if (GStorage.getSetting(SettingsKeys.gapHealthPatrolEnabled)) {
    GapHealthPatrol.start(() async {
    final sources = MangaSources.all();
    if (sources.isEmpty) return true;
    final items = await sources.first
        .popular(limit: 1)
        .timeout(const Duration(seconds: 20));
      return items.isNotEmpty;
    });
  }
  unawaited(DownloadDirectoryService().restoreAccess());
  // B379: bring back the DLNA server / cast receiver if
  // their switches were left on — previously they only
  // restarted when the settings section was opened.
  unawaited(restoreDlnaOnStartup());
  // B420: MCP server only if the user left it enabled.
  unawaited(AnikumoMcpServer.restoreOnStartup());
  final showWindowButton = DesktopWindowConfig.showWindowButton;
  if (isDesktop()) {
    await windowManager.ensureInitialized();
    final lowResolution = await isLowResolution();
    final display = ui.PlatformDispatcher.instance.views.first.display;
    final screen = display.size / display.devicePixelRatio;
    final clamped = clampWindowState(
      {'w': lowResolution ? 840 : 1280, 'h': lowResolution ? 600 : 860},
      screen.width,
      screen.height,
    );
    final windowOptions = WindowOptions(
      size: Size(clamped['w']!, clamped['h']!),
      center: true,
      skipTaskbar: false,
      // macOS embeds native buttons in the Flutter view.
      titleBarStyle: (Platform.isMacOS || !showWindowButton)
          ? TitleBarStyle.hidden
          : TitleBarStyle.normal,
      windowButtonVisibility: showWindowButton,
      title: 'Anikumo',
    );
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      // window_manager controls desktop visibility to avoid startup flicker.
      await windowManager.show();
      await windowManager.focus();
    });
  }
  if (Platform.isWindows) {
    SystemProxyService.init();
  }
  // B376: the metered-network probe (platform channel,
  // up to its 3 s timeout) no longer blocks runApp; the
  // notifier starts at "not metered" and the refresh +
  // connectivity listener correct it moments later.
  unawaited(MeteredNetworkService.refresh());
  ProxyManager.applyProxy();
  // Batch 145: bound the on-disk image stores by bytes (the
  // managers only cap object counts). B376: deferred 60 s
  // so the directory scans never compete with cold start;
  // the stores are byte-bounded either way, just later.
  unawaited(
    Future<void>.delayed(const Duration(seconds: 60), trimImageCachesToBudgets),
  );
  runApp(
    ModularApp(
      module: appModule,
      navigatorKey: rootNavigatorKey,
      navigatorObservers: [
        AnikumoDialog.observer,
        rootRouteObserver,
        miniPlayerRouteObserver,
      ],
      defaultTransition: TransitionType.material,
      provide: (scoped) {
        scoped.addChangeNotifier<ThemeProvider>(ThemeProvider.new);
        scoped.addChangeNotifier<LocaleProvider>(LocaleProvider.new);
      },
      // Batch 93: the animated launch intro overlays the
      // real app (which builds underneath it) on cold start.
      child: const SplashGate(child: AppWidget()),
    ),
  );
}
