import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/widget/error_widget.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/bean/widget/image_preview.dart';
import 'package:anikumo/pages/collect/collect_module.dart';
import 'package:anikumo/pages/discover/discover_module.dart';
import 'package:anikumo/pages/featured/featured_module.dart';
import 'package:anikumo/pages/index_page.dart';
import 'package:anikumo/pages/info/info_module.dart';
import 'package:anikumo/pages/init_page.dart';
import 'package:anikumo/pages/my/my_module.dart';
import 'package:anikumo/pages/onboarding/onboarding_page.dart';
import 'package:anikumo/pages/popular/popular_controller.dart';
import 'package:anikumo/pages/popular/popular_module.dart';
import 'package:anikumo/pages/manga/manga_module.dart';
import 'package:anikumo/pages/novel/novel_module.dart';
import 'package:anikumo/pages/liuguang/liuguang_module.dart';
import 'package:anikumo/pages/local_video/local_video_module.dart';
import 'package:anikumo/pages/social/social_module.dart';
import 'package:anikumo/pages/insights/insights_module.dart';
import 'package:anikumo/pages/profile/profile_module.dart';
import 'package:anikumo/pages/route_error_page.dart';
import 'package:anikumo/pages/search/search_module.dart';
import 'package:anikumo/pages/settings/settings_module.dart';
import 'package:anikumo/pages/timeline/timeline_controller.dart';
import 'package:anikumo/pages/timeline/timeline_module.dart';
import 'package:anikumo/pages/video/video_module.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/startup_page.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/pages/collect/collect_controller.dart';
import 'package:anikumo/pages/my/my_controller.dart';
import 'package:anikumo/pages/download/download_controller.dart';
import 'package:anikumo/services/shaders/shader_asset_service.dart';
import 'package:anikumo/services/sync/danmaku_shield_sync_service.dart';

final _tabTransition = CustomTransition(
  duration: const Duration(milliseconds: 70),
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    return FadeTransition(opacity: animation, child: child);
  },
);

final _imagePreviewTransition = CustomTransition(
  duration: const Duration(milliseconds: 220),
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    return FadeTransition(opacity: animation, child: child);
  },
);

final tabModule = createModule(
  path: '/tab',
  register: (c) {
    c
      // Tab state survives tab switches, but is released with the whole shell.
      ..addSingleton<PopularController>(PopularController.new)
      ..addSingleton<TimelineController>(TimelineController.new)
      ..route(
        '/',
        child: (context, state) => IndexPage(location: state.uri.path),
        transition: _tabTransition,
        children: (sub) {
          sub
            ..route(
              '/',
              guards: [
                (state) => StartupPage.resolve(),
              ],
              child: (context, state) => const SizedBox.shrink(),
            )
            ..module(popularModule)
            ..module(featuredModule)
            ..module(discoverModule)
            ..module(momentsModule)
            ..module(timelineModule)
            ..module(collectModule)
            ..module(myModule);
        },
      );
  },
);

final indexModule = createModule(
  register: (c) {
    c
      ..route(
        '/',
        child: (context, state) => InitPage(
          pluginsController: inject<PluginsController>(),
          collectController: inject<CollectController>(),
          shaderAssetService: inject<ShaderAssetService>(),
          myController: inject<MyController>(),
          downloadController: inject<DownloadController>(),
          danmakuShieldSync: inject<DanmakuShieldSyncService>(),
        ),
        transition: TransitionType.none,
      )
      ..route(
        '/onboarding',
        child: (context, state) => OnboardingPage(
          pluginsController: inject<PluginsController>(),
          myController: inject<MyController>(),
        ),
        transition: TransitionType.none,
      )
      ..route(
        '/error',
        child: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('Anikumo')),
          body: GeneralErrorWidget(
            title: S.t('初始化失败'),
            errMsg: S.t('请重新启动应用后再试。'),
            // B347: was a dead end — retry re-runs init.
            onRetry: () => context.navigate('/'),
          ),
        ),
      )
      ..module(tabModule)
      ..module(videoModule)
      ..route(
        ImageViewer.routePath,
        child: (context, state) {
          final args = state.arguments;
          if (args is! ImageViewerRouteArgs) {
            return RouteErrorPage(message: S.t('图片预览参数无效，请返回后重试。'));
          }
          return ImageViewer(
            imageUrls: args.imageUrls,
            initialIndex: args.initialIndex,
            heroTag: args.heroTag,
          );
        },
        transition: _imagePreviewTransition,
      )
      ..module(infoModule)
      ..module(settingsModule)
      ..module(searchModule)
      ..module(mangaModule)
      ..module(novelModule)
      ..module(liuguangModule)
      ..module(localVideoModule)
      ..module(socialModule)
      ..module(insightsModule)
      ..module(profileModule)
      // B343: unknown-route fallback. flutter_modular has no
      // wildcard, so a nested :param chain (registered LAST,
      // real routes win first) catches any unmatched path up
      // to 6 segments deep and shows a styled error page
      // instead of the framework's white "Route not found".
      ..route(
        '/:unknown',
        child: _unknownRoutePage,
        children: (sub) => _registerUnknownChildren(sub, 5),
      );
  },
);

Widget _unknownRoutePage(BuildContext context, RouteState state) =>
    RouteErrorPage(message: S.f('页面不存在：{}', [state.uri.path]));

void _registerUnknownChildren(ModularContext c, int depth) {
  if (depth <= 0) return;
  c.route(
    '/:unknown$depth',
    child: _unknownRoutePage,
    children: (sub) => _registerUnknownChildren(sub, depth - 1),
  );
}
