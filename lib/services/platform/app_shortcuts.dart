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

  /// B384 (#22): dynamic recent-work shortcuts.
  static const recentPrefix = 'shortcut_recent_';
  static String _recentSignature = '';

  static final QuickActions _actions = const QuickActions();
  static bool _initialized = false;
  static bool _ready = false;
  static String? _pendingType;

  /// Where each shortcut type lands.
  static String routeFor(String type) => switch (type) {
    _continue => '/tab/discover/cross-continue/',
    _search => '/search/',
    _ai => '/tab/discover/ai-assistant/',
    // Recent-work shortcuts land on the continue
    // list headed by that work (entries carry no
    // serializable route of their own).
    _ when type.startsWith(recentPrefix) => '/tab/discover/cross-continue/',
    _ => '/',
  };

  /// Pure item shaping, unit-tested: static entries
  /// plus up to two recent works, titles trimmed and
  /// capped so the launcher menu stays readable.
  static List<({String type, String title})> shortcutSpecs(
    List<String> recentTitles,
  ) {
    final seen = <String>{};
    final recent = <({String type, String title})>[];
    for (final raw in recentTitles) {
      final title = raw.trim();
      if (title.isEmpty || !seen.add(title)) continue;
      recent.add((
        type: '$recentPrefix${recent.length}',
        title: title.length > 24 ? '${title.substring(0, 24)}…' : title,
      ));
      if (recent.length >= 2) break;
    }
    return [
      (type: _continue, title: S.t('继续观看')),
      ...recent,
      (type: _search, title: S.t('搜索')),
      (type: _ai, title: S.t('AI 助手')),
    ];
  }

  static String _iconFor(String type) => switch (type) {
    _search => 'ic_shortcut_search',
    _ai => 'ic_shortcut_ai',
    _ => 'ic_shortcut_continue',
  };

  /// Republishes launcher shortcuts with the freshest
  /// recent works. Signature-deduped; failure-silent
  /// (desktop platforms no-op in the plugin).
  static Future<void> refreshRecentWorks(List<String> titles) async {
    final specs = shortcutSpecs(titles);
    final signature = specs.map((e) => '${e.type}:${e.title}').join('|');
    if (signature == _recentSignature) return;
    _recentSignature = signature;
    try {
      await _actions.setShortcutItems([
        for (final spec in specs)
          ShortcutItem(
            type: spec.type,
            localizedTitle: spec.title,
            icon: _iconFor(spec.type),
          ),
      ]);
    } catch (e) {
      AnikumoLogger().w('Shortcuts: refresh failed', error: e);
    }
  }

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
      unawaited(refreshRecentWorks(const []));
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
