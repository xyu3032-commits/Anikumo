import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/platform/app_exit.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/profile/app_profiles.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B383 (#17): long-press quick profile switch — the same
/// switch+restart flow as the profiles page, one gesture
/// from the My tab instead of digging into the page.
/// Switching still restarts the app (boxes are per-profile
/// and already open); the confirm dialog says so.
Future<void> showProfileQuickSwitch(BuildContext context) async {
  // B387 (#1): every profile-switch path is closed in
  // guest mode, long-press quick switch included.
  if (PrivacyGate.guestMode) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(S.t('访客模式下此页面已隐藏'))));
    return;
  }
  final profiles = AppProfiles.profiles;
  if (profiles.length < 2) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(S.t('还没有其他档案，先在档案切换页新建'))));
    return;
  }
  final picked = await showModalBottomSheet<AppProfile>(
    context: context,
    backgroundColor: ImmersivePalette.soft,
    // B387 (low): many profiles must scroll, not overflow.
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.85,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      S.t('快速切换档案'),
                      style: const TextStyle(
                        color: ImmersivePalette.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                for (final profile in profiles)
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Color(profile.colorValue),
                      child: Text(
                        profile.name.isEmpty ? '?' : profile.name[0],
                        style: const TextStyle(color: Colors.black87),
                      ),
                    ),
                    title: Text(
                      profile.name,
                      style: const TextStyle(color: ImmersivePalette.ink),
                    ),
                    trailing: profile.id == AppProfiles.activeId
                        ? const Icon(
                            Icons.check_rounded,
                            color: ImmersivePalette.accent,
                          )
                        : null,
                    onTap: () => Navigator.pop(sheetContext, profile),
                  ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  if (picked == null || picked.id == AppProfiles.activeId) return;
  if (!context.mounted) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => Theme(
      data: immersiveHomeTheme(Theme.of(dialogContext)),
      child: AlertDialog(
        title: Text(S.f('切换到「{}」？', [picked.name])),
        content: Text(S.t('收藏、历史、追番、阅读进度和设置都会换成这个档案的。切换需要重启应用，现在重启吗？')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('切换并重启')),
          ),
        ],
      ),
    ),
  );
  if (confirmed != true) return;
  await AppProfiles.switchTo(picked.id);
  unawaited(AppExit.quit());
}
