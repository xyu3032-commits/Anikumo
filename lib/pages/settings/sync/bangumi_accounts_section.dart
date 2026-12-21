import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/tonal_card.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/sync/bangumi_accounts.dart';
import 'package:anikumo/services/sync/bangumi_sync_service.dart';

/// Batch 324 (#10): multi-account management on the
/// Bangumi sync page — add / switch / delete token
/// profiles. Switching mirrors the token into the key
/// the sync service reads, then re-verifies.
class BangumiAccountsSection extends StatefulWidget {
  const BangumiAccountsSection({super.key});

  @override
  State<BangumiAccountsSection> createState() =>
      _BangumiAccountsSectionState();
}

class _BangumiAccountsSectionState extends State<BangumiAccountsSection> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    BangumiAccountsStore.ensureMigrated(S.t('默认账号'));
  }

  Future<void> _switch(BangumiAccountProfile profile) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await BangumiAccountsStore.switchTo(profile.id);
      await BangumiSyncService().ping();
      if (mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.f('已切换到账号 {}', [profile.label]),
        );
      }
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.t('账号切换失败，请检查令牌'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final labelController = TextEditingController();
    final tokenController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('添加 Bangumi 账号')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelController,
              decoration: InputDecoration(
                labelText: S.t('账号备注（可留空）'),
              ),
            ),
            TextField(
              controller: tokenController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Access Token',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('添加')),
          ),
        ],
      ),
    );
    final token = tokenController.text.trim();
    if (confirmed != true || token.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final user = await BangumiApi.getCurrentUser(accessToken: token);
      final username = user?.username?.trim() ?? '';
      if (username.isEmpty) throw StateError('invalid token');
      final label = labelController.text.trim().isEmpty
          ? username
          : labelController.text.trim();
      await BangumiAccountsStore.add(label: label, token: token);
      await BangumiSyncService().ping();
      if (mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.f('已添加账号 {}', [label]),
        );
      }
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.t('令牌验证失败，未添加'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(BangumiAccountProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('删除账号')),
        content: Text(S.f('确定删除账号 {}？', [profile.label])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await BangumiAccountsStore.remove(profile.id);
    BangumiSyncService().resetForTesting();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: BangumiAccountsStore.revision,
      builder: (context, _, _) {
        final profiles = BangumiAccountsStore.load();
        final currentId = BangumiAccountsStore.current()?.id;
        return TonalCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                leading: const Icon(AnikumoIcons.people_alt_rounded),
                title: Text(S.t('Bangumi 多账号')),
                subtitle: Text(S.t('同步使用当前账号')),
                trailing: IconButton(
                  onPressed: _busy ? null : _add,
                  icon: const Icon(AnikumoIcons.add_circle_outline_rounded),
                  tooltip: S.t('添加 Bangumi 账号'),
                ),
              ),
              if (profiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: Text(S.t('尚未添加账号')),
                ),
              for (final profile in profiles)
                ListTile(
                  leading: Icon(
                    profile.id == currentId
                        ? AnikumoIcons.check_circle_rounded
                        : AnikumoIcons.account_circle_outlined,
                  ),
                  title: Text(profile.label),
                  subtitle: profile.id == currentId
                      ? Text(S.t('当前账号'))
                      : null,
                  onTap: _busy || profile.id == currentId
                      ? null
                      : () => _switch(profile),
                  trailing: IconButton(
                    onPressed: _busy ? null : () => _delete(profile),
                    icon: const Icon(AnikumoIcons.delete_outline_rounded),
                    tooltip: S.t('删除账号'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
