import 'package:flutter/material.dart';

import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/low_battery.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B373 (#29/#31): voice-control toggle (default off)
/// and low-battery playback mode configuration.
class VoiceBatterySettingsSection extends StatefulWidget {
  const VoiceBatterySettingsSection({super.key});

  @override
  State<VoiceBatterySettingsSection> createState() =>
      _VoiceBatterySettingsSectionState();
}

class _VoiceBatterySettingsSectionState
    extends State<VoiceBatterySettingsSection> {
  Widget _switch(
    IconData icon,
    String title,
    String description,
    SettingKey<bool> key,
  ) {
    return SettingsTile.switchTile(
      leading: icon,
      title: Text(title),
      description: Text(description),
      initialValue: readSettingOrDefault(key),
      onToggle: (value) async {
        await GStorage.putSetting(key, value ?? !readSettingOrDefault(key));
        if (mounted) setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final lowEnabled = readSettingOrDefault(SettingsKeys.lowBatteryEnabled);
    return SettingsSection(
      title: Text(S.t('语音与电量')),
      tiles: [
        _switch(
          Icons.mic_rounded,
          S.t('语音控制播放'),
          S.t('播放页显示麦克风入口，声控暂停/快进/下一集/音量；默认关'),
          SettingsKeys.voiceControlEnabled,
        ),
        _switch(
          Icons.battery_alert_rounded,
          S.t('低电量模式'),
          LowBattery.supported
              ? S.t('电量低于阈值且未充电时自动省电，充电后恢复')
              : S.t('当前平台读不到电量，低电量模式不会触发'),
          SettingsKeys.lowBatteryEnabled,
        ),
        if (lowEnabled) ...[
          SettingsDropdownTile<int>(
            leading: Icons.battery_2_bar_rounded,
            title: Text(S.t('低电量阈值')),
            description: Text(S.t('电量不高于此值时进入低电量模式')),
            value: readSettingOrDefault(SettingsKeys.lowBatteryThreshold),
            options: {
              for (final v in [10, 15, 20, 25, 30, 40]) v: '$v%',
            },
            fallbackLabel:
                '${readSettingOrDefault(SettingsKeys.lowBatteryThreshold)}%',
            onChanged: (value) async {
              await GStorage.putSetting(
                SettingsKeys.lowBatteryThreshold,
                value,
              );
              if (mounted) setState(() {});
            },
          ),
          _switch(
            Icons.brightness_low_rounded,
            S.t('低电量时降低亮度'),
            S.t('进入低电量模式时把播放亮度降到三成，恢复时还原'),
            SettingsKeys.lowBatteryDim,
          ),
          _switch(
            Icons.subtitles_off_rounded,
            S.t('低电量时关闭弹幕'),
            S.t('仅本次播放关闭，不改弹幕默认开关'),
            SettingsKeys.lowBatteryDanmaku,
          ),
          _switch(
            Icons.high_quality_rounded,
            S.t('低电量时降低画质'),
            S.t('切到最低清晰度档位，单档线路不切换'),
            SettingsKeys.lowBatteryQuality,
          ),
        ],
      ],
    );
  }
}
