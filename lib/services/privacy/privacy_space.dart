import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:crypto/crypto.dart';

import 'package:anikumo/services/collect/collect_groups.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B372 (#27): privacy space — chosen works / collect
/// groups stay out of every list until the user unlocks
/// with a PIN (or device biometrics where available;
/// the page says so honestly). Only a salted SHA-256
/// of the PIN is stored, never the PIN itself. Hiding
/// is display-only: data, progress and sync untouched.
/// Unlock lasts for the app session.
class PrivacySpaceState {
  PrivacySpaceState({
    Set<String>? hiddenKeys,
    Set<String>? hiddenGroupIds,
    this.pinHash = '',
    this.pinSalt = '',
    this.pinFailCount = 0,
    this.pinLockLevel = 0,
    this.pinLockUntilMs = 0,
  })  : hiddenKeys = hiddenKeys ?? {},
        hiddenGroupIds = hiddenGroupIds ?? {};

  /// 'zone:id' item keys (same shape as collect groups).
  final Set<String> hiddenKeys;
  final Set<String> hiddenGroupIds;
  String pinHash;
  String pinSalt;

  /// B375: PIN attempt limiter state, persisted with the
  /// space so restarting the app does not reset the wait.
  int pinFailCount;
  int pinLockLevel;
  int pinLockUntilMs;

  bool get hasPin => pinHash.isNotEmpty;
  bool get hasHidden => hiddenKeys.isNotEmpty || hiddenGroupIds.isNotEmpty;

  String encode() => jsonEncode({
        'keys': hiddenKeys.toList(),
        'groups': hiddenGroupIds.toList(),
        'pinHash': pinHash,
        'pinSalt': pinSalt,
        'pinFailCount': pinFailCount,
        'pinLockLevel': pinLockLevel,
        'pinLockUntilMs': pinLockUntilMs,
      });

  /// B376: per-field isolation — one malformed field
  /// (a string where a list belongs, a numeric PIN hash,
  /// a non-numeric counter) drops only itself instead of
  /// wiping the PIN, the hidden set and the attempt
  /// limiter in one cast failure. Only a wholly
  /// unreadable document reads as empty.
  static PrivacySpaceState decode(String raw) {
    if (raw.isEmpty) return PrivacySpaceState();
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return PrivacySpaceState();
    }
    if (decoded is! Map) return PrivacySpaceState();
    final j = decoded;
    Set<String> setOf(Object? v) => v is List
        ? {
            for (final x in v)
              if (x is String || x is num) '$x',
          }
        : {};
    String strOf(Object? v) => v is String ? v : '';
    int intOf(Object? v) =>
        v is num ? v.toInt() : (v is String ? int.tryParse(v) ?? 0 : 0);
    return PrivacySpaceState(
      hiddenKeys: setOf(j['keys']),
      hiddenGroupIds: setOf(j['groups']),
      pinHash: strOf(j['pinHash']),
      pinSalt: strOf(j['pinSalt']),
      pinFailCount: intOf(j['pinFailCount']),
      pinLockLevel: intOf(j['pinLockLevel']),
      pinLockUntilMs: intOf(j['pinLockUntilMs']),
    );
  }
}

String hashPrivacyPin(String pin, String salt) =>
    sha256.convert(utf8.encode('$salt:$pin')).toString();

bool isValidPrivacyPin(String pin) =>
    pin.length >= 4 && pin.length <= 8 && int.tryParse(pin) != null;

/// B375: shared PIN lockout schedule — after
/// [pinMaxFailures] wrong tries the pad locks for
/// 30s, doubling per lockout level, capped at 30min.
const int pinMaxFailures = 5;
Duration pinLockoutForLevel(int level) {
  final seconds = 30 << level.clamp(0, 6);
  return Duration(seconds: seconds > 1800 ? 1800 : seconds);
}

abstract final class PrivacySpace {
  static bool _unlocked = false;
  static bool get unlocked => _unlocked;

  /// B375: bumped on lock / unlock / hidden-set change so
  /// already-built lists re-filter immediately instead of
  /// showing hidden works until the page is reopened.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// B387 (#7/#14): fired on every visibility change
  /// (lock / unlock / hidden-set edit, guest flip, app
  /// lock) so home-screen widgets and launcher shortcuts
  /// republish at once and never keep personal titles
  /// from before the switch. Registered by the shell;
  /// kept as a plain callback so this layer does not
  /// import the widget publisher.
  static void Function()? onVisibilityChanged;

  static void notifyVisibilityChanged() {
    try {
      onVisibilityChanged?.call();
    } catch (_) {}
  }

  static void _bump({bool visibility = true}) {
    revision.value++;
    if (visibility) notifyVisibilityChanged();
  }

  static void lock() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (!_unlocked) return;
    _unlocked = false;
    _bump();
  }

  /// B392 (#17): foreground idle auto-lock. While the
  /// space is unlocked, [idleLockMinutes] of no pointer
  /// activity relocks it (0 = off, the default). The
  /// shell reports activity via [noteActivity]; unlock
  /// and activity (re)arm the timer.
  static Timer? _idleTimer;
  static DateTime? _lastActivityAt;

  static int get idleLockMinutes {
    try {
      return readSettingOrDefault(SettingsKeys.privacyIdleLockMinutes);
    } catch (_) {
      return 0;
    }
  }

  /// Pure idle decision, unit-tested.
  static bool shouldIdleLock({
    required DateTime? lastActivityAt,
    required DateTime now,
    required int idleMinutes,
  }) {
    if (idleMinutes <= 0 || lastActivityAt == null) return false;
    return now.difference(lastActivityAt) >=
        Duration(minutes: idleMinutes);
  }

  static void noteActivity() {
    if (!_unlocked) return;
    _lastActivityAt = DateTime.now();
    _armIdleTimer();
  }

  static void _armIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
    final minutes = idleLockMinutes;
    if (!_unlocked || minutes <= 0) return;
    _lastActivityAt ??= DateTime.now();
    _idleTimer = Timer(Duration(minutes: minutes), () {
      if (shouldIdleLock(
        lastActivityAt: _lastActivityAt,
        now: DateTime.now(),
        idleMinutes: idleLockMinutes,
      )) {
        lock();
      } else if (_unlocked) {
        _armIdleTimer();
      }
    });
  }

  static PrivacySpaceState load() {
    try {
      return PrivacySpaceState.decode(
        GStorage.getSetting(SettingsKeys.privacySpaceJson),
      );
    } catch (_) {
      return PrivacySpaceState();
    }
  }

  static Future<void> save(PrivacySpaceState state) async {
    // B387: only a hidden-set change is a visibility
    // change; PIN attempt bookkeeping saves must not
    // republish widgets (calendar refetch) per try.
    final before = load();
    final visibilityChanged =
        before.hiddenKeys.length != state.hiddenKeys.length ||
        !before.hiddenKeys.containsAll(state.hiddenKeys) ||
        before.hiddenGroupIds.length != state.hiddenGroupIds.length ||
        !before.hiddenGroupIds.containsAll(state.hiddenGroupIds);
    try {
      await GStorage.putSetting(
        SettingsKeys.privacySpaceJson,
        state.encode(),
      );
    } catch (_) {}
    _bump(visibility: visibilityChanged);
  }

  /// Seconds left on the PIN lockout, 0 when entry is open.
  static int pinLockRemainingSeconds({DateTime? now}) {
    final until = load().pinLockUntilMs;
    if (until <= 0) return 0;
    final left =
        until - (now ?? DateTime.now()).millisecondsSinceEpoch;
    return left <= 0 ? 0 : (left / 1000).ceil();
  }

  /// B376: async so the attempt-state save is awaited —
  /// a fire-and-forget write could land after a later
  /// save and resurrect a stale fail count / lockout.
  static Future<bool> verifyPin(String pin, {bool unlock = true}) async {
    final state = load();
    if (!state.hasPin) return false;
    if (pinLockRemainingSeconds() > 0) return false;
    final ok = hashPrivacyPin(pin, state.pinSalt) == state.pinHash;
    if (ok) {
      state.pinFailCount = 0;
      state.pinLockLevel = 0;
      state.pinLockUntilMs = 0;
      await save(state);
      if (unlock) {
        _unlocked = true;
        _lastActivityAt = DateTime.now();
        _armIdleTimer();
        _bump();
      }
    } else {
      state.pinFailCount++;
      if (state.pinFailCount >= pinMaxFailures) {
        state.pinLockUntilMs = DateTime.now()
            .add(pinLockoutForLevel(state.pinLockLevel))
            .millisecondsSinceEpoch;
        state.pinLockLevel++;
        state.pinFailCount = 0;
      }
      await save(state);
    }
    return ok;
  }

  static void markUnlocked() {
    if (_unlocked) return;
    _unlocked = true;
    _lastActivityAt = DateTime.now();
    _armIdleTimer();
    _bump();
  }

  /// B375: minutes in the background before an unlocked
  /// space relocks (0 = immediately, -1 = session only).
  /// Default 5 via the setting's own default.
  static int get relockMinutes {
    try {
      return GStorage.getSetting(SettingsKeys.privacyRelockMinutes);
    } catch (_) {
      return 5;
    }
  }

  /// Snapshot checker for list filtering: loads the hidden
  /// set and group membership once instead of per item.
  static bool Function(String itemKey) hiddenChecker() {
    if (_unlocked) return (_) => false;
    final state = load();
    if (!state.hasHidden) return (_) => false;
    final groups = state.hiddenGroupIds.isEmpty
        ? null
        : CollectGroupsState.load();
    return (itemKey) {
      if (state.hiddenKeys.contains(itemKey)) return true;
      if (groups == null) return false;
      final mine = groups.groupOf[itemKey] ?? const [];
      return mine.any(state.hiddenGroupIds.contains);
    };
  }

  /// True when [itemKey] must stay out of lists now:
  /// hidden directly or via a hidden group, and the
  /// space is locked. No PIN set = nothing can be
  /// hidden effectively (page forces PIN first).
  static bool isHiddenKey(String itemKey, {CollectGroupsState? groups}) {
    if (_unlocked) return false;
    final state = load();
    if (!state.hasHidden) return false;
    if (state.hiddenKeys.contains(itemKey)) return true;
    if (state.hiddenGroupIds.isEmpty) return false;
    final g = groups ?? CollectGroupsState.load();
    final mine = g.groupOf[itemKey] ?? const [];
    return mine.any(state.hiddenGroupIds.contains);
  }

  static bool isHiddenGroup(String groupId) =>
      !_unlocked && load().hiddenGroupIds.contains(groupId);

  /// B387 (#13): disguise state shared by every surface
  /// that names the privacy space (My entry, landing
  /// page title, settings tiles, command palette).
  static bool get disguiseEnabled {
    try {
      return readSettingOrDefault(SettingsKeys.privacyDisguiseEnabled);
    } catch (_) {
      return false;
    }
  }

  /// Custom disguise name, '' = the default plain name.
  static String get disguiseName {
    try {
      return readSettingOrDefault(SettingsKeys.privacyDisguiseName).trim();
    } catch (_) {
      return '';
    }
  }
}
