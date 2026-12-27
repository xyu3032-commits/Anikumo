import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/device.dart';

/// B325 #13 + B350 (#8): desktop playback hotkeys.
///
/// Windows registers real OS-global hotkeys via
/// RegisterHotKey (runner MethodChannel), so combos work
/// while another app has focus. macOS/Linux have no
/// native registration yet and stay app-wide in the
/// foreground window — stated in settings UI. Actions
/// dispatch to whichever player is currently mounted;
/// with no player active the combo is ignored.
abstract final class DesktopHotkeyActions {
  static const playOrPause = 'playorpause';
  static const next = 'next';
  static const volumeUp = 'volumeup';
  static const volumeDown = 'volumedown';
  static const toggleMute = 'togglemute';

  static const all = [playOrPause, next, volumeUp, volumeDown, toggleMute];

  static const defaultBindings = <String, String>{
    playOrPause: 'ctrl+alt+space',
    next: 'ctrl+alt+n',
    volumeUp: 'ctrl+alt+arrow up',
    volumeDown: 'ctrl+alt+arrow down',
    toggleMute: 'ctrl+alt+m',
  };
}

/// Combo strings are lowercase `modifier+...+key`, e.g. `ctrl+alt+n`.
/// Modifiers: ctrl, alt, shift, meta (order normalized as listed).
abstract final class DesktopHotkeyCombo {
  static const modifiers = ['ctrl', 'alt', 'shift', 'meta'];

  static String? normalize(String raw) {
    final parts = [
      for (final p in raw.toLowerCase().split('+'))
        if (p.trim().isNotEmpty) p.trim(),
    ];
    if (parts.isEmpty) return null;
    final key = parts.last;
    if (modifiers.contains(key)) return null;
    final mods = parts.sublist(0, parts.length - 1);
    if (mods.any((m) => !modifiers.contains(m))) return null;
    // A bare key would hijack normal typing/navigation app-wide.
    if (mods.isEmpty) return null;
    final ordered = [
      for (final m in modifiers)
        if (mods.contains(m)) m,
    ];
    return [...ordered, key].join('+');
  }

  static String fromEvent(KeyEvent event, {required Set<String> pressedMods}) {
    final label = event.logicalKey.keyLabel.isNotEmpty
        ? event.logicalKey.keyLabel
        : event.logicalKey.debugName ?? '';
    final key = label.trim().toLowerCase() == ''
        ? ''
        : (label == ' ' ? 'space' : label.trim().toLowerCase());
    if (key.isEmpty) return '';
    return normalize([...pressedMods, key].join('+')) ?? '';
  }

  /// Returns the action already bound to [combo], or null.
  static String? conflict(
    Map<String, String> bindings,
    String combo, {
    String? exceptAction,
  }) {
    final normalized = normalize(combo);
    if (normalized == null) return null;
    for (final entry in bindings.entries) {
      if (entry.key == exceptAction) continue;
      if (normalize(entry.value) == normalized) return entry.key;
    }
    return null;
  }

  static String encodeBindings(Map<String, String> bindings) =>
      jsonEncode(bindings);

  static Map<String, String> decodeBindings(String raw) {
    final result = {...DesktopHotkeyActions.defaultBindings};
    if (raw.trim().isEmpty) return result;
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map) {
        for (final action in DesktopHotkeyActions.all) {
          final value = parsed[action];
          if (value is String && normalize(value) != null) {
            result[action] = normalize(value)!;
          }
        }
      }
    } catch (_) {}
    return result;
  }
}

/// B350 (#8): combo -> Win32 (modifiers, virtual-key).
/// Modifier bits: MOD_ALT 1, MOD_CONTROL 2, MOD_SHIFT 4,
/// MOD_WIN 8. Null for keys we cannot map natively (the
/// app-wide handler still covers those in-foreground).
(int, int)? windowsHotkeySpec(String combo) {
  final normalized = DesktopHotkeyCombo.normalize(combo);
  if (normalized == null) return null;
  final parts = normalized.split('+');
  var mods = 0;
  for (final mod in parts.sublist(0, parts.length - 1)) {
    mods |= switch (mod) {
      'alt' => 1,
      'ctrl' => 2,
      'shift' => 4,
      'meta' => 8,
      _ => 0,
    };
  }
  final key = parts.last;
  final vk = switch (key) {
    'space' => 0x20,
    'arrow up' => 0x26,
    'arrow down' => 0x28,
    'arrow left' => 0x25,
    'arrow right' => 0x27,
    'enter' => 0x0D,
    'escape' => 0x1B,
    'tab' => 0x09,
    _ => null,
  };
  if (vk != null) return (mods, vk);
  if (key.length == 1) {
    final code = key.toUpperCase().codeUnitAt(0);
    if ((code >= 0x41 && code <= 0x5A) || (code >= 0x30 && code <= 0x39)) {
      return (mods, code);
    }
    return null;
  }
  final f = RegExp(r'^f(\d{1,2})$').firstMatch(key);
  if (f != null) {
    final n = int.parse(f.group(1)!);
    if (n >= 1 && n <= 24) return (mods, 0x6F + n);
  }
  return null;
}

class DesktopGlobalHotkeys {
  DesktopGlobalHotkeys._();
  static final DesktopGlobalHotkeys instance = DesktopGlobalHotkeys._();

  final ValueNotifier<int> revision = ValueNotifier(0);
  static const _nativeChannel = MethodChannel('com.anikumo.app/hotkeys');

  /// True once Windows accepted at least one OS-global
  /// registration; settings UI states the real scope.
  bool nativeGlobalActive = false;
  bool get nativeGlobalSupported => Platform.isWindows;
  final Map<String, FutureOr<void> Function()> _activeActions = {};
  bool _installed = false;

  bool get supported => isDesktop();

  bool get enabled {
    if (!supported) return false;
    try {
      return GStorage.getSetting(SettingsKeys.desktopGlobalHotkeysEnabled);
    } catch (_) {
      return false;
    }
  }

  Map<String, String> get bindings {
    try {
      return DesktopHotkeyCombo.decodeBindings(
        GStorage.getSetting(SettingsKeys.desktopGlobalHotkeyBindings),
      );
    } catch (_) {
      return {...DesktopHotkeyActions.defaultBindings};
    }
  }

  Future<void> setEnabled(bool value) async {
    try {
      await GStorage.putSetting(
        SettingsKeys.desktopGlobalHotkeysEnabled,
        value,
      );
    } catch (e) {
      AnikumoLogger().w('Hotkeys: save enabled failed', error: e);
    }
    revision.value++;
    unawaited(_syncNative());
  }

  /// B350 (#8): (re)registers OS-global hotkeys on
  /// Windows; unregisters when disabled. Failures (combo
  /// taken by another app) leave the app-wide handler as
  /// the fallback and flip [nativeGlobalActive] off.
  Future<void> _syncNative() async {
    if (!nativeGlobalSupported) return;
    try {
      if (!enabled) {
        await _nativeChannel.invokeMethod('unregisterAll');
        nativeGlobalActive = false;
        return;
      }
      final specs = <Map<String, Object>>[];
      var id = 1;
      for (final entry in bindings.entries) {
        final spec = windowsHotkeySpec(entry.value);
        if (spec == null) continue;
        specs.add({
          'id': id++,
          'action': entry.key,
          'modifiers': spec.$1,
          'vk': spec.$2,
        });
      }
      final registered = await _nativeChannel.invokeMethod<int>(
        'registerAll',
        specs,
      );
      nativeGlobalActive = (registered ?? 0) > 0;
    } catch (e) {
      nativeGlobalActive = false;
      AnikumoLogger().w('Hotkeys: native register failed', error: e);
    }
    revision.value++;
  }

  void _dispatch(String action) {
    final fn = _activeActions[action];
    if (fn == null) return;
    unawaited(
      Future.sync(fn).catchError((Object e) {
        AnikumoLogger().w('Hotkeys: action failed', error: e);
      }),
    );
  }

  /// Returns the conflicting action name, or null on success/invalid
  /// distinguished by [DesktopHotkeyCombo.normalize] beforehand.
  Future<String?> rebind(String action, String combo) async {
    final normalized = DesktopHotkeyCombo.normalize(combo);
    if (normalized == null) return action;
    final current = bindings;
    final clash = DesktopHotkeyCombo.conflict(
      current,
      normalized,
      exceptAction: action,
    );
    if (clash != null) return clash;
    current[action] = normalized;
    try {
      await GStorage.putSetting(
        SettingsKeys.desktopGlobalHotkeyBindings,
        DesktopHotkeyCombo.encodeBindings(current),
      );
    } catch (e) {
      AnikumoLogger().w('Hotkeys: save bindings failed', error: e);
    }
    revision.value++;
    unawaited(_syncNative());
    return null;
  }

  /// Called by the mounted player; returns an unregister callback.
  VoidCallback registerPlayerActions(
    Map<String, FutureOr<void> Function()> actions,
  ) {
    final registered = <String, FutureOr<void> Function()>{};
    for (final name in DesktopHotkeyActions.all) {
      final action = actions[name];
      if (action != null) {
        _activeActions[name] = action;
        registered[name] = action;
      }
    }
    return () {
      registered.forEach((name, action) {
        if (_activeActions[name] == action) _activeActions.remove(name);
      });
    };
  }

  void install() {
    if (_installed || !supported) return;
    _installed = true;
    HardwareKeyboard.instance.addHandler(_handle);
    if (nativeGlobalSupported) {
      _nativeChannel.setMethodCallHandler((call) async {
        if (call.method == 'onHotkey' && enabled) {
          final action = call.arguments;
          if (action is String) _dispatch(action);
        }
        return null;
      });
      unawaited(_syncNative());
    }
  }

  bool _handle(KeyEvent event) {
    if (!enabled || event is! KeyDownEvent) return false;
    // Never steal keys from text fields.
    final focus = FocusManager.instance.primaryFocus;
    final focusContext = focus?.context;
    if (focusContext != null &&
        (focusContext.widget is EditableText ||
            focusContext.findAncestorWidgetOfExactType<EditableText>() !=
                null)) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    final mods = <String>{
      if (keyboard.isControlPressed) 'ctrl',
      if (keyboard.isAltPressed) 'alt',
      if (keyboard.isShiftPressed) 'shift',
      if (keyboard.isMetaPressed) 'meta',
    };
    if (mods.isEmpty) return false;
    final combo = DesktopHotkeyCombo.fromEvent(event, pressedMods: mods);
    if (combo.isEmpty) return false;
    for (final entry in bindings.entries) {
      if (entry.value == combo) {
        if (!_activeActions.containsKey(entry.key)) return false;
        _dispatch(entry.key);
        return true;
      }
    }
    return false;
  }
}
