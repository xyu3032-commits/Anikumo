import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/headset_keys.dart';
import 'package:anikumo/services/player/lock_screen_style.dart';
import 'package:anikumo/services/player/player_gesture_map.dart';
import 'package:anikumo/services/player/screenshot_watermark.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_fonts.dart';

/// Batch 305: settings sections for #19 gesture map,
/// #20 subtitle font and #29 screenshot watermark,
/// kept out of the already-long player settings page.

String gestureLabel(PlayerGesture gesture) => S.t(switch (gesture) {
  PlayerGesture.doubleTapLeft => '双击左侧',
  PlayerGesture.doubleTapCenter => '双击中间',
  PlayerGesture.doubleTapRight => '双击右侧',
  PlayerGesture.longPress => '长按',
  PlayerGesture.verticalLeft => '左侧上下滑',
  PlayerGesture.verticalRight => '右侧上下滑',
  PlayerGesture.horizontalSwipeLeft => '左滑',
  PlayerGesture.horizontalSwipeRight => '右滑',
  PlayerGesture.twoFingerTap => '双指点按',
});

String gestureActionLabel(PlayerGestureAction action) => S.t(switch (action) {
  PlayerGestureAction.none => '无',
  PlayerGestureAction.playPause => '播放 / 暂停',
  PlayerGestureAction.seekBack => '快退',
  PlayerGestureAction.seekForward => '快进',
  PlayerGestureAction.speedBoost => '按住加速',
  PlayerGestureAction.speedCycle => '切换倍速',
  PlayerGestureAction.brightness => '亮度',
  PlayerGestureAction.volume => '音量',
  PlayerGestureAction.screenshot => '截图',
  PlayerGestureAction.lock => '锁屏',
  PlayerGestureAction.nextEpisode => '下一集',
  PlayerGestureAction.prevEpisode => '上一集',
  PlayerGestureAction.danmakuToggle => '弹幕开关',
  PlayerGestureAction.fullscreen => '全屏',
});

class GestureMapSettingsSection extends StatefulWidget {
  const GestureMapSettingsSection({super.key});

  @override
  State<GestureMapSettingsSection> createState() =>
      _GestureMapSettingsSectionState();
}

class _GestureMapSettingsSectionState extends State<GestureMapSettingsSection> {
  Future<void> _change(
    PlayerGesture gesture,
    PlayerGestureAction action,
  ) async {
    final next = PlayerGestures.effectiveMap().withAction(gesture, action);
    if (next.conflicts().isNotEmpty) {
      AnikumoDialog.showToast(message: S.t('左右两侧不能调同一项，已保留原设置'));
      setState(() {});
      return;
    }
    await PlayerGestures.save(next);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final map = PlayerGestures.effectiveMap();
    final customized = PlayerGestures.customMap() != null;
    return SettingsSection(
      title: Text(S.t('手势自定义')),
      tiles: [
        SettingsTile(
          leading: AnikumoIcons.swipe_vertical_rounded,
          title: Text(S.t('手势映射')),
          description: Text(
            customized
                ? S.t('已自定义，下面的映射在播放器里生效')
                : S.t('未自定义时保持原有手势；改动任意一项后按下面映射生效'),
          ),
        ),
        for (final gesture in PlayerGesture.values)
          SettingsDropdownTile<PlayerGestureAction>(
            leading: AnikumoIcons.swipe_vertical_rounded,
            title: Text(gestureLabel(gesture)),
            value: map.actionFor(gesture),
            options: {
              for (final action in gestureActionsFor(gesture))
                action: gestureActionLabel(action),
            },
            fallbackLabel: gestureActionLabel(map.actionFor(gesture)),
            onChanged: (action) => _change(gesture, action),
          ),
        // B389: horizontal swipes share the seek drag, so
        // state the degradation where users map them.
        SettingsTile(
          leading: AnikumoIcons.swipe_vertical_rounded,
          title: Text(S.t('左滑 / 右滑说明')),
          description: Text(
            S.t('仅快速滑动时触发映射动作，普通拖动仍是进度拖动；滑动中会先显示进度预览，松手触发后自动取消'),
          ),
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.timer_rounded,
          title: Text(S.t('手势快进快退秒数')),
          value: PlayerGestures.seekSeconds,
          options: {
            for (final seconds in const [5, 10, 15, 30, 60])
              seconds: S.f('{} 秒', [seconds]),
          },
          fallbackLabel: S.f('{} 秒', [PlayerGestures.seekSeconds]),
          onChanged: (seconds) async {
            await GStorage.putSetting<int>(
              SettingsKeys.playerGestureSeekSeconds,
              seconds,
            );
            setState(() {});
          },
        ),
        SettingsTile(
          leading: AnikumoIcons.settings_backup_restore_rounded,
          title: Text(S.t('恢复默认手势')),
          description: Text(S.t('清除自定义映射，回到原有手势行为')),
          onPressed: customized
              ? (_) async {
                  await PlayerGestures.reset();
                  setState(() {});
                }
              : null,
        ),
      ],
    );
  }
}

class WatermarkSettingsSection extends StatefulWidget {
  const WatermarkSettingsSection({super.key});

  @override
  State<WatermarkSettingsSection> createState() =>
      _WatermarkSettingsSectionState();
}

class _WatermarkSettingsSectionState extends State<WatermarkSettingsSection> {
  Widget _switch(String title, SettingKey<bool> key, {String? description}) {
    return SettingsTile.switchTile(
      leading: AnikumoIcons.image_rounded,
      title: Text(S.t(title)),
      description: description == null ? null : Text(S.t(description)),
      initialValue: readSettingOrDefault(key),
      onToggle: (value) async {
        await GStorage.putSetting<bool>(
          key,
          value ?? !readSettingOrDefault(key),
        );
        setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ScreenshotWatermarkSettings.fromStorage();
    return SettingsSection(
      title: Text(S.t('截图水印')),
      tiles: [
        _switch(
          '截图水印',
          SettingsKeys.screenshotWatermarkEnabled,
          description: '开启后截图保存与分享都带水印，默认关闭',
        ),
        if (settings.enabled) ...[
          _switch('显示应用名', SettingsKeys.screenshotWatermarkShowApp),
          _switch('显示作品名', SettingsKeys.screenshotWatermarkShowWork),
          _switch('显示时间', SettingsKeys.screenshotWatermarkShowTime),
          SettingsDropdownTile<String>(
            leading: AnikumoIcons.image_rounded,
            title: Text(S.t('水印位置')),
            value: settings.corner,
            options: {
              'topLeft': S.t('左上'),
              'topRight': S.t('右上'),
              'bottomLeft': S.t('左下'),
              'bottomRight': S.t('右下'),
            },
            fallbackLabel: S.t('右下'),
            onChanged: (value) async {
              await GStorage.putSetting<String>(
                SettingsKeys.screenshotWatermarkCorner,
                value,
              );
              setState(() {});
            },
          ),
          SettingsDropdownTile<double>(
            leading: AnikumoIcons.image_rounded,
            title: Text(S.t('水印不透明度')),
            value: settings.opacity,
            options: {
              0.5: S.t('低'),
              0.7: S.t('中'),
              0.85: S.t('高'),
              1.0: S.t('不透明'),
            },
            fallbackLabel: S.t('高'),
            onChanged: (value) async {
              await GStorage.putSetting<double>(
                SettingsKeys.screenshotWatermarkOpacity,
                value,
              );
              setState(() {});
            },
          ),
        ],
      ],
    );
  }
}

/// #20: subtitle font picker — system font plus the
/// shared imported catalog, with import/delete.
Future<void> showSubtitleFontDialog(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (context) => const _SubtitleFontDialog(),
  );
}

class _SubtitleFontDialog extends StatefulWidget {
  const _SubtitleFontDialog();

  @override
  State<_SubtitleFontDialog> createState() => _SubtitleFontDialogState();
}

class _SubtitleFontDialogState extends State<_SubtitleFontDialog> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) {
        AnikumoDialog.showToast(
          message: switch (e.message) {
            'size' => S.t('字体文件太大（上限 32MB）'),
            'extension' => S.t('只支持 ttf / otf 字体文件'),
            _ => S.t('字体文件无效，请选择有效的 ttf/otf 文件'),
          },
        );
      }
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('字体操作失败，请选择有效的 ttf/otf 文件'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() => _run(() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['ttf', 'otf'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes =
        file.bytes ??
        (file.path == null ? null : await File(file.path!).readAsBytes());
    if (bytes == null) throw const FormatException('invalid');
    final font = await SubtitleFonts.importBytes(file.name, bytes);
    await SubtitleFonts.select(font.family);
  });

  @override
  Widget build(BuildContext context) {
    final selected = SubtitleFonts.selected;
    return AlertDialog(
      title: Text(S.t('字幕字体')),
      content: SizedBox(
        width: 360,
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(S.t('系统字体')),
              trailing: selected.isEmpty
                  ? const Icon(AnikumoIcons.check_rounded)
                  : null,
              onTap: _busy ? null : () => _run(() => SubtitleFonts.select('')),
            ),
            for (final font in SubtitleFonts.list())
              ListTile(
                title: Text(
                  font.name,
                  style: TextStyle(fontFamily: font.family),
                ),
                leading: selected == font.family
                    ? const Icon(AnikumoIcons.check_rounded)
                    : null,
                onTap: _busy
                    ? null
                    : () => _run(() => SubtitleFonts.select(font.family)),
                trailing: IconButton(
                  tooltip: S.t('删除'),
                  icon: const Icon(AnikumoIcons.delete_outline_rounded),
                  onPressed: _busy
                      ? null
                      : () => _run(() => SubtitleFonts.remove(font.id)),
                ),
              ),
            if (_busy) const LinearProgressIndicator(),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : _import, child: Text(S.t('导入字体'))),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(S.t('关闭')),
        ),
      ],
    );
  }
}


/// B310 #8 gamepad / TV remote toggle.
class GamepadSettingsSection extends StatefulWidget {
  const GamepadSettingsSection({super.key});
  @override
  State<GamepadSettingsSection> createState() =>
      _GamepadSettingsSectionState();
}

class _GamepadSettingsSectionState extends State<GamepadSettingsSection> {
  @override
  Widget build(BuildContext context) {
    return SettingsSection(
      title: Text(S.t('手柄与遥控器')),
      tiles: [
        SettingsTile.switchTile(
          leading: Icons.sports_esports_rounded,
          title: Text(S.t('手柄控制播放')),
          description:
              Text(S.t('方向键移动焦点，A 确认、B 返回、肩键快进快退')),
          initialValue: readSettingOrDefault(SettingsKeys.gamepadEnabled),
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.gamepadEnabled,
              value ?? !readSettingOrDefault(SettingsKeys.gamepadEnabled),
            );
            setState(() {});
          },
        ),
      ],
    );
  }
}

/// Batch 314 (#27/#29/#30/#31): VR presets, gyro
/// parallax, lock-screen subtitle and headset-button
/// mapping. All opt-in; defaults keep current behavior.
class VrGyroHeadsetSettingsSection extends StatefulWidget {
  const VrGyroHeadsetSettingsSection({super.key});

  @override
  State<VrGyroHeadsetSettingsSection> createState() =>
      _VrGyroHeadsetSettingsSectionState();
}

class _VrGyroHeadsetSettingsSectionState
    extends State<VrGyroHeadsetSettingsSection> {
  String _pressLabel(HeadsetPress press) => S.t(switch (press) {
    HeadsetPress.single => '单击',
    HeadsetPress.double => '双击',
    HeadsetPress.triple => '三击',
    HeadsetPress.long => '长按',
  });

  @override
  Widget build(BuildContext context) {
    final headsetMap = HeadsetKeys.load();
    return SettingsSection(
      title: Text(S.t('VR 与耳机按键')),
      tiles: [
        SettingsDropdownTile<double>(
          leading: Icons.view_in_ar_rounded,
          title: Text(S.t('VR 瞳距')),
          description: Text(S.t('播放器菜单里进入 VR 模式；瞳距按头显调节')),
          value: readSettingOrDefault(SettingsKeys.vrIpdOffset),
          options: {
            -0.5: S.t('窄'),
            0.0: S.t('标准'),
            0.5: S.t('宽'),
          },
          fallbackLabel: S.t('标准'),
          onChanged: (value) async {
            await GStorage.putSetting(SettingsKeys.vrIpdOffset, value);
            setState(() {});
          },
        ),
        SettingsDropdownTile<double>(
          leading: Icons.aspect_ratio_rounded,
          title: Text(S.t('VR 画面大小')),
          value: readSettingOrDefault(SettingsKeys.vrScreenScale),
          options: {
            0.7: '70%',
            0.85: '85%',
            1.0: '100%',
          },
          fallbackLabel: '90%',
          onChanged: (value) async {
            await GStorage.putSetting(SettingsKeys.vrScreenScale, value);
            setState(() {});
          },
        ),
        SettingsTile.switchTile(
          leading: Icons.lens_blur_rounded,
          title: Text(S.t('桶形畸变校正')),
          description: Text(S.t('廉价纸盒头显的近似校正')),
          initialValue:
              readSettingOrDefault(SettingsKeys.vrBarrelDistortion),
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.vrBarrelDistortion,
              value ??
                  !readSettingOrDefault(SettingsKeys.vrBarrelDistortion),
            );
            setState(() {});
          },
        ),
        SettingsTile.switchTile(
          leading: Icons.screen_rotation_rounded,
          title: Text(S.t('陀螺仪视角')),
          description: Text(S.t('转动手机平移画面；播放器菜单可回正')),
          initialValue:
              readSettingOrDefault(SettingsKeys.gyroParallaxEnabled),
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.gyroParallaxEnabled,
              value ??
                  !readSettingOrDefault(SettingsKeys.gyroParallaxEnabled),
            );
            setState(() {});
          },
        ),
        SettingsDropdownTile<double>(
          leading: Icons.speed_rounded,
          title: Text(S.t('陀螺仪灵敏度')),
          value: readSettingOrDefault(SettingsKeys.gyroSensitivity),
          options: {
            0.5: S.t('低'),
            1.0: S.t('标准'),
            2.0: S.t('高'),
          },
          fallbackLabel: S.t('标准'),
          onChanged: (value) async {
            await GStorage.putSetting(SettingsKeys.gyroSensitivity, value);
            setState(() {});
          },
        ),
        SettingsTile.switchTile(
          leading: Icons.subtitles_rounded,
          title: Text(S.t('锁屏显示字幕行')),
          description: Text(S.t('锁屏媒体信息显示当前字幕，无字幕时显示集数')),
          initialValue:
              readSettingOrDefault(SettingsKeys.lockScreenSubtitleEnabled),
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.lockScreenSubtitleEnabled,
              value ??
                  !readSettingOrDefault(
                    SettingsKeys.lockScreenSubtitleEnabled,
                  ),
            );
            setState(() {});
          },
        ),
        // B393 (#21): lock-screen style — button set,
        // artwork, album line; rendering stays the OS's.
        SettingsDropdownTile<String>(
          leading: Icons.lock_rounded,
          title: Text(S.t('锁屏控制样式')),
          value: LockScreenStyle.normalize(
            readSettingOrDefault(SettingsKeys.lockScreenControlsStyle),
          ),
          options: {
            LockScreenStyle.episode: S.t('上下集按钮'),
            LockScreenStyle.seek: S.t('快退快进按钮'),
            LockScreenStyle.minimal: S.t('仅播放暂停'),
          },
          fallbackLabel: S.t('上下集按钮'),
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.lockScreenControlsStyle,
              value,
            );
            setState(() {});
          },
        ),
        SettingsTile.switchTile(
          leading: Icons.image_rounded,
          title: Text(S.t('锁屏显示封面')),
          description: Text(S.t('关闭后锁屏不显示作品封面')),
          initialValue:
              readSettingOrDefault(SettingsKeys.lockScreenShowArtwork),
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.lockScreenShowArtwork,
              value ??
                  !readSettingOrDefault(SettingsKeys.lockScreenShowArtwork),
            );
            setState(() {});
          },
        ),
        SettingsTile.switchTile(
          leading: Icons.album_rounded,
          title: Text(S.t('锁屏显示作品名行')),
          initialValue:
              readSettingOrDefault(SettingsKeys.lockScreenShowAlbum),
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.lockScreenShowAlbum,
              value ??
                  !readSettingOrDefault(SettingsKeys.lockScreenShowAlbum),
            );
            setState(() {});
          },
        ),
        SettingsTile(
          leading: Icons.info_outline_rounded,
          title: Text(S.t('锁屏样式支持范围')),
          description: Text(
            S.t('锁屏控件由系统渲染，只能选择按钮组合与显示内容，颜色和布局由系统决定'),
          ),
        ),
        SettingsTile.switchTile(
          leading: Icons.headphones_rounded,
          title: Text(S.t('耳机按键自定义')),
          description: Text(
            S.t('关闭时保持系统默认；开启后按下面映射执行（三击快退为上一集）'),
          ),
          initialValue: HeadsetKeys.enabled,
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.headsetKeysEnabled,
              value ?? !HeadsetKeys.enabled,
            );
            setState(() {});
          },
        ),
        for (final press in HeadsetPress.values)
          SettingsDropdownTile<PlayerGestureAction>(
            leading: Icons.headphones_rounded,
            title: Text(_pressLabel(press)),
            value: headsetMap.actionFor(press),
            options: {
              for (final action in headsetActions)
                action: gestureActionLabel(action),
            },
            fallbackLabel: gestureActionLabel(headsetMap.actionFor(press)),
            onChanged: (action) async {
              await HeadsetKeys.save(headsetMap.withAction(press, action));
              setState(() {});
            },
          ),
        // B380 (#5): platform honesty for headset keys.
        SettingsTile(
          leading: Icons.info_outline_rounded,
          title: Text(S.t('耳机按键支持范围')),
          description: Text(
            S.t('移动端经系统媒体会话接收耳机/蓝牙按键；桌面端系统不转发耳机键，映射不会触发'),
          ),
        ),
        // B380 (#4): sleep fade-out before timed pause.
        SettingsTile.switchTile(
          leading: Icons.bedtime_rounded,
          title: Text(S.t('睡眠渐弱音量')),
          description: Text(S.t('定时关闭前逐渐减小音量，到时暂停并恢复原音量')),
          initialValue: readSettingOrDefault(SettingsKeys.sleepFadeEnabled),
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.sleepFadeEnabled,
              value ?? !readSettingOrDefault(SettingsKeys.sleepFadeEnabled),
            );
            setState(() {});
          },
        ),
        SettingsDropdownTile<int>(
          leading: Icons.timer_outlined,
          title: Text(S.t('渐弱时长')),
          value: readSettingOrDefault(SettingsKeys.sleepFadeSeconds),
          options: {
            10: S.f('{} 秒', [10]),
            30: S.f('{} 秒', [30]),
            60: S.f('{} 秒', [60]),
            120: S.f('{} 秒', [120]),
          },
          fallbackLabel: S.f('{} 秒', [30]),
          onChanged: (value) async {
            await GStorage.putSetting(SettingsKeys.sleepFadeSeconds, value);
            setState(() {});
          },
        ),
        SettingsTile(
          leading: AnikumoIcons.settings_backup_restore_rounded,
          title: Text(S.t('恢复系统默认耳机按键')),
          onPressed: (_) async {
            await HeadsetKeys.resetToSystem();
            setState(() {});
          },
        ),
      ],
    );
  }
}

/// B332 (#27): smart speed switch + intensity. The
/// player reads these live; manual speed pauses it.
class SmartSpeedSettingsSection extends StatefulWidget {
  const SmartSpeedSettingsSection({super.key});

  @override
  State<SmartSpeedSettingsSection> createState() =>
      _SmartSpeedSettingsSectionState();
}

class _SmartSpeedSettingsSectionState
    extends State<SmartSpeedSettingsSection> {
  @override
  Widget build(BuildContext context) {
    final enabled = readSettingOrDefault(SettingsKeys.smartSpeedEnabled);
    return SettingsSection(
      title: Text(S.t('智能变速')),
      tiles: [
        SettingsTile.switchTile(
          leading: Icons.speed_rounded,
          title: Text(S.t('智能变速')),
          description: Text(S.t('按弹幕与外挂字幕密度判断：无台词段加速、有台词恢复原速、对话密集段降速；手动设速后暂停，无数据时保持原速（内嵌字幕不解析）')),
          initialValue: enabled,
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.smartSpeedEnabled,
              value ?? !enabled,
            );
            setState(() {});
          },
        ),
        SettingsDropdownTile<String>(
          leading: Icons.tune_rounded,
          title: Text(S.t('变速强度')),
          value: readSettingOrDefault(SettingsKeys.smartSpeedIntensity),
          options: {
            'gentle': S.t('轻柔'),
            'standard': S.t('标准'),
            'strong': S.t('强力'),
          },
          fallbackLabel: S.t('标准'),
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.smartSpeedIntensity,
              value,
            );
            setState(() {});
          },
        ),
        // B368 (#5): no-dialogue speed-up multiplier.
        SettingsDropdownTile<double>(
          leading: Icons.fast_forward_rounded,
          title: Text(S.t('无台词加速倍率')),
          description: Text(S.t('字幕与弹幕都很稀疏时按此倍率加速，有台词自动恢复')),
          value: readSettingOrDefault(SettingsKeys.smartSpeedQuietRate),
          options: {
            1.0: '1.0x',
            1.25: '1.25x',
            1.5: '1.5x',
            2.0: '2.0x',
          },
          fallbackLabel: '1.5x',
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.smartSpeedQuietRate,
              value,
            );
            setState(() {});
          },
        ),
      ],
    );
  }
}

/// B356 (#29): adaptive quality switch + height cap.
/// The player reads these live on its 1s tick.
class AdaptiveQualitySettingsSection extends StatefulWidget {
  const AdaptiveQualitySettingsSection({super.key});

  @override
  State<AdaptiveQualitySettingsSection> createState() =>
      _AdaptiveQualitySettingsSectionState();
}

class _AdaptiveQualitySettingsSectionState
    extends State<AdaptiveQualitySettingsSection> {
  @override
  Widget build(BuildContext context) {
    final enabled = readSettingOrDefault(
      SettingsKeys.adaptiveQualityEnabled,
    );
    return SettingsSection(
      title: Text(S.t('画质自适应')),
      tiles: [
        SettingsTile.switchTile(
          leading: Icons.hd_rounded,
          title: Text(S.t('画质自适应')),
          description: Text(
            S.t('卡顿时自动降清晰度不断播，网络稳定后慢慢升回；仅对提供多档清晰度的线路生效，单档线路不切换'),
          ),
          initialValue: enabled,
          onToggle: (value) async {
            await GStorage.putSetting<bool>(
              SettingsKeys.adaptiveQualityEnabled,
              value ?? !enabled,
            );
            setState(() {});
          },
        ),
        SettingsDropdownTile<int>(
          leading: Icons.vertical_align_top_rounded,
          title: Text(S.t('清晰度上限')),
          value: readSettingOrDefault(
            SettingsKeys.adaptiveQualityMaxHeight,
          ),
          options: {
            0: S.t('不限'),
            480: '480p',
            720: '720p',
            1080: '1080p',
            1440: '1440p',
            2160: '2160p',
          },
          fallbackLabel: S.t('不限'),
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.adaptiveQualityMaxHeight,
              value,
            );
            setState(() {});
          },
        ),
      ],
    );
  }
}
