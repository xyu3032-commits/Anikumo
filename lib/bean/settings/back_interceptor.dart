import 'package:flutter/material.dart';

/// B379 (高3): back interception for pages whose in-page
/// state must unwind before the route leaves — a running
/// sync, history edit mode, rule multi-select, a DLNA
/// sub-directory.
///
/// Those pages already declare `PopScope(canPop: false)`,
/// but the settings shell's back paths never reach it:
/// the outlet is a declarative page stack, so
/// `RouterOutletState.maybePop()` / `context.maybePop()`
/// remove the entry directly without consulting the
/// route's pop disposition, and the wide-layout app bar
/// exits settings outright. The visible result was the
/// app-bar back arrow leaving mid-sync / mid-edit /
/// mid-select / out of a DLNA folder in one press, while
/// the system back (which does honour PopScope) behaved.
///
/// Pages wrap their body in [BackInterceptor] mirroring
/// their PopScope condition; every app-bar / shell back
/// path asks [BackInterceptor.handle] first and only
/// proceeds when nobody intercepted. PopScope stays in
/// place for the system back.
class BackInterceptor extends StatefulWidget {
  const BackInterceptor({
    super.key,
    required this.active,
    required this.onIntercept,
    this.child,
  });

  /// Whether a back press should be intercepted right now
  /// (the same condition as the page's `!canPop`).
  final bool active;

  /// Runs instead of leaving: exit edit/select mode, go
  /// up one DLNA directory, explain the busy sync, …
  final VoidCallback onIntercept;

  /// Optional wrapped content; pages that cannot easily
  /// wrap (a scaffold body list) place the interceptor as
  /// a marker child instead and leave this null.
  final Widget? child;

  static final Map<Object, bool Function()> _handlers = {};

  /// Runs the newest registered active interceptor, if
  /// any. True when the back press was consumed and the
  /// caller must not pop / exit.
  static bool handle() {
    for (final handler in _handlers.values.toList().reversed) {
      if (handler()) return true;
    }
    return false;
  }

  @override
  State<BackInterceptor> createState() => _BackInterceptorState();
}

class _BackInterceptorState extends State<BackInterceptor> {
  @override
  void initState() {
    super.initState();
    BackInterceptor._handlers[this] = _handle;
  }

  @override
  void dispose() {
    BackInterceptor._handlers.remove(this);
    super.dispose();
  }

  bool _handle() {
    if (!mounted || !widget.active) return false;
    // A page kept mounted under a pushed route must not
    // swallow the top page's back press.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    widget.onIntercept();
    return true;
  }

  @override
  Widget build(BuildContext context) =>
      widget.child ?? const SizedBox.shrink();
}
