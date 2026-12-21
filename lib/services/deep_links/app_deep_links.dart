import 'package:anikumo/services/i18n/app_strings.dart';
import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/cross_zone/cross_zone_library.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/utils/async_session.dart';
import 'package:anikumo/utils/device.dart';
import 'package:window_manager/window_manager.dart';

import 'anikumo_deep_link.dart';

class AppDeepLinks {
  static final AppDeepLinks _instance = AppDeepLinks._internal();
  factory AppDeepLinks() => _instance;
  AppDeepLinks._internal();

  StreamSubscription<Uri>? _subscription;
  final _sessions = AsyncSessionOwner();
  final _dialogs = AnikumoDialogController();
  final _ready = Completer<void>();

  void start() {
    if (_subscription != null) return;
    _subscription = AppLinks().uriLinkStream.listen(
      _receive,
      onError: (Object error) {
        AnikumoLogger().w('Deep link: failed to receive', error: error);
      },
    );
  }

  void markReady() {
    if (!_ready.isCompleted) _ready.complete();
  }

  /// Batch 284 (#19): opens an already-parsed link through
  /// the same landing path as an OS-delivered one — used
  /// by the in-app scanner, whose codes carry the same
  /// payloads as B276's shared work QR codes.
  Future<void> openParsedLink(AnikumoDeepLink link) async {
    final session = _sessions.begin();
    _dialogs.cancel();
    try {
      await _open(link, session);
    } catch (error) {
      if (session.isStale) return;
      AnikumoLogger().w('Deep link: failed to open', error: error);
      AnikumoDialog.showToast(message: S.t('无法打开链接'));
    }
  }

  /// Batch 307 (#25): a desktop sibling instance launched
  /// with --anikumo-route=<link> lands through the same
  /// path as an OS-delivered link.
  void receiveExternal(Uri uri) => _receive(uri);

  void _receive(Uri uri) {
    final link = AnikumoDeepLink.parse(uri);
    if (link == null) return;
    final session = _sessions.begin();
    _dialogs.cancel();
    unawaited(
      _open(link, session).catchError((Object error) {
        if (session.isStale) return;
        AnikumoLogger().w('Deep link: failed to open', error: error);
        AnikumoDialog.showToast(message: S.t('无法打开链接'));
      }),
    );
  }

  Future<void> _open(AnikumoDeepLink link, AsyncSession session) async {
    await _ready.future;
    if (session.isStale) return;
    // Windows: raised by the forwarding instance (main.cpp). Mobile: the OS.
    if (Platform.isMacOS) {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    }
    switch (link) {
      case BangumiDeepLink(:final id):
        await _dialogs.run((task) async {
          final item = await task.loading(
            message: S.t('正在获取番剧信息'),
            barrierDismissible: isDesktop(),
            action: () => BangumiApi.getBangumiInfoByID(id),
          );
          if (item == null) {
            AnikumoDialog.showToast(message: S.t('无法获取番剧详情'));
            return;
          }
          _push(session, '/info/', arguments: item);
        });
      case ContinueDeepLink():
        // Batch 298 (#9): widget tap — open the freshest
        // continue entry exactly as the home rail does.
        final entries = await CrossZoneLibrary.continueEntries();
        if (session.isStale) return;
        final navigator = rootNavigatorKey.currentState;
        if (entries.isEmpty || navigator == null || !navigator.mounted) {
          AnikumoDialog.showToast(message: S.t('暂无继续观看内容'));
          return;
        }
        if (!popForExternalNavigation(navigator)) {
          AnikumoDialog.showToast(message: S.t('当前操作进行中，未打开链接'));
          return;
        }
        entries.first.open(navigator.context);
      case FollowingDeepLink():
        _push(session, '/tab/collect/');
      case SearchDeepLink(:final query):
        final route = Uri(path: '/search/', queryParameters: {'query': query});
        _push(session, route.toString());
      case ZoneDeepLink(:final route, :final query):
        // Zone search routes take the query as a String
        // argument (same as the AI card taps).
        _push(session, route, arguments: query.isEmpty ? null : query);
    }
  }

  void _push(AsyncSession session, String path, {Object? arguments}) {
    final navigator = rootNavigatorKey.currentState;
    if (session.isStale || navigator == null || !navigator.mounted) return;
    if (!popForExternalNavigation(navigator)) {
      AnikumoDialog.showToast(message: S.t('当前操作进行中，未打开链接'));
      return;
    }
    unawaited(navigator.context.pushNamed(path, arguments: arguments));
  }
}
