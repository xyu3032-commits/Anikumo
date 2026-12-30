import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/guest_time_limit.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B392 (#18): when the guest-mode time limit expires,
/// this gate covers the app with a PIN-gated exit
/// screen. The guest cannot dismiss it or keep using
/// the app; leaving guest mode goes through
/// [confirmExitGuestMode] (privacy PIN, or the explicit
/// no-PIN warning). Checks every 20 seconds and on
/// every guest-mode flip.
class GuestTimeLimitGate extends StatefulWidget {
  const GuestTimeLimitGate({super.key, required this.child});

  final Widget child;

  @override
  State<GuestTimeLimitGate> createState() => _GuestTimeLimitGateState();
}

class _GuestTimeLimitGateState extends State<GuestTimeLimitGate> {
  Timer? _timer;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    PrivacyGate.guestRevision.addListener(_check);
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _check());
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    PrivacyGate.guestRevision.removeListener(_check);
    super.dispose();
  }

  Future<void> _check() async {
    if (!PrivacyGate.guestMode) {
      if (_expired && mounted) setState(() => _expired = false);
      return;
    }
    await GuestTimeLimit.stampIfMissing();
    final expired = GuestTimeLimit.expiredNow;
    if (expired != _expired && mounted) {
      setState(() => _expired = expired);
    }
  }

  Future<void> _exit() async {
    if (!await confirmExitGuestMode(context)) return;
    await PrivacyGate.setGuestMode(false);
    if (mounted) setState(() => _expired = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!_expired || !PrivacyGate.guestMode) return widget.child;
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
                      Icons.timer_off_outlined,
                      size: 56,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      S.t('访客模式时间已到'),
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      S.t('输入隐私空间 PIN 退出访客模式后继续使用'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _exit,
                      child: Text(S.t('退出访客模式')),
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
