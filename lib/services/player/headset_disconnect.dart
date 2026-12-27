import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B357 (#34): what happens when headphones go away.
///
/// Wired unplug and Bluetooth disconnect are configured
/// separately (pause / notify only / do nothing). The
/// events come from audio_session: `devicesChanged` tells
/// wired from Bluetooth, `becomingNoisy` is the fallback
/// where device details are unavailable (kind unknown —
/// the wired policy applies, matching the historical
/// pause-on-unplug behavior). Desktop platforms expose
/// neither stream reliably, so the setting is inert there
/// and the settings copy says so.
enum HeadsetKind { wired, bluetooth, unknown }

enum DisconnectAction {
  pause('pause'),
  notify('notify'),
  none('none');

  const DisconnectAction(this.id);
  final String id;

  static DisconnectAction fromId(String? id) => switch (id) {
    'notify' => DisconnectAction.notify,
    'none' => DisconnectAction.none,
    _ => DisconnectAction.pause,
  };
}

/// Classify an audio_session device type name. Kept on
/// plain strings so the logic is testable without the
/// platform plugin types.
HeadsetKind classifyHeadsetType(String typeName) {
  final t = typeName.toLowerCase();
  if (t.contains('bluetooth')) return HeadsetKind.bluetooth;
  if (t.contains('wired') || t.contains('headset') || t.contains('usb')) {
    return HeadsetKind.wired;
  }
  return HeadsetKind.unknown;
}

/// Only output headphone-like removals count; speakers,
/// earpieces and inputs never trigger the policy.
bool isHeadphoneRemoval({required String typeName, required bool isOutput}) {
  if (!isOutput) return false;
  return classifyHeadsetType(typeName) != HeadsetKind.unknown;
}

/// B367 (#5): per-kind dedupe decision. becomingNoisy
/// ([HeadsetKind.unknown]) applies the WIRED policy, so:
/// - a wired device event after a noisy event is the same
///   unplug and is dropped;
/// - a Bluetooth device event after a noisy event is NOT
///   dropped — the Bluetooth policy has not run yet, and the
///   old single-window dedupe swallowed it for 1.5 s;
/// - a noisy event after any device event is the fallback
///   duplicate and is dropped;
/// - wired and Bluetooth events never dedupe each other
///   (two different devices can go away back to back);
/// - the same kind inside the window is a duplicate.
bool headsetDedupeAllows({
  required HeadsetKind kind,
  required Map<HeadsetKind, int> lastHandledMsByKind,
  required int nowMs,
  int windowMs = HeadsetDisconnect.dedupeWindowMs,
}) {
  bool recent(HeadsetKind k) {
    final at = lastHandledMsByKind[k];
    return at != null && nowMs - at < windowMs;
  }

  if (recent(kind)) return false;
  switch (kind) {
    case HeadsetKind.unknown:
      return !recent(HeadsetKind.wired) && !recent(HeadsetKind.bluetooth);
    case HeadsetKind.wired:
      return !recent(HeadsetKind.unknown);
    case HeadsetKind.bluetooth:
      return true;
  }
}

abstract final class HeadsetDisconnect {
  /// Dedupe window: devicesChanged and becomingNoisy can
  /// both fire for one unplug.
  static const int dedupeWindowMs = 1500;

  /// B367 (#5): how long becomingNoisy waits for a
  /// devicesChanged event to identify the device kind first,
  /// so the correct per-kind policy (and toast) wins.
  static const Duration noisyGrace = Duration(milliseconds: 350);

  static final Map<HeadsetKind, int> _lastHandledMsByKind = {};

  static DisconnectAction actionFor(HeadsetKind kind) {
    final key = kind == HeadsetKind.bluetooth
        ? SettingsKeys.headsetBluetoothDisconnectAction
        : SettingsKeys.headsetWiredDisconnectAction;
    return DisconnectAction.fromId(readSettingOrDefault(key));
  }

  /// Decide and claim the event. Returns the action to
  /// run, or null when this is a duplicate of an event
  /// already handled inside the dedupe window.
  static DisconnectAction? claim(HeadsetKind kind, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (!headsetDedupeAllows(
      kind: kind,
      lastHandledMsByKind: _lastHandledMsByKind,
      nowMs: now,
    )) {
      return null;
    }
    _lastHandledMsByKind[kind] = now;
    return actionFor(kind);
  }

  static void resetDedupeForTest() => _lastHandledMsByKind.clear();
}
