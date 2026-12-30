import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:anikumo/navigation.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/playback_dnd.dart';
import 'package:anikumo/services/player/focus_mode.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/constants.dart';

/// Single-use ownership of a route, including before its first frame.
class AnikumoDialogHandle<T> {
  Route<T>? _route;
  bool _used = false;
  bool _dismissed = false;

  bool get isActive => !_dismissed && (_route?.isActive ?? false);

  void dismiss({T? popWith}) {
    if (_dismissed) return;
    _dismissed = true;
    final route = _route;
    if (route != null) AnikumoDialog._dismissRoute(route, popWith);
  }

  void _attach(Route<T> route) {
    _used = true;
    _route = route;
  }

  void _finish() {
    _dismissed = true;
    _route = null;
  }
}

class AnikumoDialog {
  static final AnikumoDialogObserver observer = AnikumoDialogObserver();
  // Allows modal sheets to use the same dismissal and route tracking.
  static const routeSettings = RouteSettings(name: 'AnikumoDialog');
  static int _toastRevision = 0;

  AnikumoDialog._internal();

  static Future<T?> show<T>({
    BuildContext? context,
    AnikumoDialogHandle<T>? handle,
    bool clickMaskDismiss = true,
    FutureOr<void> Function()? onDismiss,
    Duration? transitionDuration,
    RouteTransitionsBuilder? transitionBuilder,
    bool immersive = false,
    required WidgetBuilder builder,
  }) async {
    final dialog = handle ?? AnikumoDialogHandle<T>();
    if (dialog._used) {
      throw StateError('A dialog handle can only be used once.');
    }
    try {
      final ctx =
          context ??
          rootNavigatorKey.currentContext ??
          observer.navigator?.context;
      if (ctx == null || !ctx.mounted || dialog._dismissed) return null;
      final navigator = Navigator.of(ctx, rootNavigator: true);
      final route = _AnikumoDialogRoute<T>(
        context: ctx,
        // B378: immersive pages wrap Theme below their State
        // context, so captured themes can be light; wrap the
        // dialog content in the immersive theme explicitly.
        builder: immersive
            ? (dialogContext) => Theme(
                data: immersiveHomeTheme(Theme.of(dialogContext)),
                child: Builder(builder: builder),
              )
            : builder,
        themes: InheritedTheme.capture(from: ctx, to: navigator.context),
        barrierColor:
            DialogTheme.of(ctx).barrierColor ??
            Theme.of(ctx).dialogTheme.barrierColor ??
            Colors.black54,
        barrierDismissible: clickMaskDismiss,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        settings: routeSettings,
        animationStyle: transitionDuration == null
            ? null
            : AnimationStyle(duration: transitionDuration),
        transitionBuilder: transitionBuilder,
      );
      dialog._attach(route);
      return await navigator.push<T>(route);
    } catch (e) {
      debugPrint('Anikumo Dialog Error: Failed to show dialog: $e');
      return null;
    } finally {
      dialog._finish();
      await onDismiss?.call();
    }
  }

  static void showToast({
    required String message,
    BuildContext? context,
    bool showActionButton = false,
    String? actionLabel,
    VoidCallback? onActionPressed,
    Duration duration = const Duration(seconds: 2),
    bool force = false,
  }) {
    // B331 (#26): focus mode suppresses notification toasts;
    // essential feedback (goal reminder, focus on/off) forces.
    if (!force && FocusMode.activeNotifier.value) return;
    // B374 (#36): playback DND queues toasts while playing;
    // they flush as one summary on pause/exit.
    PlaybackDnd.onFlush ??= (messages) {
      if (messages.isEmpty) return;
      showToast(
        message: messages.length == 1
            ? messages.single
            : S.f('播放期间有 {} 条提示，最新：{}', [messages.length, messages.last]),
        force: true,
        duration: const Duration(seconds: 4),
      );
    };
    if (PlaybackDnd.offer(message, force: force, hasAction: showActionButton)) {
      return;
    }
    final messenger = _resolveScaffoldMessenger(context);
    if (messenger != null && messenger.mounted) {
      final toastContext = context != null && context.mounted
          ? context
          : messenger.context;
      try {
        _toastRevision++;
        messenger
          ..removeCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(message),
              behavior: SnackBarBehavior.floating,
              width:
                  MediaQuery.sizeOf(toastContext).width >
                      LayoutBreakpoint.medium['width']!
                  ? 600
                  : null,
              duration: duration,
              persist: false,
              action: showActionButton
                  ? SnackBarAction(
                      label: actionLabel ?? S.t('关闭'),
                      onPressed: () {
                        // Let SnackBarAction close the old toast before replacing it.
                        if (onActionPressed != null) {
                          scheduleMicrotask(onActionPressed);
                        }
                      },
                    )
                  : null,
            ),
          );
      } catch (e) {
        debugPrint('Anikumo Dialog Error: Failed to show toast: $e');
      }
    } else {
      debugPrint(
        'Anikumo Dialog Error: No ScaffoldMessenger available to show Toast',
      );
    }
  }

  static void dismiss<T>({BuildContext? context, T? popWith}) {
    if (context != null && !context.mounted) return;
    final route = context == null
        ? observer._lastDialogRoute
        : ModalRoute.of(context);
    if (route != null && route.settings.name == routeSettings.name) {
      _dismissRoute(route, popWith);
    }
  }

  static void _dismissRoute<T>(Route<T> route, T? result) {
    if (!route.isActive) return;
    // Owners may be disposed while Navigator is reconciling its routes.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _dismissRoute(route, result);
      });
      return;
    }
    final navigator = route.navigator;
    if (navigator == null || !navigator.mounted) return;
    if (route.isCurrent) {
      navigator.pop<T>(result);
    } else {
      navigator.removeRoute<T>(route, result);
    }
  }

  static ScaffoldMessengerState? _resolveScaffoldMessenger(
    BuildContext? context,
  ) {
    if (context != null && context.mounted) {
      final scopedMessenger = ScaffoldMessenger.maybeOf(context);
      if (scopedMessenger != null) {
        return scopedMessenger;
      }
    }
    return rootScaffoldMessengerKey.currentState;
  }
}

class _AnikumoDialogRoute<T> extends DialogRoute<T> {
  _AnikumoDialogRoute({
    required super.context,
    required super.builder,
    super.themes,
    super.barrierColor,
    super.barrierDismissible,
    super.traversalEdgeBehavior,
    super.settings,
    super.animationStyle,
    this.transitionBuilder,
  });

  final RouteTransitionsBuilder? transitionBuilder;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      transitionBuilder?.call(context, animation, secondaryAnimation, child) ??
      super.buildTransitions(context, animation, secondaryAnimation, child);
}

class AnikumoDialogObserver extends NavigatorObserver {
  final List<Route<dynamic>> _anikumoDialogRoutes = [];
  bool _snackBarClearScheduled = false;

  bool get hasAnikumoDialog => _anikumoDialogRoutes.isNotEmpty;

  Route<dynamic>? get _lastDialogRoute =>
      _anikumoDialogRoutes.isEmpty ? null : _anikumoDialogRoutes.last;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (_isAnikumoDialogRoute(route)) {
      _anikumoDialogRoutes.add(route);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (route is PageRoute) _scheduleSnackBarClear();
    if (_isAnikumoDialogRoute(route)) {
      _anikumoDialogRoutes.remove(route);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute is PageRoute) _scheduleSnackBarClear();
    if (_isAnikumoDialogRoute(oldRoute)) {
      _anikumoDialogRoutes.remove(oldRoute);
    }
    if (newRoute != null && _isAnikumoDialogRoute(newRoute)) {
      _anikumoDialogRoutes.add(newRoute);
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    if (route is PageRoute) _scheduleSnackBarClear();

    if (_isAnikumoDialogRoute(route)) {
      _anikumoDialogRoutes.remove(route);
    }
  }

  bool _isAnikumoDialogRoute(Route<dynamic>? route) =>
      route?.settings.name == AnikumoDialog.routeSettings.name;

  void _scheduleSnackBarClear() {
    if (_snackBarClearScheduled) return;
    _snackBarClearScheduled = true;
    final revision = AnikumoDialog._toastRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _snackBarClearScheduled = false;
      // Only clear the old page's toast, never one posted after navigation.
      if (revision == AnikumoDialog._toastRevision) {
        rootScaffoldMessengerKey.currentState?.removeCurrentSnackBar();
      }
    });
  }
}
