import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/pages/about/about_module.dart';
import 'package:anikumo/pages/download/download_page_module.dart';
import 'package:anikumo/pages/history/history_module.dart';
import 'package:anikumo/pages/logs/logs_page.dart';
import 'package:anikumo/pages/plugin_editor/plugin_module.dart';
import 'package:anikumo/pages/settings/danmaku/danmaku_module.dart';
import 'package:anikumo/pages/settings/tmdb/tmdb_module.dart';
import 'package:anikumo/pages/settings/decoder_settings.dart';
import 'package:anikumo/pages/settings/displaymode_settings.dart';
import 'package:anikumo/pages/settings/download_settings.dart';
import 'package:anikumo/pages/settings/interface_settings.dart';
import 'package:anikumo/pages/settings/keyboard_settings.dart';
import 'package:anikumo/pages/settings/player_settings.dart';
import 'package:anikumo/pages/settings/proxy/proxy_module.dart';
import 'package:anikumo/pages/settings/renderer_settings.dart';
import 'package:anikumo/pages/settings/settings_page.dart';
import 'package:anikumo/pages/settings/extras_settings_page.dart';
import 'package:anikumo/pages/settings/mcp_settings_page.dart';
import 'package:anikumo/pages/settings/feature_customize_page.dart';
import 'package:anikumo/pages/settings/anime_feature_repo_page.dart';
import 'package:anikumo/pages/settings/anime_stats_page.dart';
import 'package:anikumo/pages/settings/storage_settings.dart';
import 'package:anikumo/pages/settings/super_resolution_settings.dart';
import 'package:anikumo/pages/settings/sync/anilist_sync_page.dart';
import 'package:anikumo/pages/settings/sync/bangumi_sync_page.dart';
import 'package:anikumo/pages/settings/sync/sync_settings_page.dart';
import 'package:anikumo/pages/settings/sync/webdav_server_page.dart';
import 'package:anikumo/pages/settings/sync/sync_conflicts_page.dart';
import 'package:anikumo/pages/notifications/notification_center_page.dart';
import 'package:anikumo/pages/settings/sync/webdav_sync_page.dart';
import 'package:anikumo/pages/settings/theme_settings_page.dart';
import 'package:anikumo/pages/discover/backup_page.dart';
import 'package:anikumo/services/sync/lan_transfer.dart';
import 'package:anikumo/pages/discover/card_style_page.dart';
import 'package:anikumo/pages/discover/glass_settings_page.dart';
import 'package:anikumo/pages/settings/screenshot_album_page.dart';
import 'package:anikumo/pages/settings/source_health_report_page.dart';
import 'package:anikumo/pages/settings/source_speed_page.dart';
import 'package:anikumo/pages/settings/cover_repair_page.dart';
import 'package:anikumo/pages/settings/dlna_media_browser_page.dart';
import 'package:anikumo/pages/settings/plugin_cookie_page.dart';
import 'package:anikumo/pages/settings/rule_archive_page.dart';
import 'package:anikumo/pages/settings/offline_library_page.dart';
import 'package:anikumo/pages/settings/toolbox_page.dart';
import 'package:anikumo/pages/settings/update_settings.dart';
import 'package:anikumo/request/config/api_endpoints.dart';
import 'package:anikumo/services/sync/danmaku_shield_sync_service.dart';

final settingsModule = createModule(
  path: '/settings',
  register: (c) {
    c.route(
      '/',
      child: (context, state) => SettingsPage(location: state.uri.path),
      children: (sub) {
        sub
          ..route('/', child: (context, state) => const SettingsIndexPage())
          ..route('/sync', child: (context, state) => const SyncSettingsPage())
          ..route(
            '/bangumi/',
            child: (context, state) => const BangumiSyncPage(),
          )
          ..route(
            '/webdav/',
            child: (context, state) => WebDavSyncPage(
              danmakuShieldSync: inject<DanmakuShieldSyncService>(),
            ),
          )
          ..route(
            '/webdav/editor',
            child: (context, state) => const WebDavServerPage(),
          )
          ..route(
            '/webdav/conflicts',
            child: (context, state) => const SyncConflictsPage(),
          )
          // Batch 288 (#15): AniList list sync.
          ..route(
            '/anilist/',
            child: (context, state) => const AnilistSyncPage(),
          )
          ..route(
            '/notifications',
            child: (context, state) => const NotificationCenterPage(),
          )
          ..route(
            '/update',
            child: (context, state) => const UpdateSettingsPage(),
          )
          ..route(
            '/storage',
            child: (context, state) => const StorageSettingsPage(),
          )
          ..route(
            '/extras',
            child: (context, state) => const ExtrasSettingsPage(),
          )
          ..route('/mcp', child: (context, state) => const McpSettingsPage())
          ..route(
            '/customize',
            child: (context, state) => const FeatureCustomizePage(),
          )
          ..route(
            '/anime-features',
            child: (context, state) => const AnimeFeatureRepoPage(),
          )
          ..route(
            '/anime-stats',
            child: (context, state) => const AnimeStatsPage(),
          )
          ..route('/storage/logs', child: (context, state) => const LogsPage())
          ..route(
            '/theme',
            child: (context, state) => const ThemeSettingsPage(),
          )
          ..route(
            '/theme/display',
            child: (context, state) => const SetDisplayMode(),
          )
          ..route(
            '/keyboard',
            child: (context, state) => const KeyboardSettingsPage(),
          )
          ..route(
            '/player',
            child: (context, state) => const PlayerSettingsPage(),
          )
          ..route(
            '/player/decoder',
            child: (context, state) => const DecoderSettings(),
          )
          ..route(
            '/player/renderer',
            child: (context, state) => const RendererSettings(),
          )
          ..route(
            '/interface',
            child: (context, state) => const InterfaceSettingsPage(),
          )
          ..module(proxyModule)
          ..route(
            '/player/super',
            child: (context, state) => const SuperResolutionSettings(),
          )
          ..module(aboutModule)
          ..module(pluginModule)
          ..module(danmakuModule)
          ..module(tmdbModule)
          ..route(
            '/download-settings',
            child: (context, state) => const DownloadSettingsPage(),
          )
          // Batch 55: the toolbox lives in Settings now,
          // with its three own sub-pages.
          ..route('/toolbox', child: (context, state) => const ToolboxPage())
          ..route(
            '/toolbox/source-speed',
            child: (context, state) => const SourceSpeedPage(),
          )
          // B360 (#47): source health report.
          ..route(
            '/toolbox/source-health',
            child: (context, state) => const SourceHealthReportPage(),
          )
          ..route(
            '/toolbox/cover-repair',
            child: (context, state) => const CoverRepairPage(),
          )
          // B366 (#71): LAN media-server browsing.
          ..route(
            '/toolbox/dlna-media',
            child: (context, state) => const DlnaMediaBrowserPage(),
          )
          ..route(
            '/toolbox/offline-library',
            child: (context, state) => const OfflineLibraryPage(),
          )
          // B370 (#14): rule-source version archive.
          ..route(
            '/toolbox/rule-archive',
            child: (context, state) => const RuleArchivePage(),
          )
          // B369 (#13): per-source login state.
          ..route(
            '/toolbox/plugin-cookies',
            child: (context, state) => const PluginCookiePage(),
          )
          ..route(
            '/toolbox/screenshot-album',
            child: (context, state) => const ScreenshotAlbumPage(),
          )
          ..route(
            '/toolbox/card-style',
            child: (context, state) => const CardStylePage(),
          )
          ..route(
            '/toolbox/glass',
            child: (context, state) => const GlassSettingsPage(),
          )
          ..route(
            '/toolbox/backup',
            // Batch 284 (#33): the scanner can hand over a
            // LAN transfer endpoint to start receiving.
            child: (context, state) => BackupPage(
              lanEndpoint: state.arguments is LanTransferEndpoint
                  ? state.arguments as LanTransferEndpoint
                  : null,
            ),
          );
      },
    );
    c
      // Root route: the license browser must cover the settings shell.
      ..route(
        '/about/license',
        child: (context, state) => const LicensePage(
          applicationName: 'Anikumo',
          applicationVersion: ApiEndpoints.version,
          applicationLegalese: 'anikumo · GNU General Public License v3.0',
        ),
      )
      ..module(historyModule)
      ..module(downloadModule);
  },
);
