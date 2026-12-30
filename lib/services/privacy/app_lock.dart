import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/privacy/guest_exit_prompt.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/settings_keys.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 275 (#46/#47): privacy gates.
///
/// #46 app lock — when enabled, the app asks for the
/// device's biometric / PIN at cold start and again
/// after five minutes in the background. Authentication
/// is delegated entirely to the OS (local_auth); the
/// app never sees or stores a credential.
///
/// #47 guest mode — a display-only mode that hides the
/// personal surfaces (history, favorites overview,
/// continue rails) when the phone is handed to someone
/// else. Data is never touched, only hidden.
abstract final class PrivacyGate {
  static bool get appLockEnabled {
    try {
      return GStorage.getSetting(SettingsKeys.appLockEnabled);
    } catch (_) {
      return false;
    }
  }

  /// Batch 304 (#11): configurable grace — minutes in
  /// the background before the lock asks again.
  /// 0 = immediately, -1 = only at cold start.
  static int get graceMinutes {
    try {
      return GStorage.getSetting(SettingsKeys.appLockGraceMinutes);
    } catch (_) {
      return 5;
    }
  }

  /// Pure relock decision, unit-tested.
  static bool shouldRelock({
    required DateTime? backgroundedAt,
    required DateTime now,
    required int graceMinutes,
  }) {
    if (graceMinutes < 0) return false;
    if (backgroundedAt == null) return graceMinutes == 0;
    return now.difference(backgroundedAt) >=
        Duration(minutes: graceMinutes);
  }

  static bool get guestMode {
    try {
      return GStorage.getSetting(SettingsKeys.guestMode);
    } catch (_) {
      return false;
    }
  }

  /// B375: bumped whenever guest mode flips so built
  /// pages hide / restore personal surfaces at once.
  static final ValueNotifier<int> guestRevision =
      ValueNotifier<int>(0);

  static Future<void> setGuestMode(bool on) async {
    try {
      await GStorage.putSetting(SettingsKeys.guestMode, on);
      // B392 (#18): stamp / clear the guest session
      // start for the time limit.
      await GStorage.putSetting(
        SettingsKeys.guestModeStartedAtMs,
        on ? DateTime.now().millisecondsSinceEpoch : 0,
      );
    } catch (_) {}
    guestRevision.value++;
    // B387 (#7/#14): widgets/shortcuts republish (and
    // clear personal residue) on the guest flip itself.
    PrivacySpace.notifyVisibilityChanged();
  }

  static final LocalAuthentication _auth = LocalAuthentication();

  /// True when this device can authenticate at all
  /// (biometrics enrolled or a device PIN set).
  static Future<bool> canAuthenticate() async {
    try {
      return await _auth.canCheckBiometrics ||
          await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> authenticate() async {
    try {
      return await _auth.authenticate(
        localizedReason: S.t('验证身份后继续使用'),
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
    } catch (e) {
      AnikumoLogger().w('AppLock: authenticate failed', error: e);
      return false;
    }
  }
}

/// B376: whole-page guest guard for personal pages.
/// Wrap a page's build body: in guest mode the body is
/// never built (direct routes included) and an
/// unavailable notice shows instead; flipping guest
/// mode while the page is open re-evaluates at once via
/// [PrivacyGate.guestRevision].
class GuestGuard extends StatelessWidget {
  const GuestGuard({super.key, required this.title, required this.builder});

  final String title;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: PrivacyGate.guestRevision,
      builder: (context, _, child) {
        if (!PrivacyGate.guestMode) return builder(context);
        // B378: the guest placeholder wears the same
        // immersive dark theme as the pages it stands
        // in for, not the light default scaffold.
        return Theme(
          data: immersiveHomeTheme(Theme.of(context)),
          child: Builder(
            builder: (context) {
              final theme = Theme.of(context);
              return Scaffold(
                backgroundColor: ImmersivePalette.background,
                appBar: AppBar(
                  backgroundColor: ImmersivePalette.background,
                  foregroundColor: ImmersivePalette.ink,
                  title: Text(title),
                ),
                body: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.visibility_off_outlined,
                          size: 48,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          S.t('访客模式下此页面已隐藏'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: ImmersivePalette.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// The lock screen shown by the app-lock gate. One
/// button: retry authentication.
class AppLockScreen extends StatelessWidget {
  const AppLockScreen({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    // Batch 304 (#11): the lock screen wears the
    // immersive dark theme like the rest of the app.
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lock_outline,
                size: 56,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                S.t('应用已锁定'),
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                S.t('验证指纹、面容或设备密码后继续'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.outline,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: onRetry,
                child: Text(S.t('验证身份')),
              ),
              const SizedBox(height: 16),
              Text(
                S.t('忘记设备密码时只能清除应用数据后重新设置，应用内没有后门'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
          );
        },
      ),
    );
  }
}

/// Batch 275 (#46): the standalone biometric gate, used
/// when the biometric lock is on but no PIN is set (with
/// a PIN, the PIN gate itself offers the biometric
/// shortcut). Locks at cold start and again after five
/// minutes in the background.
class BiometricLockGate extends StatefulWidget {
  const BiometricLockGate({super.key, required this.child});

  final Widget child;

  @override
  State<BiometricLockGate> createState() => _BiometricLockGateState();
}

class _BiometricLockGateState extends State<BiometricLockGate>
    with WidgetsBindingObserver {
  bool _unlocked = false;
  bool _prompting = false;
  DateTime? _backgroundedAt;

  bool get _active =>
      PrivacyGate.appLockEnabled &&
      GStorage.getSetting(SettingsKeys.pinLockHash).isEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_active) _prompt();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _backgroundedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed && _active) {
      if (_unlocked &&
          PrivacyGate.shouldRelock(
            backgroundedAt: _backgroundedAt,
            now: DateTime.now(),
            graceMinutes: PrivacyGate.graceMinutes,
          )) {
        setState(() => _unlocked = false);
        PrivacySpace.notifyVisibilityChanged();
        _prompt();
      }
    }
  }

  Future<void> _prompt() async {
    if (_prompting || _unlocked) return;
    _prompting = true;
    final ok = await PrivacyGate.authenticate();
    _prompting = false;
    if (ok && mounted) {
      setState(() => _unlocked = true);
      PrivacySpace.notifyVisibilityChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_active || _unlocked) return widget.child;
    return AppLockScreen(onRetry: _prompt);
  }
}

/// B375: leaving guest mode must be verified — the whole
/// point is handing the phone over. With a privacy-space
/// PIN set, exit requires that PIN (attempt-limited via
/// [PrivacySpace.verifyPin]); without one, exit is allowed
/// only after an explicit warning that anyone holding the
/// phone can do the same. Returns true when exit may
/// proceed; the caller flips the setting.
Future<bool> confirmExitGuestMode(BuildContext context) async {
  final state = PrivacySpace.load();
  if (!state.hasPin) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: Builder(
          builder: (dialogContext) => AlertDialog(
            title: Text(S.t('退出访客模式？')),
            content: Text(
              S.t('尚未设置隐私空间 PIN，任何拿到手机的人都能退出访客模式看到你的收藏与历史。建议先在隐私空间设置 PIN。'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(S.t('继续访客模式')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(S.t('仍要退出')),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !context.mounted) return false;
    // B387 (#12): offer to export the guest list first.
    return promptGuestTempExportBeforeExit(context);
  }
  if (!await _verifyPrivacyPin(context, '输入隐私空间 PIN 退出访客模式')) {
    return false;
  }
  if (!context.mounted) return false;
  // B387 (#12): offer to export the guest list first.
  return promptGuestTempExportBeforeExit(context);
}

/// B396 (#6): changing the guest time limit / privacy
/// idle-lock settings requires the privacy PIN whenever
/// one is set — a guest (or anyone holding the unlocked
/// phone) must not relax the limits that bound them.
/// Without a PIN there is nothing to verify against, so
/// the owner outside guest mode may still change them,
/// but a guest never can.
Future<bool> confirmPrivacySettingChange(BuildContext context) async {
  if (!PrivacySpace.load().hasPin) {
    if (!PrivacyGate.guestMode) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(S.t('访客模式下不能修改此设置'))),
    );
    return false;
  }
  return _verifyPrivacyPin(context, '输入隐私空间 PIN 后修改此设置');
}

/// Shared PIN prompt: attempt-limited via
/// [PrivacySpace.verifyPin], never unlocks the privacy
/// space itself.
Future<bool> _verifyPrivacyPin(
  BuildContext context,
  String titleKey,
) async {
  final controller = TextEditingController();
  final pin = await showDialog<String>(
    context: context,
    builder: (dialogContext) => Theme(
      data: immersiveHomeTheme(Theme.of(dialogContext)),
      child: Builder(
        builder: (dialogContext) => AlertDialog(
          title: Text(S.t(titleKey)),
          content: TextField(
            controller: controller,
            obscureText: true,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: S.t('4-8 位数字 PIN')),
            onSubmitted: (v) => Navigator.pop(dialogContext, v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text),
              child: Text(S.t('确定')),
            ),
          ],
        ),
      ),
    ),
  );
  controller.dispose();
  if (pin == null || !context.mounted) return false;
  final wait = PrivacySpace.pinLockRemainingSeconds();
  if (wait > 0) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(S.f('PIN 输入错误次数过多，请 {} 秒后再试', [wait]))),
    );
    return false;
  }
  // Verifying here must not also unlock the privacy
  // space itself.
  if (await PrivacySpace.verifyPin(pin, unlock: false)) return true;
  if (context.mounted) {
    final waitAfter = PrivacySpace.pinLockRemainingSeconds();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          waitAfter > 0
              ? S.f('PIN 输入错误次数过多，请 {} 秒后再试', [waitAfter])
              : S.t('PIN 不正确'),
        ),
      ),
    );
  }
  return false;
}
