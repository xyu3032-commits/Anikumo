import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/display_enhance.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B322 (#6/#7): frame interpolation tier + HDR tone mapping mode and
/// target peak brightness. Changes apply to the running player right
/// away; with no active player they say they take effect next time.
class DisplayEnhanceSettingsSection extends StatefulWidget {
  const DisplayEnhanceSettingsSection({super.key});

  @override
  State<DisplayEnhanceSettingsSection> createState() =>
      _DisplayEnhanceSettingsSectionState();
}

class _DisplayEnhanceSettingsSectionState
    extends State<DisplayEnhanceSettingsSection> {
  FrameInterpMode _frameMode = FrameInterpMode.off;
  HdrToneMapMode _hdrMode = HdrToneMapMode.auto;
  double _targetPeak = kDefaultHdrTargetPeakNits;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final settings = DisplayEnhanceSettings.read();
    _frameMode = settings.frameInterpMode;
    _hdrMode = settings.hdrToneMapMode;
    _targetPeak = settings.hdrTargetPeakNits;
  }

  Future<void> _pushToPlayer() async {
    final result = await DisplayEnhance.applyToActivePlayer();
    if (!mounted) return;
    if (result == null) {
      AnikumoDialog.showToast(message: S.t('将在下次开始播放时生效'));
      return;
    }
    if (result.degraded) {
      AnikumoDialog.showToast(message: result.notice);
      return;
    }
    AnikumoDialog.showToast(message: S.t('已应用到当前播放'));
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSection(
      title: Text(S.t('插帧与 HDR')),
      tiles: [
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.animation_rounded,
          title: Text(S.t('插帧档位')),
          description: Text(
            S.t('插帧按屏幕刷新率补帧，高刷屏收益最大'),
          ),
          value: _frameMode.storageValue,
          options: {
            for (final mode in FrameInterpMode.values)
              mode.storageValue: S.t(mode.label),
          },
          fallbackLabel: S.t(FrameInterpMode.off.label),
          onChanged: (value) async {
            final mode = FrameInterpMode.fromStorageValue(value);
            await DisplayEnhanceSettings.setFrameInterpMode(mode);
            if (!mounted) return;
            setState(() => _frameMode = mode);
            await _pushToPlayer();
          },
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.video_settings_rounded,
          title: Text(S.t('HDR 色调映射模式')),
          description: Text(
            S.t('自动按片源决定是否映射；开=强制映射；关=直接裁切'),
          ),
          value: _hdrMode.storageValue,
          options: {
            for (final mode in HdrToneMapMode.values)
              mode.storageValue: S.t(mode.label),
          },
          fallbackLabel: S.t(HdrToneMapMode.auto.label),
          onChanged: (value) async {
            final mode = HdrToneMapMode.fromStorageValue(value);
            await DisplayEnhanceSettings.setHdrToneMapMode(mode);
            if (!mounted) return;
            setState(() => _hdrMode = mode);
            await _pushToPlayer();
          },
        ),
        SettingsSliderTile(
          leading: AnikumoIcons.brightness_6_rounded,
          title: Text(S.t('目标亮度')),
          description: Text(S.t('目标屏幕峰值亮度（80–500 nits）')),
          value: _targetPeak
              .clamp(kMinHdrTargetPeakNits, kMaxHdrTargetPeakNits)
              .toDouble(),
          valueLabel: '${_targetPeak.round()} nits',
          min: kMinHdrTargetPeakNits,
          max: kMaxHdrTargetPeakNits,
          divisions: 42,
          onChanged: (next) {
            final clamped = clampTargetPeakNits(next);
            setState(() => _targetPeak = clamped);
            DisplayEnhanceSettings.setHdrTargetPeakNits(clamped);
          },
        ),
        // B328 (#18): level visualization (no FFT available).
        SettingsTile.switchTile(
          leading: AnikumoIcons.graphic_eq_rounded,
          title: Text(S.t('音频可视化')),
          description: Text(
            S.t('按音量电平驱动的动画，播放器无频谱数据，非真实频谱'),
          ),
          initialValue:
              readSettingOrDefault(SettingsKeys.audioVisualizerEnabled),
          onToggle: (value) async {
            final next = value ??
                !readSettingOrDefault(SettingsKeys.audioVisualizerEnabled);
            await GStorage.putSetting(
              SettingsKeys.audioVisualizerEnabled,
              next,
            );
            if (mounted) setState(() {});
          },
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.bar_chart_rounded,
          title: Text(S.t('可视化样式')),
          value: readSettingOrDefault(SettingsKeys.audioVisualizerStyle),
          options: {0: S.t('柱状'), 1: S.t('波形')},
          fallbackLabel: S.t('柱状'),
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.audioVisualizerStyle,
              value,
            );
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }
}
