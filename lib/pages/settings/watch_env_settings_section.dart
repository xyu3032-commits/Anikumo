import 'package:flutter/material.dart';

import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/manga/cross_media.dart';
import 'package:anikumo/services/search/search_zone_weights.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B357 (#34/#35/#36): headphone-disconnect behavior,
/// split-screen toggle and aggregated-search zone
/// weights. Watch-environment presets (#33) live in the
/// player itself; this section only points there.
class WatchEnvSettingsSection extends StatefulWidget {
  const WatchEnvSettingsSection({super.key});

  @override
  State<WatchEnvSettingsSection> createState() =>
      _WatchEnvSettingsSectionState();
}

class _WatchEnvSettingsSectionState extends State<WatchEnvSettingsSection> {
  Map<String, String> get _disconnectOptions => {
    'pause': S.t('自动暂停'),
    'notify': S.t('只提示不暂停'),
    'none': S.t('什么都不做'),
  };

  Widget _disconnectTile(String title, SettingKey<String> key) {
    return SettingsDropdownTile<String>(
      leading: Icons.headphones_rounded,
      title: Text(title),
      value: readSettingOrDefault(key),
      options: _disconnectOptions,
      fallbackLabel: S.t('自动暂停'),
      onChanged: (value) async {
        await GStorage.putSetting(key, value);
        setState(() {});
      },
    );
  }

  Widget _weightTile(CrossSearchMode mode, Map<CrossSearchMode, int> weights) {
    return SettingsDropdownTile<int>(
      leading: Icons.sort_rounded,
      title: Text(S.f('{}搜索权重', [S.t(mode.label)])),
      value: weights[mode] ?? SearchZoneWeights.defaultWeight,
      options: {0: S.t('靠后'), 1: S.t('默认'), 2: S.t('靠前'), 3: S.t('最前')},
      fallbackLabel: S.t('默认'),
      onChanged: (value) async {
        await SearchZoneWeights.save({...weights, mode: value});
        setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final splitEnabled = readSettingOrDefault(SettingsKeys.splitScreenEnabled);
    final weights = SearchZoneWeights.load();
    return Column(
      children: [
        SettingsSection(
          title: Text(S.t('观影环境与耳机')),
          tiles: [
            SettingsTile(
              leading: Icons.weekend_rounded,
              title: Text(S.t('观影环境预设')),
              description: Text(S.t('在播放页点沙发图标切换影院/通勤/睡前或自定义预设')),
              onPressed: (_) {},
            ),
            _disconnectTile(
              S.t('有线耳机拔出时'),
              SettingsKeys.headsetWiredDisconnectAction,
            ),
            _disconnectTile(
              S.t('蓝牙耳机断开时'),
              SettingsKeys.headsetBluetoothDisconnectAction,
            ),
            SettingsTile(
              leading: Icons.info_outline_rounded,
              title: Text(S.t('耳机断开检测说明')),
              description: Text(
                S.t('仅 Android / iOS 能检测耳机断开；桌面端系统不提供此事件，此设置不生效'),
              ),
              onPressed: (_) {},
            ),
          ],
        ),
        SettingsSection(
          title: Text(S.t('分屏与搜索排序')),
          tiles: [
            SettingsTile.switchTile(
              leading: Icons.view_column_rounded,
              title: Text(S.t('宽屏分屏播放')),
              description: Text(S.t('平板/折叠屏展开时播放与详情并排显示；小窗可拖动缩放')),
              initialValue: splitEnabled,
              onToggle: (value) async {
                await GStorage.putSetting<bool>(
                  SettingsKeys.splitScreenEnabled,
                  value ?? !splitEnabled,
                );
                setState(() {});
              },
            ),
            for (final mode in const [
              CrossSearchMode.anime,
              CrossSearchMode.manga,
              CrossSearchMode.novel,
              CrossSearchMode.film,
            ])
              _weightTile(mode, weights),
          ],
        ),
      ],
    );
  }
}
