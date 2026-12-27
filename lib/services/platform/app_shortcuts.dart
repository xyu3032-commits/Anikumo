import 'dart:async';

import 'package:flutter_modular/flutter_modular.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';

/// Batch 276 (#62): launcher long-press shortcuts
/// (Android App Shortcuts / iOS Home Screen quick
/// actions). Three static destinations, navigated
/// through the same root-navigator path the deep
/// links use. Mobile only — the plugin no-ops on
/// desktop platforms (in-app entries remain the fallback:
/// discover page AI row, home continue rail, search tab).
/// B359 (#43): destinations are continue/search/AI assistant.
abstract final class AppShortcuts {
  static const _continue = 'shortcut_continue';
  static const _search = 'shortcut_search';
  static const _ai = 'shortcut_ai';

  static final QuickActions _actions = const QuickActions();
  static bool _initialized = false;
  static bool _ready = false;
  static String? _pendingType;

  /// Where each shortcut type lands.
  static String routeFor(String type) => switch (type) {
        _continue => '/tab/discover/cross-continue/',
        _search => '/search/',
        _ai => '/tab/discover/ai-assistant/',
        _ => '/',
      };

  static void initialize() {
    if (_initialized) return;
    _initialized = true;
    try {
      _actions.initialize((type) {
        if (_ready) {
          _open(type);
        } else {
          _pendingType = type;
        }
      });
      unawaited(
        _actions.setShortcutItems([
          ShortcutItem(
            type: _continue,
            localizedTitle: S.t('继续观看'),
            icon: 'ic_shortcut_continue',
          ),
          ShortcutItem(
            type: _search,
            localizedTitle: S.t('搜索'),
            icon: 'ic_shortcut_search',
          ),
          ShortcutItem(
            type: _ai,
            localizedTitle: S.t('AI 助手'),
            icon: 'ic_shortcut_ai',
          ),
        ]).catchError((Object e) {
          AnikumoLogger().w('Shortcuts: set items failed', error: e);
        }),
      );
    } catch (e) {
      AnikumoLogger().w('Shortcuts: initialize failed', error: e);
    }
  }

  /// Called once the shell is up (same point as the
  /// deep links' markReady): a shortcut that cold-
  /// launched the app is honored now.
  static void markReady() {
    _ready = true;
    final pending = _pendingType;
    _pendingType = null;
    if (pending != null) _open(pending);
  }

  static void _open(String type) {
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null || !navigator.mounted) return;
    if (!popForExternalNavigation(navigator)) return;
    unawaited(navigator.context.pushNamed(routeFor(type)));
  }
}
