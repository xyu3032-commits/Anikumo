import 'dart:io';
import 'package:flutter/material.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/pages/player/controller/player_aspect_ratio.dart';
import 'package:anikumo/pages/player/pip_settings_sheet.dart';
import 'package:anikumo/pages/settings/low_memory_mode_settings.dart';
import 'package:anikumo/pages/settings/player_extras_settings.dart';
import 'package:anikumo/pages/settings/watch_env_settings_section.dart';
import 'package:anikumo/pages/settings/voice_battery_settings_section.dart';
import 'package:anikumo/pages/settings/voice_phrases_section.dart';
import 'package:anikumo/pages/settings/display_enhance_settings_section.dart';
import 'package:anikumo/pages/player/video_filter_sheet.dart';
import 'package:anikumo/pages/settings/tv_dlna_settings.dart';
import 'package:anikumo/pages/settings/skip_library_page.dart';
import 'package:anikumo/services/subtitle/subtitle_fonts.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/player/focus_mode.dart';
import 'package:anikumo/services/player/pip_utils.dart';
import 'package:anikumo/services/subtitle/subtitle_style.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

class PlayerSettingsPage extends StatefulWidget {
  const PlayerSettingsPage({super.key});

  @override
  State<PlayerSettingsPage> createState() => _PlayerSettingsPageState();
}

class _PlayerSettingsPageState extends State<PlayerSettingsPage> {
  static const double _minPlayerControllerLayerDisappearSeconds = 1;
  static const double _maxPlayerControllerLayerDisappearSeconds = 10;
  static const int _playerControllerLayerDisappearDivisions = 18;

  late double defaultPlaySpeed;
  late double defaultShortcutForwardPlaySpeed;
  late PlayerAspectRatio defaultAspectRatioMode;
  late bool hAenable;
  late bool androidEnableOpenSLES;
  late bool androidAutoEnterPIP;
  late bool playResume;
  late bool showPlayerError;
  late bool privateMode;
  late bool playerDebugMode;
  late bool playerDisableAnimations;
  late bool forceAdBlocker;
  late bool autoPlayNext;
  late bool backgroundPlayback;
  late bool brightnessVolumeGesture;
  late int playerButtonSkipTime;
  late int playerArrowKeySkipTime;
  late int playerLogLevel;
  late int playerControllerLayerDisappearTime;
  late String bufferProfile;
  late int defaultOpSkipSeconds;
  late int defaultEdSkipSeconds;
  late bool autoSwitchRoad;
  late bool playbackStallFailover;
  late bool focusModeEnabled;
  late int focusModeGoalMinutes;
  late String onlineSubtitleApiKey;
  late String customSubtitleSourceUrl;
  late bool resumePromptEnabled;
  late int eyeCareLevel;
  late double subtitleFontScale;
  late String subtitleColorPreset;
  late bool subtitleOutline;
  late String subtitleBackground;
  late double subtitleBottomPadding;

  @override
  void initState() {
    super.initState();
    _loadSettingsFromStorage();
  }

  void _loadSettingsFromStorage() {
    defaultPlaySpeed = GStorage.getSetting<double>(
      SettingsKeys.defaultPlaySpeed,
    );
    defaultShortcutForwardPlaySpeed = GStorage.getSetting<double>(
      SettingsKeys.defaultShortcutForwardPlaySpeed,
    );
    defaultAspectRatioMode = PlayerAspectRatio.fromStorageValue(
      GStorage.getSetting<int>(SettingsKeys.defaultAspectRatioType),
    );
    hAenable = GStorage.getSetting<bool>(SettingsKeys.hAenable);
    androidEnableOpenSLES = GStorage.getSetting<bool>(
      SettingsKeys.androidEnableOpenSLES,
    );
    androidAutoEnterPIP = GStorage.getSetting<bool>(
      SettingsKeys.androidAutoEnterPIP,
    );
    playResume = GStorage.getSetting<bool>(SettingsKeys.playResume);
    privateMode = GStorage.getSetting<bool>(SettingsKeys.privateMode);
    showPlayerError = GStorage.getSetting<bool>(SettingsKeys.showPlayerError);
    playerDebugMode = GStorage.getSetting<bool>(SettingsKeys.playerDebugMode);
    autoPlayNext = GStorage.getSetting<bool>(SettingsKeys.autoPlayNext);
    backgroundPlayback = GStorage.getSetting<bool>(
      SettingsKeys.backgroundPlayback,
    );
    playerDisableAnimations = GStorage.getSetting<bool>(
      SettingsKeys.playerDisableAnimations,
    );
    forceAdBlocker = GStorage.getSetting<bool>(SettingsKeys.forceAdBlocker);
    playerLogLevel = GStorage.getSetting<int>(SettingsKeys.playerLogLevel);

    brightnessVolumeGesture = GStorage.getSetting<bool>(
      SettingsKeys.brightnessVolumeGesture,
    );

    playerButtonSkipTime = GStorage.getSetting<int>(
      SettingsKeys.buttonSkipTime,
    );
    playerArrowKeySkipTime = GStorage.getSetting<int>(
      SettingsKeys.arrowKeySkipTime,
    );

    playerControllerLayerDisappearTime = GStorage.getSetting<int>(
      SettingsKeys.playerControllerLayerDisappearTime,
    );

    bufferProfile = GStorage.getSetting<String>(SettingsKeys.bufferProfile);
    defaultOpSkipSeconds = GStorage.getSetting<int>(
      SettingsKeys.defaultOpSkipSeconds,
    );
    defaultEdSkipSeconds = GStorage.getSetting<int>(
      SettingsKeys.defaultEdSkipSeconds,
    );
    autoSwitchRoad = GStorage.getSetting<bool>(SettingsKeys.autoSwitchRoad);
    playbackStallFailover = GStorage.getSetting<bool>(
      SettingsKeys.playbackStallFailover,
    );
    focusModeEnabled = GStorage.getSetting<bool>(SettingsKeys.focusModeEnabled);
    focusModeGoalMinutes = GStorage.getSetting<int>(
      SettingsKeys.focusModeGoalMinutes,
    );
    onlineSubtitleApiKey = GStorage.getSetting<String>(
      SettingsKeys.onlineSubtitleApiKey,
    );
    customSubtitleSourceUrl = GStorage.getSetting<String>(
      SettingsKeys.customSubtitleSourceUrl,
    );
    resumePromptEnabled = GStorage.getSetting<bool>(
      SettingsKeys.resumePromptEnabled,
    );
    eyeCareLevel = GStorage.getSetting<int>(SettingsKeys.eyeCareLevel);
    subtitleFontScale = GStorage.getSetting<double>(
      SettingsKeys.subtitleFontScale,
    );
    subtitleColorPreset = GStorage.getSetting<String>(
      SettingsKeys.subtitleColorPreset,
    );
    subtitleOutline = GStorage.getSetting<bool>(SettingsKeys.subtitleOutline);
    subtitleBackground = GStorage.getSetting<String>(
      SettingsKeys.subtitleBackground,
    );
    subtitleBottomPadding = GStorage.getSetting<double>(
      SettingsKeys.subtitleBottomPadding,
    );
  }

  /// Batch 278: the online-subtitle service key dialog,
  /// mirroring the TMDB key flow — the value lives only
  /// in settings storage and is never shown back.
  Future<void> _editOnlineSubtitleApiKey() async {
    final controller = TextEditingController(text: onlineSubtitleApiKey);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('字幕服务密钥')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: S.t('粘贴你的字幕服务 API 密钥')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final value = controller.text.trim();
    await GStorage.putSetting(SettingsKeys.onlineSubtitleApiKey, value);
    setState(() => onlineSubtitleApiKey = value);
  }

  /// B353 (#17): the user-filled subtitle source
  /// address. No source ships with the app.
  Future<void> _editCustomSubtitleSource() async {
    final controller = TextEditingController(text: customSubtitleSourceUrl);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('自填字幕源')),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            hintText: S.t('粘贴字幕搜索地址，可用 {query} 与 {episode} 占位'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final value = controller.text.trim();
    await GStorage.putSetting(SettingsKeys.customSubtitleSourceUrl, value);
    setState(() => customSubtitleSourceUrl = value);
  }

  Future<void> resetPlayerSettings() async {
    final bool shouldReset =
        await AnikumoDialog.show<bool>(
          builder: (context) => AlertDialog(
            title: Text(S.t('恢复默认播放设置')),
            content: Text(S.t('播放设置、硬件解码器、视频渲染器和超分辨率设置将恢复为默认值。')),
            actions: [
              TextButton(
                onPressed: () => AnikumoDialog.dismiss(popWith: false),
                child: Text(S.t('取消')),
              ),
              TextButton(
                onPressed: () => AnikumoDialog.dismiss(popWith: true),
                child: Text(S.t('恢复默认')),
              ),
            ],
          ),
        ) ??
        false;
    if (!shouldReset) return;

    await GStorage.resetPlayerSettings();
    if (Platform.isAndroid) {
      await PipUtils.setAndroidAutoEnterPIPEnabled(false);
    }
    if (!mounted) return;
    setState(_loadSettingsFromStorage);
    AnikumoDialog.showToast(message: S.t('已恢复默认播放设置'));
  }

  void updateDefaultPlaySpeed(double speed) {
    GStorage.putSetting<double>(SettingsKeys.defaultPlaySpeed, speed);
    setState(() {
      defaultPlaySpeed = speed;
    });
  }

  void updateDefaultShortcutForwardPlaySpeed(double speed) {
    GStorage.putSetting<double>(
      SettingsKeys.defaultShortcutForwardPlaySpeed,
      speed,
    );
    setState(() {
      defaultShortcutForwardPlaySpeed = speed;
    });
  }

  void updatePlayerLogLevel(int level) {
    GStorage.putSetting<int>(SettingsKeys.playerLogLevel, level);
    setState(() {
      playerLogLevel = level;
    });
  }

  void updateDefaultAspectRatioMode(PlayerAspectRatio mode) {
    GStorage.putSetting<int>(
      SettingsKeys.defaultAspectRatioType,
      mode.storageValue,
    );
    setState(() {
      defaultAspectRatioMode = mode;
    });
  }

  Future<void> updateButtonSkipTime() async {
    final int? newButtonSkipTime = await _showSkipTimeChangeDialog(
      title: S.t('顶部按钮快进时长'),
      initialValue: playerButtonSkipTime.toString(),
    );

    if (newButtonSkipTime != null &&
        newButtonSkipTime != playerButtonSkipTime) {
      GStorage.putSetting<int>(SettingsKeys.buttonSkipTime, newButtonSkipTime);
      setState(() {
        playerButtonSkipTime = newButtonSkipTime;
      });
    }
  }

  Future<int?> _showSkipTimeChangeDialog({
    required String title,
    required String initialValue,
  }) async {
    return AnikumoDialog.show<int>(
      builder: (context) {
        String input = "";
        return AlertDialog(
          title: Text(title),
          content: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return TextField(
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  floatingLabelBehavior: FloatingLabelBehavior.never,
                  labelText: initialValue,
                ),
                onChanged: (value) {
                  input = value;
                },
              );
            },
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => AnikumoDialog.dismiss(),
              child: Text(
                S.t('取消'),
                style: TextStyle(color: Theme.of(context).colorScheme.outline),
              ),
            ),
            TextButton(
              onPressed: () async {
                final int? newValue = int.tryParse(input);

                if (newValue == null) {
                  AnikumoDialog.showToast(message: S.t('请输入数字'));
                  return;
                }

                if (newValue <= 0) {
                  AnikumoDialog.showToast(message: S.t('请输入大于0的数字'));
                  return;
                }
                AnikumoDialog.dismiss(popWith: newValue);
              },
              child: Text(S.t('确定')),
            ),
          ],
        );
      },
    );
  }

  double get playerControllerLayerDisappearSeconds =>
      (playerControllerLayerDisappearTime / Duration.millisecondsPerSecond)
          .clamp(
            _minPlayerControllerLayerDisappearSeconds,
            _maxPlayerControllerLayerDisappearSeconds,
          )
          .toDouble();

  String formatPlayerControllerLayerDisappearSeconds(double seconds) {
    if (seconds == seconds.roundToDouble()) {
      return S.f('{} 秒', [seconds.toInt()]);
    }
    return S.f('{} 秒', [seconds.toStringAsFixed(1)]);
  }

  void updatePlayerControllerLayerDisappearSeconds(double seconds) {
    final int newDisappearTime = (seconds * Duration.millisecondsPerSecond)
        .round();
    if (newDisappearTime == playerControllerLayerDisappearTime) {
      return;
    }
    GStorage.putSetting<int>(
      SettingsKeys.playerControllerLayerDisappearTime,
      newDisappearTime,
    );
    setState(() {
      playerControllerLayerDisappearTime = newDisappearTime;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('播放设置')),
      body: SettingsList(
        sections: [
          SettingsSection(
            title: Text(S.t('解码与渲染')),
            tiles: [
              SettingsTile.switchTile(
                leading: AnikumoIcons.memory_rounded,
                onToggle: (value) async {
                  hAenable = value ?? !hAenable;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.hAenable,
                    hAenable,
                  );
                  setState(() {});
                },
                title: Text(S.t('硬件解码')),
                initialValue: hAenable,
              ),
              SettingsTile(
                leading: AnikumoIcons.developer_board_rounded,
                onPressed: (_) async {
                  await context.pushNamed('/settings/player/decoder');
                },
                title: Text(S.t('硬件解码器')),
                description: Text(S.t('仅在硬件解码启用时生效')),
              ),
              if (Platform.isAndroid) ...[
                SettingsTile(
                  leading: AnikumoIcons.tv_rounded,
                  onPressed: (_) async {
                    await context.pushNamed('/settings/player/renderer');
                  },
                  title: Text(S.t('视频渲染器')),
                  description: Text(S.t('选择视频输出方式')),
                ),
              ],
              const LowMemoryModeSettingsTile(),
              if (Platform.isAndroid) ...[
                SettingsTile.switchTile(
                  leading: AnikumoIcons.graphic_eq_rounded,
                  onToggle: (value) async {
                    androidEnableOpenSLES = value ?? !androidEnableOpenSLES;
                    await GStorage.putSetting<bool>(
                      SettingsKeys.androidEnableOpenSLES,
                      androidEnableOpenSLES,
                    );
                    setState(() {});
                  },
                  title: Text(S.t('低延迟音频')),
                  description: Text(S.t('启用OpenSLES音频输出以降低延时')),
                  initialValue: androidEnableOpenSLES,
                ),
              ],
              SettingsTile(
                leading: AnikumoIcons.auto_awesome_rounded,
                onPressed: (_) async {
                  context.pushNamed('/settings/player/super');
                },
                title: Text(S.t('超分辨率')),
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('播放行为')),
            tiles: [
              SettingsTile.switchTile(
                leading: AnikumoIcons.headphones_rounded,
                onToggle: (value) async {
                  backgroundPlayback = value ?? !backgroundPlayback;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.backgroundPlayback,
                    backgroundPlayback,
                  );
                  setState(() {});
                },
                title: Text(S.t('后台播放')),
                description: Text(S.t('应用退到后台或熄屏时继续播放音频')),
                initialValue: backgroundPlayback,
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.history_rounded,
                onToggle: (value) async {
                  playResume = value ?? !playResume;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.playResume,
                    playResume,
                  );
                  setState(() {});
                },
                title: Text(S.t('自动跳转')),
                description: Text(S.t('跳转到上次播放位置')),
                initialValue: playResume,
              ),
              // Batch 285 (#12): cold-start resume prompt.
              SettingsTile.switchTile(
                leading: AnikumoIcons.history_rounded,
                onToggle: (value) async {
                  resumePromptEnabled = value ?? !resumePromptEnabled;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.resumePromptEnabled,
                    resumePromptEnabled,
                  );
                  setState(() {});
                },
                title: Text(S.t('续播提醒')),
                description: Text(S.t('打开应用时提醒继续上次未看完的内容')),
                initialValue: resumePromptEnabled,
              ),
              // Batch 285 (#13): eye-care warm filter
              // default strength (the player panel has
              // the same choice as a quick switch).
              SettingsDropdownTile<int>(
                leading: AnikumoIcons.visibility_rounded,
                title: Text(S.t('护眼滤镜')),
                description: Text(S.t('给视频画面叠加暖色滤镜')),
                value: eyeCareLevel,
                options: {0: S.t('关闭'), 1: S.t('弱'), 2: S.t('中'), 3: S.t('强')},
                fallbackLabel: S.t('关闭'),
                onChanged: (value) async {
                  await GStorage.putSetting<int>(
                    SettingsKeys.eyeCareLevel,
                    value,
                  );
                  setState(() => eyeCareLevel = value);
                },
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.playlist_play_rounded,
                onToggle: (value) async {
                  autoPlayNext = value ?? !autoPlayNext;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.autoPlayNext,
                    autoPlayNext,
                  );
                  setState(() {});
                },
                title: Text(S.t('自动连播')),
                description: Text(S.t('当前视频播放完毕后自动播放下一集')),
                initialValue: autoPlayNext,
              ),
              if (Platform.isAndroid)
                SettingsTile.switchTile(
                  leading: AnikumoIcons.picture_in_picture_alt_rounded,
                  onToggle: (value) async {
                    androidAutoEnterPIP = value ?? !androidAutoEnterPIP;
                    await GStorage.putSetting<bool>(
                      SettingsKeys.androidAutoEnterPIP,
                      androidAutoEnterPIP,
                    );
                    // Batch 116: single effective-value sync (in-app
                    // mini mode forces the native flag off).
                    await PipUtils.syncAndroidAutoEnterPIP();
                    setState(() {});
                  },
                  title: Text(S.t('自动进入画中画')),
                  description: Text(S.t('切到后台时，自动进入画中画')),
                  initialValue: androidAutoEnterPIP,
                ),
              if (!isDesktop())
                SettingsTile(
                  leading: AnikumoIcons.picture_in_picture_rounded,
                  onPressed: (_) async {
                    await showPipSettingsSheet(context);
                    setState(() {});
                  },
                  title: Text(S.t('画中画设置')),
                  description: Text(S.t('应用内小窗、进入漫画/小说时隐藏与静音')),
                ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.block_rounded,
                onToggle: (value) async {
                  forceAdBlocker = value ?? !forceAdBlocker;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.forceAdBlocker,
                    forceAdBlocker,
                  );
                  setState(() {});
                },
                title: Text(S.t('广告过滤')),
                description: Text(S.t('强制启用HLS广告过滤，忽略规则设置')),
                initialValue: forceAdBlocker,
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.animation_rounded,
                onToggle: (value) async {
                  playerDisableAnimations = value ?? !playerDisableAnimations;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.playerDisableAnimations,
                    playerDisableAnimations,
                  );
                  setState(() {});
                },
                title: Text(S.t('禁用动画')),
                description: Text(S.t('禁用播放器内的过渡动画')),
                initialValue: playerDisableAnimations,
              ),
              if (!isDesktop())
                SettingsTile.switchTile(
                  leading: AnikumoIcons.swipe_vertical_rounded,
                  onToggle: (value) async {
                    brightnessVolumeGesture = value ?? !brightnessVolumeGesture;
                    await GStorage.putSetting<bool>(
                      SettingsKeys.brightnessVolumeGesture,
                      brightnessVolumeGesture,
                    );
                    setState(() {});
                  },
                  title: Text(S.t('滑动手势')),
                  description: Text(S.t('竖向滑动调节音量和亮度')),
                  initialValue: brightnessVolumeGesture,
                ),
              if (!isDesktop())
                SettingsTile.switchTile(
                  leading: AnikumoIcons.swipe_vertical_rounded,
                  onToggle: (value) async {
                    await GStorage.putSetting<bool>(
                      SettingsKeys.edgeSwipeEpisodeEnabled,
                      value ??
                          !GStorage.getSetting(
                            SettingsKeys.edgeSwipeEpisodeEnabled,
                          ),
                    );
                    setState(() {});
                  },
                  title: Text(S.t('边缘滑动切集')),
                  description: Text(S.t('从屏幕左右边缘内侧向内滑动切换上下集，不影响系统返回手势')),
                  initialValue: GStorage.getSetting(
                    SettingsKeys.edgeSwipeEpisodeEnabled,
                  ),
                ),
              // B395 (#38): edge-swipe sensitivity.
              if (!isDesktop() &&
                  GStorage.getSetting(
                    SettingsKeys.edgeSwipeEpisodeEnabled,
                  ))
                SettingsSliderTile(
                  leading: AnikumoIcons.swipe_vertical_rounded,
                  title: Text(S.t('边缘滑动灵敏度')),
                  description: Text(S.t('越大触发区越宽、需要的滑动距离越短')),
                  value: GStorage.getSetting(
                    SettingsKeys.edgeSwipeSensitivity,
                  ).clamp(0.5, 2.0),
                  min: 0.5,
                  max: 2.0,
                  divisions: 6,
                  valueLabel:
                      '${GStorage.getSetting(SettingsKeys.edgeSwipeSensitivity).toStringAsFixed(2)}x',
                  onChanged: (value) async {
                    await GStorage.putSetting<double>(
                      SettingsKeys.edgeSwipeSensitivity,
                      double.parse(value.toStringAsFixed(2)),
                    );
                    setState(() {});
                  },
                ),
              // Batch 273 (#54): double-tap action choice.
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.swipe_vertical_rounded,
                title: Text(S.t('双击动作')),
                description: Text(S.t('双击视频区域时执行的操作')),
                value: GStorage.getSetting(SettingsKeys.doubleTapAction),
                options: {
                  'toggle': S.t('播放 / 暂停'),
                  'seek': S.t('两侧快退 / 快进 10 秒'),
                  'fullscreen': S.t('切换全屏'),
                },
                fallbackLabel: S.t('播放 / 暂停'),
                onChanged: (value) async {
                  await GStorage.putSetting<String>(
                    SettingsKeys.doubleTapAction,
                    value,
                  );
                  setState(() {});
                },
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.visibility_off_rounded,
                onToggle: (value) async {
                  privateMode = value ?? !privateMode;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.privateMode,
                    privateMode,
                  );
                  setState(() {});
                },
                title: Text(S.t('隐身模式')),
                description: Text(S.t('不保留观看记录')),
                initialValue: privateMode,
              ),
            ],
          ),
          const VoiceBatterySettingsSection(),
          const VoicePhrasesSection(),
          SettingsSection(
            title: Text(S.t('播放增强')),
            tiles: [
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.memory_rounded,
                title: Text(S.t('缓冲档位')),
                description: Text(S.t('流畅优先使用大缓冲；省流限制缓冲大小')),
                value: bufferProfile,
                options: {
                  'auto': S.t('自动（跟随网络与低内存）'),
                  'smooth': S.t('流畅优先'),
                  'saver': S.t('省流'),
                },
                fallbackLabel: S.t('自动'),
                onChanged: (value) async {
                  await GStorage.putSetting<String>(
                    SettingsKeys.bufferProfile,
                    value,
                  );
                  setState(() {
                    bufferProfile = value;
                  });
                },
              ),
              SettingsDropdownTile<int>(
                leading: AnikumoIcons.skip_next_rounded,
                title: Text(S.t('默认跳过片头')),
                description: Text(S.t('每集开始自动跳过的秒数，可按番单独设置')),
                value: defaultOpSkipSeconds,
                options: {
                  0: S.t('关闭'),
                  60: S.f('{} 秒', [60]),
                  75: S.f('{} 秒', [75]),
                  85: S.f('{} 秒', [85]),
                  90: S.f('{} 秒', [90]),
                  100: S.f('{} 秒', [100]),
                  120: S.f('{} 秒', [120]),
                },
                fallbackLabel: S.t('关闭'),
                onChanged: (value) async {
                  await GStorage.putSetting<int>(
                    SettingsKeys.defaultOpSkipSeconds,
                    value,
                  );
                  setState(() {
                    defaultOpSkipSeconds = value;
                  });
                },
              ),
              SettingsDropdownTile<int>(
                leading: AnikumoIcons.skip_previous_rounded,
                title: Text(S.t('默认跳过片尾')),
                description: Text(S.t('片尾剩余秒数内自动连播下一集')),
                value: defaultEdSkipSeconds,
                options: {
                  0: S.t('关闭'),
                  30: S.f('{} 秒', [30]),
                  45: S.f('{} 秒', [45]),
                  60: S.f('{} 秒', [60]),
                  90: S.f('{} 秒', [90]),
                  120: S.f('{} 秒', [120]),
                },
                fallbackLabel: S.t('关闭'),
                onChanged: (value) async {
                  await GStorage.putSetting<int>(
                    SettingsKeys.defaultEdSkipSeconds,
                    value,
                  );
                  setState(() {
                    defaultEdSkipSeconds = value;
                  });
                },
              ),
              // B368 (#6): learn skip points from manual seeks.
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.auto_awesome_rounded,
                title: Text(S.t('跳过点学习')),
                description: Text(S.t('手动快进跳过片头/片尾时记住该作品的跳过点，下集按此处理；可在时间点库清除')),
                value: readSettingOrDefault(SettingsKeys.skipLearnMode),
                options: {
                  'off': S.t('关闭'),
                  'prompt': S.t('学习并提示跳过'),
                  'auto': S.t('学习并自动跳过'),
                },
                fallbackLabel: S.t('学习并自动跳过'),
                onChanged: (value) async {
                  await GStorage.putSetting<String>(
                    SettingsKeys.skipLearnMode,
                    value,
                  );
                  setState(() {});
                },
              ),
              SettingsTile(
                leading: AnikumoIcons.skip_next_rounded,
                title: Text(S.t('片头片尾时间点库')),
                description: Text(S.t('查看/编辑你标记的每部作品跳过时间点，可导出导入')),
                onPressed: (_) => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SkipLibraryPage()),
                ),
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.alt_route_rounded,
                onToggle: (value) async {
                  autoSwitchRoad = value ?? !autoSwitchRoad;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.autoSwitchRoad,
                    autoSwitchRoad,
                  );
                  setState(() {});
                },
                title: Text(S.t('播放失败自动换线')),
                description: Text(S.t('当前线路解析失败时，自动尝试同一来源的其他线路')),
                initialValue: autoSwitchRoad,
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.alt_route_rounded,
                onToggle: (value) async {
                  playbackStallFailover = value ?? !playbackStallFailover;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.playbackStallFailover,
                    playbackStallFailover,
                  );
                  setState(() {});
                },
                title: Text(S.t('播放卡住自动换源')),
                description: Text(S.t('播放中卡住时自动切换备用线路，从同一进度继续播放')),
                initialValue: playbackStallFailover,
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.notifications_off_rounded,
                onToggle: (value) async {
                  focusModeEnabled = value ?? !focusModeEnabled;
                  await FocusMode.setEnabled(focusModeEnabled);
                  setState(() {});
                },
                title: Text(S.t('专注模式')),
                description: Text(S.t('播放时隐藏弹幕、评论与推荐，屏蔽通知弹窗，只留播放控制')),
                initialValue: focusModeEnabled,
              ),
              SettingsDropdownTile<int>(
                leading: AnikumoIcons.timer_rounded,
                title: Text(S.t('专注时长目标')),
                description: Text(S.t('达成后在播放页提醒休息')),
                value: focusModeGoalMinutes,
                options: {
                  0: S.t('不设目标'),
                  15: S.f('{} 分钟', [15]),
                  25: S.f('{} 分钟', [25]),
                  45: S.f('{} 分钟', [45]),
                  60: S.f('{} 分钟', [60]),
                  90: S.f('{} 分钟', [90]),
                },
                fallbackLabel: S.t('不设目标'),
                onChanged: (value) async {
                  await FocusMode.setGoalMinutes(value);
                  setState(() {
                    focusModeGoalMinutes = value;
                  });
                },
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('诊断')),
            tiles: [
              SettingsTile.switchTile(
                leading: AnikumoIcons.error_outline_rounded,
                onToggle: (value) async {
                  showPlayerError = value ?? !showPlayerError;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.showPlayerError,
                    showPlayerError,
                  );
                  setState(() {});
                },
                title: Text(S.t('错误提示')),
                description: Text(S.t('显示播放器内部错误提示')),
                initialValue: showPlayerError,
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.bug_report_rounded,
                onToggle: (value) async {
                  playerDebugMode = value ?? !playerDebugMode;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.playerDebugMode,
                    playerDebugMode,
                  );
                  setState(() {});
                },
                title: Text(S.t('调试模式')),
                description: Text(S.t('记录播放器内部日志')),
                initialValue: playerDebugMode,
              ),
              SettingsDropdownTile<int>(
                leading: AnikumoIcons.receipt_long_rounded,
                title: Text(S.t('日志等级')),
                description: Text(S.t('播放器内部日志等级')),
                value: playerLogLevel,
                options: {
                  for (final entry in playerLogLevelMap.entries)
                    entry.key: S.t(entry.value),
                },
                fallbackLabel: '???',
                onChanged: updatePlayerLogLevel,
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('播放参数')),
            tiles: [
              SettingsTile.switchTile(
                leading: AnikumoIcons.speed_rounded,
                title: Text(S.t('按作品记忆倍速')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.rememberWorkSpeed,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.rememberWorkSpeed,
                    value ??
                        !readSettingOrDefault(SettingsKeys.rememberWorkSpeed),
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsSliderTile(
                leading: AnikumoIcons.speed_rounded,
                title: Text(S.t('默认倍速')),
                value: defaultPlaySpeed,
                min: 0.25,
                max: 3,
                divisions: 11,
                valueLabel: '${defaultPlaySpeed}x',
                onChanged: (value) => updateDefaultPlaySpeed(
                  double.parse(value.toStringAsFixed(2)),
                ),
              ),
              SettingsSliderTile(
                leading: AnikumoIcons.fast_forward_rounded,
                title: Text(S.t('长按倍速')),
                description: Text(S.t('长按屏幕或按住方向键时的倍速')),
                value: defaultShortcutForwardPlaySpeed,
                min: 1.25,
                max: 3,
                divisions: 7,
                valueLabel: '${defaultShortcutForwardPlaySpeed}x',
                onChanged: (value) => updateDefaultShortcutForwardPlaySpeed(
                  double.parse(value.toStringAsFixed(2)),
                ),
              ),
              SettingsSliderTile(
                leading: AnikumoIcons.swap_horiz_rounded,
                title: Text(S.t('方向键跳转')),
                description: Text(S.t('左右方向键的快进/快退秒数')),
                value: playerArrowKeySkipTime.toDouble(),
                min: 0,
                max: 15,
                divisions: 15,
                valueLabel: S.f('{} 秒', [playerArrowKeySkipTime]),
                onChanged: (value) {
                  final newArrowKeySkipTime = value.toInt();
                  if (newArrowKeySkipTime == playerArrowKeySkipTime) {
                    return;
                  }
                  GStorage.putSetting<int>(
                    SettingsKeys.arrowKeySkipTime,
                    newArrowKeySkipTime,
                  );
                  setState(() {
                    playerArrowKeySkipTime = newArrowKeySkipTime;
                  });
                },
              ),
              SettingsTile(
                leading: AnikumoIcons.skip_next_rounded,
                onPressed: (_) async {
                  await updateButtonSkipTime();
                },
                title: Text(S.t('跳过时长')),
                description: Text(S.t('顶栏跳过按钮的秒数')),
                value: Text(S.f('{} 秒', [playerButtonSkipTime])),
              ),
              SettingsSliderTile(
                leading: AnikumoIcons.timer_rounded,
                title: Text(S.t('控制栏消失时间')),
                description: Text(S.t('播放控制器自动隐藏前的停留时长')),
                value: playerControllerLayerDisappearSeconds,
                min: _minPlayerControllerLayerDisappearSeconds,
                max: _maxPlayerControllerLayerDisappearSeconds,
                divisions: _playerControllerLayerDisappearDivisions,
                valueLabel: formatPlayerControllerLayerDisappearSeconds(
                  playerControllerLayerDisappearSeconds,
                ),
                onChanged: updatePlayerControllerLayerDisappearSeconds,
              ),
              SettingsDropdownTile<PlayerAspectRatio>(
                leading: AnikumoIcons.aspect_ratio_rounded,
                title: Text(S.t('默认视频比例')),
                value: defaultAspectRatioMode,
                options: {
                  for (final mode in PlayerAspectRatio.values)
                    mode: S.t(mode.label),
                },
                onChanged: updateDefaultAspectRatioMode,
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('字幕')),
            tiles: [
              SettingsTile(
                leading: AnikumoIcons.key_rounded,
                title: Text(S.t('字幕服务密钥')),
                description: Text(
                  onlineSubtitleApiKey.isNotEmpty
                      ? S.t('已设置（内容隐藏）— 在线字幕可用')
                      : S.t('未设置 — 在线字幕不可用'),
                ),
                onPressed: (_) => _editOnlineSubtitleApiKey(),
              ),
              SettingsTile(
                leading: AnikumoIcons.add_link_rounded,
                title: Text(S.t('自填字幕源')),
                description: Text(
                  customSubtitleSourceUrl.isNotEmpty
                      ? S.t('已设置 — 按作品名与集数从你的地址搜索字幕')
                      : S.t('未设置 — 应用不内置字幕源，地址由你自己填写'),
                ),
                onPressed: (_) => _editCustomSubtitleSource(),
              ),
              SettingsTile(
                leading: AnikumoIcons.info_outline_rounded,
                title: Text(S.t('这个密钥做什么')),
                description: Text(
                  S.t('填入后，播放器的字幕面板可以按作品名在线搜索并下载字幕；密钥只保存在本机，不填则该入口保持关闭。'),
                ),
              ),
              // Batch 285 (#18): subtitle style.
              SettingsDropdownTile<double>(
                leading: AnikumoIcons.format_size_rounded,
                title: Text(S.t('字幕字号')),
                value: subtitleFontScale,
                options: {
                  for (final scale in SubtitleStyleSettings.fontScaleOptions)
                    scale: '${scale}x',
                },
                fallbackLabel: '1.0x',
                onChanged: (value) async {
                  await GStorage.putSetting<double>(
                    SettingsKeys.subtitleFontScale,
                    value,
                  );
                  setState(() => subtitleFontScale = value);
                },
              ),
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.color_lens_rounded,
                title: Text(S.t('字幕颜色')),
                value: subtitleColorPreset,
                options: {
                  'pink': S.t('粉'),
                  'white': S.t('白'),
                  'yellow': S.t('黄'),
                  'black': S.t('黑'),
                },
                fallbackLabel: S.t('粉'),
                onChanged: (value) async {
                  await GStorage.putSetting<String>(
                    SettingsKeys.subtitleColorPreset,
                    value,
                  );
                  setState(() => subtitleColorPreset = value);
                },
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.subtitles_rounded,
                onToggle: (value) async {
                  subtitleOutline = value ?? !subtitleOutline;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.subtitleOutline,
                    subtitleOutline,
                  );
                  setState(() {});
                },
                title: Text(S.t('字幕描边')),
                description: Text(S.t('给字幕文字加对比色描边')),
                initialValue: subtitleOutline,
              ),
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.subtitles_rounded,
                title: Text(S.t('字幕背景')),
                value: subtitleBackground,
                options: {'none': S.t('无'), 'translucent': S.t('半透明黑')},
                fallbackLabel: S.t('无'),
                onChanged: (value) async {
                  await GStorage.putSetting<String>(
                    SettingsKeys.subtitleBackground,
                    value,
                  );
                  setState(() => subtitleBackground = value);
                },
              ),
              SettingsDropdownTile<double>(
                leading: AnikumoIcons.subtitles_rounded,
                title: Text(S.t('字幕底部边距')),
                value: subtitleBottomPadding,
                options: {
                  for (final padding
                      in SubtitleStyleSettings.bottomPaddingOptions)
                    padding: '${padding.toInt()}',
                },
                fallbackLabel: '24',
                onChanged: (value) async {
                  await GStorage.putSetting<double>(
                    SettingsKeys.subtitleBottomPadding,
                    value,
                  );
                  setState(() => subtitleBottomPadding = value);
                },
              ),
              // Batch 305 (#20): imported subtitle font,
              // sharing the novel reader's font catalog.
              SettingsTile(
                leading: AnikumoIcons.font_download_rounded,
                title: Text(S.t('字幕字体')),
                description: Text(
                  SubtitleFonts.selected.isEmpty
                      ? S.t('系统字体')
                      : SubtitleFonts.list()
                                .where(
                                  (f) => f.family == SubtitleFonts.selected,
                                )
                                .map((f) => f.name)
                                .firstOrNull ??
                            S.t('系统字体'),
                ),
                onPressed: (_) async {
                  await showSubtitleFontDialog(context);
                  setState(() {});
                },
              ),
            ],
          ),
          // Batch 305 (#19/#29): gesture map + watermark.
          const GestureMapSettingsSection(),
          const GamepadSettingsSection(),
          // B320 (#1/#2): TV big-screen mode + DLNA server.
          const TvDlnaSettingsSection(),
          // B322 (#6/#7): frame interpolation + HDR tone mapping.
          const DisplayEnhanceSettingsSection(),
          // B369 (#7): default picture filter preset.
          const VideoFilterSettingsSection(),
          const WatermarkSettingsSection(),
          const VrGyroHeadsetSettingsSection(),
          // B332 (#27): smart playback speed.
          const SmartSpeedSettingsSection(),
          // B356 (#29): adaptive playback quality.
          const AdaptiveQualitySettingsSection(),
          // B357 (#33-36): watch env / headset / split / search weights.
          const WatchEnvSettingsSection(),
          SettingsSection(
            tiles: [
              SettingsTile(
                leading: AnikumoIcons.settings_backup_restore_rounded,
                onPressed: (_) => resetPlayerSettings(),
                title: Text(S.t('恢复默认设置')),
                description: Text(S.t('将播放相关设置恢复为默认值')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
