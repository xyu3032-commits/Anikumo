import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/profile/github_sync.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import '../../utils/error_message.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/date_time.dart';

/// Batch 257: the user-center entry — one avatar button
/// in every zone's top-right corner, opening a small
/// menu （个人信息 / 设置 / 立即同步 / 本地备份与恢复）.
/// The avatar is the connected GitHub account's picture
/// when there is one; the profile page behind 个人信息
/// hosts sign-in, the display name and the linked
/// accounts.

class UserCenterAvatarButton extends StatelessWidget {
  const UserCenterAvatarButton({super.key});

  @override
  Widget build(BuildContext context) {
    final avatar = GithubSync.avatarUrl;
    return IconButton(
      tooltip: S.t('用户中心'),
      onPressed: () => showUserCenterMenu(context),
      icon: avatar.isEmpty
          ? const Icon(AnikumoIcons.account_circle_outlined)
          : ClipOval(
              child: Image.network(
                avatar,
                width: 26,
                height: 26,
                // B348b: GitHub avatars are 460px+; decode at 26dp.
                cacheWidth: (26 * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                fit: BoxFit.cover,
                // B347: themed placeholder, no white flash.
                loadingBuilder: (context, child, progress) => progress == null
                    ? child
                    : Container(
                        width: 26,
                        height: 26,
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                      ),
                errorBuilder: (_, _, _) =>
                    const Icon(AnikumoIcons.account_circle_outlined),
              ),
            ),
    );
  }
}

/// Runs one GitHub sync with the pull-confirmation
/// dialog and result toasts. Shared by the user-center
/// menu and the profile page.
Future<void> runGithubSync(BuildContext context) async {
  if (!GithubSync.connected) {
    AnikumoDialog.showToast(
      context: context,
      message: S.t('请先在个人信息里登录 GitHub'),
    );
    return;
  }
  if (GithubSync.syncRepo.isEmpty) {
    AnikumoDialog.showToast(
      context: context,
      message: S.t('请先在个人信息里选择或创建同步仓库'),
    );
    return;
  }
  try {
    final outcome = await GithubSync.syncNow(
      confirmPull: (remoteAt) async {
        if (!context.mounted) return false;
        final ok = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => Theme(
            data: immersiveHomeTheme(Theme.of(dialogContext)),
            child: AlertDialog(
              title: Text(S.t('云端数据较新')),
              content: Text(
                S.f(
                  '云端仓库里的备份（{}）与这台设备上次同步的版本不同。'
                  '继续将用云端数据覆盖本机的收藏、历史与进度，本机未同步的改动会丢失。',
                  [remoteAt.toLocal()],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: Text(S.t('先不拉取')),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: Text(S.t('拉取并覆盖')),
                ),
              ],
            ),
          ),
        );
        return ok ?? false;
      },
    );
    if (context.mounted) {
      AnikumoDialog.showToast(context: context, message: outcome);
    }
  } on GithubSyncException catch (e) {
    if (context.mounted) {
      AnikumoDialog.showToast(context: context, message: e.message);
    }
  } catch (e) {
    if (context.mounted) {
      AnikumoDialog.showToast(
        context: context,
        message: S.f('同步失败：{}', [friendlyError(e)]),
      );
    }
  }
}

void showUserCenterMenu(BuildContext context) {
  final displayName = GStorage.getSetting(SettingsKeys.profileDisplayName);
  final ghName = GithubSync.username;
  final lastSync = GithubSync.lastSyncAt;
  // B378: profile entry sheet — immersive dark like the
  // pages behind it (only colours/theme, same structure).
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    builder: (sheetContext) {
      void go(String route) {
        Navigator.of(sheetContext).pop();
        context.pushNamed(route);
      }

      return Theme(
        data: immersiveHomeTheme(Theme.of(sheetContext)),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(AnikumoIcons.account_circle_outlined),
                title: Text(
                  displayName.isNotEmpty
                      ? displayName
                      : (ghName.isNotEmpty ? ghName : S.t('用户中心')),
                ),
                subtitle: Text(
                  ghName.isNotEmpty
                      ? S.f('GitHub @{}{}', [
                          ghName,
                          formatLastSyncIso(lastSync) != null
                              ? S.f(' · 上次同步 {}', [
                                  formatLastSyncIso(lastSync),
                                ])
                              : '',
                        ])
                      : S.t('尚未登录 GitHub'),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(AnikumoIcons.person_outline_rounded),
                title: Text(S.t('个人信息')),
                onTap: () => go('/profile'),
              ),
              ListTile(
                leading: const Icon(AnikumoIcons.settings_rounded),
                title: Text(S.t('设置')),
                onTap: () => go('/settings'),
              ),
              ListTile(
                leading: const Icon(AnikumoIcons.sync_rounded),
                title: Text(S.t('立即同步')),
                subtitle: Text(S.t('与 GitHub 仓库对账：远端较新先拉取，否则推送本机')),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  runGithubSync(context);
                },
              ),
              ListTile(
                leading: const Icon(AnikumoIcons.backup_outlined),
                title: Text(S.t('本地备份与恢复')),
                onTap: () => go('/settings/toolbox/backup'),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => go('/profile/about-sync'),
                  child: Text(S.t('同步怎么运作？有没有风险？')),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );
}
