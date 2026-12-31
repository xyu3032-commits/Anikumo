import 'package:flutter/material.dart';

import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/hotfix/hotfix_service.dart';
import 'package:anikumo/services/update/auto_updater.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

class UpdateSettingsPage extends StatefulWidget {
  const UpdateSettingsPage({super.key});

  @override
  State<UpdateSettingsPage> createState() => _UpdateSettingsPageState();
}

class _UpdateSettingsPageState extends State<UpdateSettingsPage> {
  bool _autoUpdate = GStorage.getSetting(SettingsKeys.autoUpdate);
  bool _hotfixAuto = GStorage.getSetting(SettingsKeys.hotfixAutoCheck);
  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
        title: Text(S.t('更新设置')),
        body: SettingsList(
          sections: [
            SettingsSection(
              title: Text(S.t('启动时检查更新')),
              tiles: [
                SettingsTile.switchTile(
                  leading: AnikumoIcons.update_rounded,
                  title: Text(S.t('应用更新')),
                  initialValue: _autoUpdate,
                  onToggle: (value) {
                    setState(() => _autoUpdate = value ?? !_autoUpdate);
                    GStorage.putSetting(SettingsKeys.autoUpdate, _autoUpdate);
                  },
                ),
              ],
            ),
            SettingsSection(
              title: Text(S.t('热修复')),
              bottomInfo: Text(
                S.t('热修复只更新引擎脚本与数据，程序本体问题仍需新版本'),
              ),
              tiles: [
                SettingsTile(
                  leading: AnikumoIcons.system_update_rounded,
                  title: Text(S.t('当前版本')),
                  description: Text(HotfixService.displayVersion),
                ),
                SettingsTile.switchTile(
                  leading: AnikumoIcons.update_rounded,
                  title: Text(S.t('启动时检查热修复')),
                  initialValue: _hotfixAuto,
                  onToggle: (value) {
                    setState(() => _hotfixAuto = value ?? !_hotfixAuto);
                    GStorage.putSetting(
                        SettingsKeys.hotfixAutoCheck, _hotfixAuto);
                  },
                ),
                SettingsTile(
                  leading: AnikumoIcons.system_update_rounded,
                  title: Text(S.t('立即检查热修复')),
                  onPressed: (_) async {
                    await HotfixService.checkAndApply();
                    if (mounted) setState(() {});
                  },
                ),
                SettingsTile(
                  leading: AnikumoIcons.update_rounded,
                  title: Text(S.t('回滚热修复')),
                  onPressed: (_) async {
                    await HotfixService.rollback();
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
            SettingsSection(
              title: Text(S.t('手动检查')),
              bottomInfo: Text(
                S.t('更新来源：GitHub 仓库 xyu3032-commits/Anikumo 的 Releases'),
              ),
              tiles: [
                SettingsTile(
                  leading: AnikumoIcons.system_update_rounded,
                  title: Text(S.t('检查更新')),
                  description: Text(S.t('查看 GitHub 上有没有新版本')),
                  onPressed: (_) {
                    AutoUpdater().manualCheckForUpdates();
                  },
                ),
              ],
            ),
          ],
        ),
      );
}
