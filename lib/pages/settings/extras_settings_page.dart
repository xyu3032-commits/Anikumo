import 'dart:async';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/pages/settings/player_enhance_page.dart';
import 'package:anikumo/pages/settings/anime_feature_repo_page.dart';
import 'package:anikumo/pages/settings/anime_stats_page.dart';
import 'package:anikumo/pages/insights/watch_notes_page.dart';
import 'package:anikumo/pages/insights/web_remote_page.dart';
import 'package:anikumo/bean/widget/motion_kit.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/anime/anime_features.dart';
import 'package:anikumo/pages/discover/ai_key_sheet.dart';
import 'package:anikumo/pages/settings/local_model_page.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/notifications/notification_groups.dart';
import 'package:anikumo/services/notifications/notification_keyword_filter.dart';
import 'package:anikumo/services/privacy/guest_time_limit.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/platform/platform_companions.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/startup_page.dart';
import 'package:anikumo/bean/settings/theme_provider.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/ui/app_extras.dart';
import 'package:anikumo/services/ui/accessibility.dart';
import 'package:anikumo/services/ui/custom_font.dart';
import 'package:anikumo/services/ui/glass_style.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';

/// Batch 15 control center: the twelve "big features" that are
/// settings-shaped live here (text scale, start tab, scheduled
/// dark, smooth mode, PIN lock, title filter), plus entries to
/// the storage manager, unified history search, watching
/// progress and the CSV export.
class ExtrasSettingsPage extends StatefulWidget {
  const ExtrasSettingsPage({super.key});

  @override
  State<ExtrasSettingsPage> createState() => _ExtrasSettingsPageState();
}

class _ExtrasSettingsPageState extends State<ExtrasSettingsPage> {
  // B396 (#6): guest-hidden tiles below must vanish /
  // return at once when guest mode flips under this page.
  void _onGuestChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    PrivacyGate.guestRevision.addListener(_onGuestChanged);
  }

  @override
  void dispose() {
    PrivacyGate.guestRevision.removeListener(_onGuestChanged);
    super.dispose();
  }

  Future<void> _setSmoothMode(bool value) async {
    if (value) {
      await GStorage.putSetting(
        SettingsKeys.glassLevelBackup,
        GlassStyle.level,
      );
      await GlassStyle.setLevel(GlassStyle.levelOff);
      await GStorage.putSetting(SettingsKeys.mangaImageQuality, 'saver');
    } else {
      final backup = GStorage.getSetting(SettingsKeys.glassLevelBackup);
      await GlassStyle.setLevel(backup >= 0 ? backup : GlassStyle.levelLight);
      await GStorage.putSetting(SettingsKeys.mangaImageQuality, '');
    }
    await SmoothMode.setEnabled(value);
    if (mounted) setState(() {});
  }

  Future<void> _pickQuietTime(SettingKey<int> key) async {
    final minute = readSettingOrDefault(key).clamp(0, 1439);
    final result = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    if (result == null) return;
    await GStorage.putSetting(key, result.hour * 60 + result.minute);
    if (mounted) setState(() {});
  }

  // B374 (#35): daily digest time (hour + minute keys).
  Future<void> _pickDigestTime() async {
    final result = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: readSettingOrDefault(SettingsKeys.dailyDigestHour).clamp(0, 23),
        minute: readSettingOrDefault(
          SettingsKeys.dailyDigestMinute,
        ).clamp(0, 59),
      ),
    );
    if (result == null) return;
    await GStorage.putSetting(SettingsKeys.dailyDigestHour, result.hour);
    await GStorage.putSetting(SettingsKeys.dailyDigestMinute, result.minute);
    if (mounted) setState(() {});
  }

  String _digestTimeLabel() {
    final hour = readSettingOrDefault(
      SettingsKeys.dailyDigestHour,
    ).clamp(0, 23);
    final minute = readSettingOrDefault(
      SettingsKeys.dailyDigestMinute,
    ).clamp(0, 59);
    return TimeOfDay(hour: hour, minute: minute).format(context);
  }

  String _quietTimeLabel(SettingKey<int> key) {
    final minute = readSettingOrDefault(key).clamp(0, 1439);
    return TimeOfDay(hour: minute ~/ 60, minute: minute % 60).format(context);
  }

  Future<void> _exportHistory() async {
    final histories = inject<IHistoryRepository>().getAllHistories();
    final manga = MangaLibraryStore.loadProgressList();
    final docs = await getApplicationDocumentsDirectory();
    final animeFile = File('${docs.path}/anikumo_anime_history.csv');
    final mangaFile = File('${docs.path}/anikumo_manga_history.csv');
    await animeFile.writeAsString(buildAnimeHistoryCsv(histories));
    await mangaFile.writeAsString(buildMangaHistoryCsv(manga));
    await Clipboard.setData(
      ClipboardData(text: '${animeFile.path}\n${mangaFile.path}'),
    );
    AnikumoDialog.showToast(
      message: S.f('已导出 {} 条动漫 + {} 条漫画记录，文件路径已复制', [
        histories.length,
        manga.length,
      ]),
    );
  }

  Future<void> _pinDialog({required bool changing}) async {
    final firstController = TextEditingController();
    final secondController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(changing ? S.t('修改 PIN') : S.t('设置 PIN（4-6 位数字）')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (changing)
              TextField(
                controller: secondController,
                keyboardType: TextInputType.number,
                obscureText: true,
                decoration: InputDecoration(labelText: S.t('当前 PIN')),
              ),
            TextField(
              controller: firstController,
              keyboardType: TextInputType.number,
              obscureText: true,
              decoration: InputDecoration(labelText: S.t('新 PIN')),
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
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (result != true) return;
    final pin = firstController.text.trim();
    if (pin.length < 4 || pin.length > 6 || int.tryParse(pin) == null) {
      AnikumoDialog.showToast(message: S.t('PIN 需为 4-6 位数字'));
      return;
    }
    if (changing && !PinLock.verify(secondController.text.trim())) {
      PinLock.registerFailure();
      final wait = PinLock.lockRemainingSeconds();
      AnikumoDialog.showToast(
        message: wait > 0
            ? S.f('PIN 输入错误次数过多，请 {} 秒后再试', [wait])
            : S.t('当前 PIN 不对'),
      );
      return;
    }
    await PinLock.setPin(pin);
    if (mounted) setState(() {});
    AnikumoDialog.showToast(message: S.t('应用锁已开启，下次打开 App 需要 PIN'));
  }

  /// B376 (M5): turning the PIN lock off requires the
  /// current PIN (attempt-limited like a change) —
  /// anyone holding the unlocked phone must not simply
  /// tap the lock away.
  Future<void> _disablePin() async {
    final controller = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('输入当前 PIN 关闭应用锁')),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(labelText: S.t('当前 PIN')),
          onSubmitted: (_) => Navigator.pop(context, true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('确定')),
          ),
        ],
      ),
    );
    final pin = controller.text.trim();
    controller.dispose();
    if (result != true) return;
    if (!PinLock.verify(pin)) {
      PinLock.registerFailure();
      final wait = PinLock.lockRemainingSeconds();
      AnikumoDialog.showToast(
        message: wait > 0
            ? S.f('PIN 输入错误次数过多，请 {} 秒后再试', [wait])
            : S.t('当前 PIN 不对'),
      );
      return;
    }
    PinLock.registerSuccess();
    await PinLock.clear();
    if (mounted) setState(() {});
  }

  /// Batch 84: pick a ttf/otf file and apply it app-wide.
  Future<void> _importCustomFont() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['ttf', 'otf'],
      allowMultiple: false,
      withData: false,
    );
    final file = picked?.files.singleOrNull;
    final path = file?.path;
    if (file == null || path == null) {
      return;
    }
    if (!mounted) return;
    final provider = Provider.of<ThemeProvider>(context, listen: false);
    try {
      await CustomFontService.importAndApply(
        provider,
        pickedPath: path,
        name: file.name,
      );
      AnikumoDialog.showToast(message: S.f('字体已应用：{}', [file.name]));
    } catch (_) {
      AnikumoDialog.showToast(message: S.t('这个字体文件用不了，换一个试试'));
    }
    if (mounted) setState(() {});
  }

  /// Batch 84: back to the original (bundled / system)
  /// font.
  Future<void> _restoreDefaultFont() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('恢复默认字体？')),
        content: Text(
          S.f('将移除自定义字体「{}」，回到原来的字体。', [CustomFontService.displayName]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('恢复')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await CustomFontService.clear(
      Provider.of<ThemeProvider>(context, listen: false),
    );
    AnikumoDialog.showToast(message: S.t('已恢复默认字体'));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final textScale = GStorage.getSetting(SettingsKeys.textScaleFactor);
    // B379 （高5): same single source as 界面设置.
    final startPage = StartupPage.resolve();
    final scheduledDark = GStorage.getSetting(SettingsKeys.scheduledDark);
    // Batch 57: this page was the last settings page still
    // built from raw ListTiles — it now uses the same
    // SettingsDetailScaffold + SettingsList design system as
    // every other settings page. Controls and behavior are
    // unchanged, only the presentation layer moved.
    return SettingsDetailScaffold(
      title: Text(S.t('Anikumo 增强')),
      body: SettingsList(
        sections: [
          SettingsSection(
            title: Text(S.t('动漫扩展')),
            tiles: [
              SettingsTile(
                leading: AnikumoIcons.extension_rounded,
                title: Text(S.t('动漫功能仓库')),
                description: Text(S.t('可选功能包：装好立即生效，没装的不会出现在动漫区里')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const AnimeFeatureRepoPage(),
                  ),
                ),
              ),
              if (AnimeFeatures.isInstalled(AnimeFeatures.statsId))
                SettingsTile(
                  leading: AnikumoIcons.bar_chart_rounded,
                  title: Text(S.t('观影报告')),
                  description: Text(S.t('累计时长、看过的番与集数、最近 7 天节奏')),
                  onPressed: (context) => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const AnimeStatsPage()),
                  ),
                ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('显示')),
            tiles: [
              SettingsTile(
                leading: AnikumoIcons.format_size_rounded,
                title: Text(S.t('字体大小')),
                description: Text(S.t('全应用文字缩放')),
                // Batch 84: the four-segment switch is too
                // wide to share a row with the label — at
                // larger scales it crushed the label into a
                // one-character-wide vertical strip. It gets
                // its own full-width row instead.
                stackTrailing: true,
                trailing: Row(
                  children: [
                    Expanded(
                      child: Slider(
                        value: snapFontScale(textScale),
                        min: 0.8,
                        max: 1.5,
                        divisions: 14,
                        label: '${(snapFontScale(textScale) * 100).round()}%',
                        onChanged: (value) async {
                          await GStorage.putSetting(
                            SettingsKeys.textScaleFactor,
                            snapFontScale(value),
                          );
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '${(snapFontScale(textScale) * 100).round()}%',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
              SettingsTile(
                leading: Icons.format_line_spacing_rounded,
                title: Text(S.t('全局行距')),
                description: Text(S.t('0 为跟随主题；只影响未单独设行距的文字')),
                stackTrailing: true,
                trailing: Row(
                  children: [
                    Expanded(
                      child: Slider(
                        value: snapLineHeight(
                          readSettingOrDefault(SettingsKeys.globalLineHeight),
                        ),
                        min: 0,
                        max: 1.9,
                        divisions: 38,
                        onChanged: (value) async {
                          await GStorage.putSetting(
                            SettingsKeys.globalLineHeight,
                            value < 1.1 ? 0.0 : snapLineHeight(value),
                          );
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        readSettingOrDefault(SettingsKeys.globalLineHeight) <= 0
                            ? S.t('默认')
                            : snapLineHeight(
                                readSettingOrDefault(
                                  SettingsKeys.globalLineHeight,
                                ),
                              ).toStringAsFixed(2),
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
              SettingsTile(
                leading: Icons.menu_book_rounded,
                title: Text(S.t('阅读区字号')),
                description: Text(S.t('小说阅读器独立档位，叠加在阅读器字号之上')),
                stackTrailing: true,
                trailing: Row(
                  children: [
                    Expanded(
                      child: Slider(
                        value: snapReaderScale(
                          readSettingOrDefault(SettingsKeys.readerFontScale),
                        ),
                        min: 0.8,
                        max: 1.4,
                        divisions: 12,
                        onChanged: (value) async {
                          await GStorage.putSetting(
                            SettingsKeys.readerFontScale,
                            snapReaderScale(value),
                          );
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '${(snapReaderScale(readSettingOrDefault(SettingsKeys.readerFontScale)) * 100).round()}%',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
              SettingsTile(
                leading: Icons.format_line_spacing_rounded,
                title: Text(S.t('阅读区行距')),
                description: Text(S.t('小说阅读器独立行距档位')),
                stackTrailing: true,
                trailing: Row(
                  children: [
                    Expanded(
                      child: Slider(
                        value: snapReaderScale(
                          readSettingOrDefault(
                            SettingsKeys.readerLineHeightScale,
                          ),
                        ),
                        min: 0.8,
                        max: 1.4,
                        divisions: 12,
                        onChanged: (value) async {
                          await GStorage.putSetting(
                            SettingsKeys.readerLineHeightScale,
                            snapReaderScale(value),
                          );
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '${(snapReaderScale(readSettingOrDefault(SettingsKeys.readerLineHeightScale)) * 100).round()}%',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
              SettingsTile(
                leading: AnikumoIcons.font_download_outlined,
                title: Text(S.t('自定义字体')),
                description: Text(
                  CustomFontService.hasCustomFont
                      ? S.f('当前：{}', [CustomFontService.displayName])
                      : S.t('导入 ttf / otf 字体文件，全应用生效'),
                ),
                value: Text(
                  CustomFontService.hasCustomFont ? S.t('已启用') : S.t('未设置'),
                ),
                onPressed: (_) => _importCustomFont(),
              ),
              SettingsTile(
                leading: AnikumoIcons.restart_alt_rounded,
                title: Text(S.t('恢复默认字体')),
                description: Text(S.t('移除自定义字体，回到原来的字体')),
                enabled: CustomFontService.hasCustomFont,
                onPressed: (_) => _restoreDefaultFont(),
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.dark_mode_rounded,
                title: Text(S.t('定时深色模式')),
                description: Text(S.t('跟随系统时，21:00–06:00 自动深色')),
                initialValue: scheduledDark,
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.scheduledDark,
                    value ?? !scheduledDark,
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.home_rounded,
                title: Text(S.t('默认启动页')),
                description: Text(S.t('打开 App 时先显示的页面')),
                value: startPage,
                options: {
                  for (final entry in StartupPage.options.entries)
                    entry.key: S.t(entry.value),
                },
                onChanged: (value) async {
                  await StartupPage.set(value);
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('流畅')),
            tiles: [
              SettingsTile.switchTile(
                leading: AnikumoIcons.speed_rounded,
                title: Text(S.t('流畅模式')),
                description: Text(
                  S.t('关玻璃效果、停大部分入场动画（榜单 3D 入场除外）、漫画图片省流，换取最大流畅'),
                ),
                initialValue: SmoothMode.enabled,
                onToggle: (value) =>
                    _setSmoothMode(value ?? !SmoothMode.enabled),
              ),
            ],
          ),
          // Batch 306 (#13): accessibility. Font scale
          // lives in the 显示 section above (same
          // textScaleFactor); these two complete the set.
          SettingsSection(
            title: Text(S.t('无障碍')),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.contrast_rounded,
                title: Text(S.t('高对比度')),
                description: Text(S.t('文字与背景对比拉满，深色沉浸页同步生效')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.a11yHighContrast,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.a11yHighContrast,
                    value ??
                        !readSettingOrDefault(SettingsKeys.a11yHighContrast),
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile.switchTile(
                leading: Icons.motion_photos_off_rounded,
                title: Text(S.t('减少动画')),
                description: Text(S.t('关闭页面过渡与轨道动画，读屏与眩晕敏感更友好')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.a11yReduceMotion,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.a11yReduceMotion,
                    value ??
                        !readSettingOrDefault(SettingsKeys.a11yReduceMotion),
                  );
                  if (mounted) setState(() {});
                },
              ),
              // B338 (#40): large-text mode + honest reader
              // coverage statement.
              SettingsTile.switchTile(
                leading: Icons.text_fields_rounded,
                title: Text(S.t('大字模式')),
                description: Text(S.t('全局字号再放大，配合字体缩放使用；过大时卡片文字可能截断')),
                initialValue: readSettingOrDefault(SettingsKeys.a11yLargeText),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.a11yLargeText,
                    value ?? !readSettingOrDefault(SettingsKeys.a11yLargeText),
                  );
                  if (mounted) setState(() {});
                },
              ),
              // B395 (#39): screen-reader mode.
              SettingsTile.switchTile(
                leading: Icons.record_voice_over_rounded,
                title: Text(S.t('无障碍朗读模式')),
                description: Text(
                  S.t('强制读屏导航语义、停动画、加粗文字，配合系统读屏使用；视频画面与弹幕仍无法朗读'),
                ),
                initialValue: readSettingOrDefault(
                  SettingsKeys.a11yScreenReaderMode,
                ),
                onToggle: (value) async {
                  final next =
                      value ??
                      !readSettingOrDefault(SettingsKeys.a11yScreenReaderMode);
                  await GStorage.putSetting(
                    SettingsKeys.a11yScreenReaderMode,
                    next,
                  );
                  if (next) {
                    SemanticsBinding.instance.ensureSemantics();
                  }
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile(
                leading: Icons.record_voice_over_rounded,
                title: Text(S.t('读屏覆盖范围')),
                description: Text(
                  S.t(
                    '主导航、发现与设置入口、测速排行、搜索补全、生日与对比导出已加语义标签，焦点按视觉顺序移动；视频画面与弹幕为画布内容，读屏无法朗读',
                  ),
                ),
              ),
            ],
          ),
          // Batch 307 (#14/#25/#28): platform companions.
          // Degradation boundaries are stated in the tile
          // descriptions, not hidden.
          SettingsSection(
            title: Text(S.t('平台伴侣')),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.directions_car_rounded,
                title: Text(S.t('车载模式')),
                description: Text(S.t('连接车机时可浏览继续观看与收藏并控制播放，只音频不视频')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.androidAutoEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.androidAutoEnabled,
                    value ??
                        !readSettingOrDefault(SettingsKeys.androidAutoEnabled),
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile(
                leading: Icons.directions_car_rounded,
                title: Text(S.t('车载大按钮模式')),
                description: Text(S.t('大字大钮横屏界面，继续观看/搜索/下载/设置')),
                onPressed: (_) => context.pushNamed('/tab/discover/car-mode'),
              ),
              SettingsTile.switchTile(
                leading: Icons.watch_rounded,
                title: Text(S.t('手表伴侣')),
                description: Text(S.t('播放控制与更新提醒同步到手表，无独立手表应用')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.wearCompanionEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.wearCompanionEnabled,
                    value ??
                        !readSettingOrDefault(
                          SettingsKeys.wearCompanionEnabled,
                        ),
                  );
                  if (mounted) setState(() {});
                },
              ),
              if (DesktopMultiWindow.supported)
                SettingsTile.switchTile(
                  leading: Icons.web_asset_rounded,
                  title: Text(S.t('桌面多窗口')),
                  description: Text(S.t('新窗口是独立实例，资料共用、播放状态不共享')),
                  initialValue: readSettingOrDefault(
                    SettingsKeys.desktopMultiWindowEnabled,
                  ),
                  onToggle: (value) async {
                    await GStorage.putSetting(
                      SettingsKeys.desktopMultiWindowEnabled,
                      value ??
                          !readSettingOrDefault(
                            SettingsKeys.desktopMultiWindowEnabled,
                          ),
                    );
                    if (mounted) setState(() {});
                  },
                ),
              if (DesktopMultiWindow.supported &&
                  readSettingOrDefault(SettingsKeys.desktopMultiWindowEnabled))
                SettingsTile(
                  leading: Icons.open_in_new_rounded,
                  title: Text(S.t('在新窗口打开继续观看')),
                  onPressed: (_) async {
                    final ok = await DesktopMultiWindow.openWindow(
                      Uri.parse('anikumo://continue'),
                    );
                    if (!ok && mounted) {
                      AnikumoDialog.showToast(message: S.t('无法打开新窗口'));
                    }
                  },
                ),
            ],
          ),
          // Batch 313 (#21-#26): notes / spoiler guard /
          // achievements / preload / web remote.
          SettingsSection(
            title: Text(S.t('观看工具')),
            tiles: [
              SettingsTile(
                leading: Icons.note_alt_outlined,
                title: Text(S.t('观看笔记')),
                description: Text(S.t('时间戳笔记，按作品汇总可导出')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const WatchNotesPage()),
                ),
              ),
              SettingsTile.switchTile(
                leading: Icons.visibility_off_outlined,
                title: Text(S.t('防剧透模式')),
                description: Text(S.t('未看集数的标题与剧照打码，看过自动解锁')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.spoilerGuardEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.spoilerGuardEnabled,
                    value ??
                        !readSettingOrDefault(SettingsKeys.spoilerGuardEnabled),
                  );
                  if (mounted) setState(() {});
                },
              ),
              // Batch 358 (#39): spoiler text guard.
              SettingsTile.switchTile(
                leading: Icons.visibility_off_outlined,
                title: Text(S.t('剧透文本防护')),
                description: Text(S.t('评论与简介里疑似剧透的内容打码，点击才看；疑似剧透的弹幕不显示')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.spoilerTextGuardEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.spoilerTextGuardEnabled,
                    value ??
                        !readSettingOrDefault(
                          SettingsKeys.spoilerTextGuardEnabled,
                        ),
                  );
                  if (mounted) setState(() {});
                },
              ),
              if (readSettingOrDefault(
                SettingsKeys.spoilerTextGuardEnabled,
              )) ...[
                SettingsTile(
                  leading: Icons.tune_rounded,
                  title: Text(S.t('防护强度')),
                  description: Text(S.t('严格档还会打码提到具体集数的内容')),
                  trailing: Text(switch (readSettingOrDefault(
                    SettingsKeys.spoilerTextStrength,
                  )) {
                    0 => S.t('轻'),
                    2 => S.t('严格'),
                    _ => S.t('标准'),
                  }),
                  onPressed: (context) async {
                    final picked = await AnikumoDialog.show<int>(
                      builder: (dialogContext) => SimpleDialog(
                        title: Text(S.t('防护强度')),
                        children: [
                          for (final option in const [0, 1, 2])
                            SimpleDialogOption(
                              onPressed: () => AnikumoDialog.dismiss(
                                context: dialogContext,
                                popWith: option,
                              ),
                              child: Text(switch (option) {
                                0 => S.t('轻'),
                                2 => S.t('严格'),
                                _ => S.t('标准'),
                              }),
                            ),
                        ],
                      ),
                    );
                    if (picked == null) return;
                    await GStorage.putSetting(
                      SettingsKeys.spoilerTextStrength,
                      picked,
                    );
                    if (mounted) setState(() {});
                  },
                ),
                SettingsTile.switchTile(
                  leading: Icons.smart_toy_outlined,
                  title: Text(S.t('AI 辅助判定')),
                  description: Text(S.t('打码处可让 AI 判断是否真剧透，会消耗 AI 额度')),
                  initialValue: readSettingOrDefault(
                    SettingsKeys.spoilerTextUseAi,
                  ),
                  onToggle: (value) async {
                    await GStorage.putSetting(
                      SettingsKeys.spoilerTextUseAi,
                      value ??
                          !readSettingOrDefault(SettingsKeys.spoilerTextUseAi),
                    );
                    if (mounted) setState(() {});
                  },
                ),
              ],
              SettingsTile(
                leading: Icons.emoji_events_outlined,
                title: Text(S.t('成就徽章')),
                description: Text(S.t('集数、连打卡、收藏、下载与弹幕徽章')),
                onPressed: (context) =>
                    context.pushNamed('/tab/discover/achievements'),
              ),
              SettingsTile.switchTile(
                leading: Icons.fast_forward_rounded,
                title: Text(S.t('下一集预加载')),
                description: Text(S.t('提前解析并预热下一集开头，切集更快；预热流量不计入流量用量')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.nextEpisodePreloadEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.nextEpisodePreloadEnabled,
                    value ??
                        !readSettingOrDefault(
                          SettingsKeys.nextEpisodePreloadEnabled,
                        ),
                  );
                  if (mounted) setState(() {});
                },
              ),
              if (readSettingOrDefault(
                SettingsKeys.nextEpisodePreloadEnabled,
              )) ...[
                SettingsTile.switchTile(
                  leading: Icons.wifi_rounded,
                  title: Text(S.t('仅 Wi-Fi 预加载')),
                  description: Text(S.t('移动网络下不预加载下一集')),
                  initialValue: readSettingOrDefault(
                    SettingsKeys.nextEpisodePreloadWifiOnly,
                  ),
                  onToggle: (value) async {
                    await GStorage.putSetting(
                      SettingsKeys.nextEpisodePreloadWifiOnly,
                      value ??
                          !readSettingOrDefault(
                            SettingsKeys.nextEpisodePreloadWifiOnly,
                          ),
                    );
                    if (mounted) setState(() {});
                  },
                ),
                SettingsDropdownTile<int>(
                  leading: Icons.timer_outlined,
                  title: Text(S.t('预加载时长')),
                  description: Text(S.t('预热下一集开头的秒数')),
                  value: readSettingOrDefault(
                    SettingsKeys.nextEpisodePreloadHeadSeconds,
                  ),
                  options: {
                    0: S.t('只解析不预热'),
                    15: S.f('{} 秒', [15]),
                    30: S.f('{} 秒', [30]),
                    60: S.f('{} 秒', [60]),
                  },
                  onChanged: (value) async {
                    await GStorage.putSetting(
                      SettingsKeys.nextEpisodePreloadHeadSeconds,
                      value,
                    );
                    if (mounted) setState(() {});
                  },
                ),
              ],
              SettingsTile(
                leading: Icons.settings_remote_outlined,
                title: Text(S.t('网页遥控器')),
                description: Text(S.t('同局域网浏览器控制播放，配对码防蹭，默认关闭')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const WebRemotePage()),
                ),
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('提醒')),
            tiles: [
              // Batch 300 (#17): clipboard work-link prompt.
              SettingsTile.switchTile(
                leading: Icons.content_paste_rounded,
                title: Text(S.t('剪贴板作品链接提示')),
                description: Text(S.t('打开 App 时剪贴板里有作品链接就提示打开')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.clipboardLinkPromptEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.clipboardLinkPromptEnabled,
                    value ??
                        !readSettingOrDefault(
                          SettingsKeys.clipboardLinkPromptEnabled,
                        ),
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile.switchTile(
                leading: Icons.do_not_disturb_on_outlined,
                title: Text(S.t('通知免打扰时段')),
                description: Text(S.t('时段内通知排队，时段结束后补发（最多排 50 条）；起止相同为全天')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.notificationQuietEnabled,
                ),
                onToggle: (value) async {
                  final enabled =
                      value ??
                      !readSettingOrDefault(
                        SettingsKeys.notificationQuietEnabled,
                      );
                  await GStorage.putSetting(
                    SettingsKeys.notificationQuietEnabled,
                    enabled,
                  );
                  // B383 (#20): turning quiet hours off
                  // flushes the queued pings at once.
                  if (!enabled) {
                    unawaited(UpdateNotificationService.flushQueuedPings());
                  }
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile(
                leading: Icons.bedtime_outlined,
                title: Text(S.t('免打扰开始时间')),
                description: Text(
                  _quietTimeLabel(SettingsKeys.notificationQuietStart),
                ),
                onPressed: (_) =>
                    _pickQuietTime(SettingsKeys.notificationQuietStart),
              ),
              SettingsTile(
                leading: Icons.wb_sunny_outlined,
                title: Text(S.t('免打扰结束时间')),
                description: Text(
                  _quietTimeLabel(SettingsKeys.notificationQuietEnd),
                ),
                onPressed: (_) =>
                    _pickQuietTime(SettingsKeys.notificationQuietEnd),
              ),
              // B383 (#20): per-group notification switches.
              for (final (group, label, desc) in const [
                (
                  NotificationGroups.updates,
                  '更新提醒通知',
                  '动漫/小说/影视更新；关掉后只记站内通知中心',
                ),
                (NotificationGroups.downloads, '下载完成通知', '关掉后只记站内通知中心'),
                (NotificationGroups.digest, '每日摘要通知', '关掉后只记站内通知中心'),
                (NotificationGroups.other, '其他通知', '成就、周报、同步与备份等；关掉后只记站内通知中心'),
              ])
                SettingsTile.switchTile(
                  leading: Icons.notifications_none_rounded,
                  title: Text(S.t(label)),
                  description: Text(S.t(desc)),
                  initialValue: NotificationGroups.groupEnabled(group),
                  onToggle: (value) async {
                    await NotificationGroups.setGroupEnabled(
                      group,
                      value ?? !NotificationGroups.groupEnabled(group),
                    );
                    if (mounted) setState(() {});
                  },
                ),
              // B392 (#19): keyword filter for update pings.
              SettingsTile(
                leading: Icons.filter_alt_outlined,
                title: Text(S.t('通知关键词过滤')),
                description: Text(
                  NotificationKeywordFilter.keywords.isEmpty
                      ? S.t('未设置，更新通知全部推送')
                      : S.f('只推送含关键词的更新：{}', [
                          NotificationKeywordFilter.keywords.join(', '),
                        ]),
                ),
                onPressed: (context) async {
                  final controller = TextEditingController(
                    text: NotificationKeywordFilter.keywords.join(', '),
                  );
                  final saved = await showDialog<bool>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: Text(S.t('通知关键词过滤')),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            S.t(
                              '动漫/小说/影视更新通知只推送标题或内容含任一关键词的，站内通知中心不受影响，下载与摘要通知不筛选。留空为全部推送。',
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: controller,
                            decoration: InputDecoration(
                              hintText: S.t('关键词，逗号或空格分隔'),
                            ),
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext, false),
                          child: Text(S.t('取消')),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dialogContext, true),
                          child: Text(S.t('保存')),
                        ),
                      ],
                    ),
                  );
                  if (saved == true) {
                    await NotificationKeywordFilter.save(controller.text);
                  }
                  controller.dispose();
                  if (mounted) setState(() {});
                },
              ),
              // B374 (#35): daily update digest.
              SettingsTile.switchTile(
                leading: Icons.summarize_outlined,
                title: Text(S.t('通知每日摘要')),
                description: Text(S.t('每天固定时间汇总更新提醒一报，当天没更新不打扰')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.dailyDigestEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.dailyDigestEnabled,
                    value ??
                        !readSettingOrDefault(SettingsKeys.dailyDigestEnabled),
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile(
                leading: Icons.schedule_outlined,
                title: Text(S.t('摘要时间')),
                description: Text(_digestTimeLabel()),
                onPressed: (_) => _pickDigestTime(),
              ),
              // B374 (#36): playback do-not-disturb.
              SettingsTile.switchTile(
                leading: Icons.do_not_disturb_outlined,
                title: Text(S.t('播放勿扰')),
                description: Text(S.t('播放中提示先排队，暂停或退出后汇总显示')),
                initialValue: readSettingOrDefault(
                  SettingsKeys.playbackDndEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.playbackDndEnabled,
                    value ??
                        !readSettingOrDefault(SettingsKeys.playbackDndEnabled),
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile.switchTile(
                leading: Icons.notifications_rounded,
                title: Text(S.t('追番更新通知')),
                description: Text(S.t('打开 App 时检查在看的番剧，有新集就通知')),
                initialValue: GStorage.getSetting(
                  SettingsKeys.notifyAnimeUpdates,
                ),
                onToggle: (value) async {
                  final enabled =
                      value ??
                      !GStorage.getSetting(SettingsKeys.notifyAnimeUpdates);
                  await GStorage.putSetting(
                    SettingsKeys.notifyAnimeUpdates,
                    enabled,
                  );
                  if (enabled) {
                    if (!await UpdateNotificationService.requestPermission()) {
                      AnikumoDialog.showToast(
                        message: S.t('通知权限未开启，请到系统设置里允许 Anikumo 通知'),
                      );
                    }
                    unawaited(
                      UpdateNotificationService.runChecksIfEnabled(force: true),
                    );
                  }
                  if (mounted) setState(() {});
                },
              ),
              // Batch 287 (#9): download-finished pings,
              // on by default (see the setting's default).
              SettingsTile.switchTile(
                leading: AnikumoIcons.download_rounded,
                title: Text(S.t('下载完成通知')),
                description: Text(S.t('动漫与漫画下载完成或失败时发系统通知')),
                initialValue: GStorage.getSetting(
                  SettingsKeys.notifyDownloadFinished,
                ),
                onToggle: (value) async {
                  final enabled =
                      value ??
                      !GStorage.getSetting(SettingsKeys.notifyDownloadFinished);
                  await GStorage.putSetting(
                    SettingsKeys.notifyDownloadFinished,
                    enabled,
                  );
                  if (enabled) {
                    if (!await UpdateNotificationService.requestPermission()) {
                      AnikumoDialog.showToast(
                        message: S.t('通知权限未开启，请到系统设置里允许 Anikumo 通知'),
                      );
                    }
                  }
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.inventory_2_rounded,
                title: Text(S.t('完结自动归档')),
                description: Text(S.t('在看的番剧全集播完且全部看完时，自动移入「看过」')),
                initialValue: GStorage.getSetting(
                  SettingsKeys.autoArchiveFinished,
                ),
                onToggle: (value) async {
                  final enabled =
                      value ??
                      !GStorage.getSetting(SettingsKeys.autoArchiveFinished);
                  await GStorage.putSetting(
                    SettingsKeys.autoArchiveFinished,
                    enabled,
                  );
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('安全')),
            tiles: [
              SettingsTile(
                leading: AnikumoIcons.lock_rounded,
                title: Text(S.t('应用锁（PIN）')),
                description: Text(PinLock.isEnabled ? S.t('已开启') : S.t('未开启')),
                trailing: PinLock.isEnabled
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => _pinDialog(changing: true),
                            child: Text(S.t('修改')),
                          ),
                          TextButton(
                            // B376 (M5): verify PIN before off.
                            onPressed: _disablePin,
                            child: Text(S.t('关闭')),
                          ),
                        ],
                      )
                    : TextButton(
                        onPressed: () => _pinDialog(changing: false),
                        child: Text(S.t('设置')),
                      ),
              ),
              // Batch 275 (#46): biometric lock — standalone
              // when no PIN is set, a shortcut on the PIN pad
              // when one is.
              SettingsTile.switchTile(
                leading: Icons.fingerprint,
                title: Text(S.t('生物识别锁')),
                description: Text(
                  S.t('用指纹 / 面容 / 设备密码解锁；已设 PIN 时作为 PIN 的快捷解锁'),
                ),
                initialValue: GStorage.getSetting(SettingsKeys.appLockEnabled),
                onToggle: (value) async {
                  final enable =
                      value ??
                      !GStorage.getSetting(SettingsKeys.appLockEnabled);
                  if (enable) {
                    if (!await PrivacyGate.canAuthenticate()) {
                      if (mounted) {
                        AnikumoDialog.showToast(
                          context: context,
                          message: S.t('这台设备没有可用的指纹 / 面容 / 锁屏密码'),
                        );
                      }
                      return;
                    }
                    if (!await PrivacyGate.authenticate()) {
                      return; // cancelled — stay off
                    }
                  } else if (!await PrivacyGate.authenticate()) {
                    // B376 (M5): turning the biometric lock
                    // off also requires verification.
                    if (mounted) setState(() {});
                    return;
                  }
                  await GStorage.putSetting(
                    SettingsKeys.appLockEnabled,
                    enable,
                  );
                  if (mounted) setState(() {});
                },
              ),
              // Batch 304 (#11): how long the app may stay
              // in the background before the lock asks again.
              SettingsTile(
                leading: AnikumoIcons.timer_rounded,
                title: Text(S.t('免锁时长')),
                description: Text(S.t('切到后台超过这个时长，回来要重新解锁')),
                trailing: Text(switch (PrivacyGate.graceMinutes) {
                  0 => S.t('立即锁定'),
                  -1 => S.t('仅冷启动'),
                  final minutes => S.f('{} 分钟', [minutes]),
                }),
                onPressed: (context) async {
                  final picked = await AnikumoDialog.show<int>(
                    builder: (dialogContext) => SimpleDialog(
                      title: Text(S.t('免锁时长')),
                      children: [
                        for (final option in const [0, 1, 5, 15, 30, -1])
                          SimpleDialogOption(
                            onPressed: () => AnikumoDialog.dismiss(
                              context: dialogContext,
                              popWith: option,
                            ),
                            child: Text(switch (option) {
                              0 => S.t('立即锁定'),
                              -1 => S.t('仅冷启动'),
                              _ => S.f('{} 分钟', [option]),
                            }),
                          ),
                      ],
                    ),
                  );
                  if (picked == null) return;
                  await GStorage.putSetting(
                    SettingsKeys.appLockGraceMinutes,
                    picked,
                  );
                  if (mounted) setState(() {});
                },
              ),
              // B375: privacy-space background relock timeout.
              // B387 (#13): disguised, this tile wears the
              // disguise name and a plain caption too.
              SettingsTile(
                leading: AnikumoIcons.timer_rounded,
                title: Text(
                  PrivacySpace.disguiseEnabled
                      ? (PrivacySpace.disguiseName.isEmpty
                            ? S.t('数据管理')
                            : PrivacySpace.disguiseName)
                      : S.t('隐私空间重锁'),
                ),
                description: Text(
                  PrivacySpace.disguiseEnabled
                      ? S.t('管理本机数据与显示选项')
                      : S.t('解锁后切到后台超过这个时长，回来隐私空间重新锁定'),
                ),
                trailing: Text(switch (PrivacySpace.relockMinutes) {
                  0 => S.t('立即锁定'),
                  -1 => S.t('仅冷启动'),
                  final minutes => S.f('{} 分钟', [minutes]),
                }),
                onPressed: (context) async {
                  final picked = await AnikumoDialog.show<int>(
                    builder: (dialogContext) => SimpleDialog(
                      title: Text(
                        PrivacySpace.disguiseEnabled
                            ? (PrivacySpace.disguiseName.isEmpty
                                  ? S.t('数据管理')
                                  : PrivacySpace.disguiseName)
                            : S.t('隐私空间重锁'),
                      ),
                      children: [
                        for (final option in const [0, 1, 5, 15, 30, -1])
                          SimpleDialogOption(
                            onPressed: () => AnikumoDialog.dismiss(
                              context: dialogContext,
                              popWith: option,
                            ),
                            child: Text(switch (option) {
                              0 => S.t('立即锁定'),
                              -1 => S.t('仅冷启动'),
                              _ => S.f('{} 分钟', [option]),
                            }),
                          ),
                      ],
                    ),
                  );
                  if (picked == null) return;
                  await GStorage.putSetting(
                    SettingsKeys.privacyRelockMinutes,
                    picked,
                  );
                  if (mounted) setState(() {});
                },
              ),
              // B392 (#17): privacy-space foreground idle
              // auto-lock (disguise-aware like the relock
              // tile above). B396 (#6): guestHidden — a
              // guest must not relax the idle lock, and
              // changing it requires the privacy PIN.
              if (!PrivacyGate.guestMode)
                SettingsTile(
                  leading: AnikumoIcons.timer_rounded,
                  title: Text(
                    PrivacySpace.disguiseEnabled
                        ? (PrivacySpace.disguiseName.isEmpty
                              ? S.t('数据管理')
                              : PrivacySpace.disguiseName)
                        : S.t('隐私空间闲置锁定'),
                  ),
                  description: Text(
                    PrivacySpace.disguiseEnabled
                        ? S.t('管理本机数据与显示选项')
                        : S.t('解锁后无操作超过这个时长，隐私空间自动重新锁定'),
                  ),
                  trailing: Text(
                    PrivacySpace.idleLockMinutes <= 0
                        ? S.t('关闭')
                        : S.f('{} 分钟', [PrivacySpace.idleLockMinutes]),
                  ),
                  onPressed: (context) async {
                    // B396 (#6): PIN-gated change.
                    if (!await confirmPrivacySettingChange(context)) return;
                    if (!context.mounted) return;
                    final picked = await AnikumoDialog.show<int>(
                      builder: (dialogContext) => SimpleDialog(
                        title: Text(
                          PrivacySpace.disguiseEnabled
                              ? (PrivacySpace.disguiseName.isEmpty
                                    ? S.t('数据管理')
                                    : PrivacySpace.disguiseName)
                              : S.t('隐私空间闲置锁定'),
                        ),
                        children: [
                          for (final option in const [0, 1, 5, 15, 30, 60])
                            SimpleDialogOption(
                              onPressed: () => AnikumoDialog.dismiss(
                                context: dialogContext,
                                popWith: option,
                              ),
                              child: Text(
                                option == 0
                                    ? S.t('关闭')
                                    : S.f('{} 分钟', [option]),
                              ),
                            ),
                        ],
                      ),
                    );
                    if (picked == null) return;
                    await GStorage.putSetting(
                      SettingsKeys.privacyIdleLockMinutes,
                      picked,
                    );
                    PrivacySpace.noteActivity();
                    if (mounted) setState(() {});
                  },
                ),
              // B372 (#26): long-session rest reminder.
              SettingsTile.switchTile(
                leading: AnikumoIcons.visibility_off_rounded,
                title: Text(S.t('久看休息提醒')),
                description: Text(S.t('连续观看达到时长后，在暂停或集末提醒休息')),
                initialValue: GStorage.getSetting(
                  SettingsKeys.restReminderEnabled,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.restReminderEnabled,
                    value ??
                        !GStorage.getSetting(SettingsKeys.restReminderEnabled),
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile(
                leading: AnikumoIcons.visibility_off_rounded,
                title: Text(S.t('休息提醒间隔')),
                description: Text(
                  S.f('连续观看 {} 分钟后提醒', [
                    GStorage.getSetting(SettingsKeys.restReminderMinutes),
                  ]),
                ),
                onPressed: (context) async {
                  final picked = await AnikumoDialog.show<int>(
                    builder: (dialogContext) => SimpleDialog(
                      title: Text(S.t('休息提醒间隔')),
                      children: [
                        for (final option in const [30, 45, 60, 90, 120])
                          SimpleDialogOption(
                            onPressed: () => AnikumoDialog.dismiss(
                              context: dialogContext,
                              popWith: option,
                            ),
                            child: Text(S.f('{} 分钟', [option])),
                          ),
                      ],
                    ),
                  );
                  if (picked == null) return;
                  await GStorage.putSetting(
                    SettingsKeys.restReminderMinutes,
                    picked,
                  );
                  if (mounted) setState(() {});
                },
              ),
              // Batch 275 (#47): guest mode.
              SettingsTile.switchTile(
                leading: AnikumoIcons.visibility_off_rounded,
                title: Text(S.t('访客模式')),
                description: Text(
                  // B387 (#13): disguised, no 隐私 wording.
                  PrivacySpace.disguiseEnabled
                      ? S.t('临时隐藏历史、收藏、分组、榜单、热力图与情绪日记（只隐藏显示，不删数据）；退出需验证')
                      : S.t(
                          '临时隐藏历史、收藏、分组、榜单、热力图、情绪日记与隐私入口（只隐藏显示，不删数据）；退出需验证隐私空间 PIN',
                        ),
                ),
                initialValue: GStorage.getSetting(SettingsKeys.guestMode),
                onToggle: (value) async {
                  final target =
                      value ?? !GStorage.getSetting(SettingsKeys.guestMode);
                  // B375: leaving guest mode is verified.
                  if (!target &&
                      PrivacyGate.guestMode &&
                      !await confirmExitGuestMode(context)) {
                    if (mounted) setState(() {});
                    return;
                  }
                  await PrivacyGate.setGuestMode(target);
                  if (mounted) setState(() {});
                },
              ),
              // B392 (#18): guest-mode time limit.
              // B396 (#6): guestHidden — a guest must not
              // extend their own limit, and changing it
              // requires the privacy PIN.
              if (!PrivacyGate.guestMode)
                SettingsTile(
                  leading: Icons.hourglass_bottom_rounded,
                  title: Text(S.t('访客可用时长')),
                  description: Text(S.t('到时后遮罩全屏，需输入隐私空间 PIN 退出访客模式才能继续')),
                  trailing: Text(
                    GuestTimeLimit.limitMinutes <= 0
                        ? S.t('不限')
                        : S.f('{} 分钟', [GuestTimeLimit.limitMinutes]),
                  ),
                  onPressed: (context) async {
                    // B396 (#6): PIN-gated change.
                    if (!await confirmPrivacySettingChange(context)) return;
                    if (!context.mounted) return;
                    final picked = await AnikumoDialog.show<int>(
                      builder: (dialogContext) => SimpleDialog(
                        title: Text(S.t('访客可用时长')),
                        children: [
                          for (final option in const [0, 15, 30, 60, 120, 240])
                            SimpleDialogOption(
                              onPressed: () => AnikumoDialog.dismiss(
                                context: dialogContext,
                                popWith: option,
                              ),
                              child: Text(
                                option == 0
                                    ? S.t('不限')
                                    : S.f('{} 分钟', [option]),
                              ),
                            ),
                        ],
                      ),
                    );
                    if (picked == null) return;
                    await GStorage.putSetting(
                      SettingsKeys.guestModeLimitMinutes,
                      picked,
                    );
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('播放')),
            tiles: [
              SettingsTile(
                leading: AnikumoIcons.play_circle_rounded,
                title: Text(S.t('播放增强')),
                description: Text(S.t('24 项播放优化 + 12 项播放功能')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PlayerEnhancePage(),
                  ),
                ),
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('内容')),
            tiles: [
              SettingsTile(
                leading: AnikumoIcons.filter_alt_rounded,
                title: Text(S.t('标题关键词过滤')),
                description: Text(S.t('含关键词的番剧不在热门/发现里出现')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const TitleFilterPage(),
                  ),
                ),
              ),
            ],
          ),
          // Batch 316: AI recommendation assistant. No key
          // ships in the app — the relay is the default
          // channel, a user-filled key goes direct.
          SettingsSection(
            title: Text(S.t('AI 助手')),
            tiles: [
              SettingsTile.switchTile(
                leading: AnikumoIcons.auto_awesome_outlined,
                title: Text(S.t('发现页显示 AI 助手入口')),
                description: Text(S.t('关掉后发现页不再显示入口')),
                initialValue: AiAssistantService.entryEnabled,
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.aiAssistantEntryEnabled,
                    value ?? !AiAssistantService.entryEnabled,
                  );
                  if (mounted) setState(() {});
                },
              ),
              // Batch 342: the app relay uses Slexer DeepSeek
              // only; a personal key may still name any model.
              SettingsTile(
                leading: AnikumoIcons.auto_awesome_rounded,
                title: Text(S.t('AI 模型')),
                description: Text(S.t('应用中转固定使用 DeepSeek；填自己的 key 后可自由填模型名')),
                // B346: a user-filled model name is
                // arbitrary-length; cap the value slot.
                value: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(
                    AiAssistantService.model,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                  ),
                ),
              ),
              SettingsTile(
                leading: AnikumoIcons.key_rounded,
                title: Text(S.t('自己的模型商 key')),
                description: Text(
                  AiAssistantService.usingUserKey
                      ? S.t('已用自己的 key 直连，不受应用额度限制')
                      : S.t('未填时走应用中转通道；填了直连，优先用你的'),
                ),
                value: Text(
                  AiAssistantService.usingUserKey ? S.t('已设置') : S.t('未设置'),
                ),
                onPressed: (_) async {
                  if (await showAiKeySheet(context) && mounted) {
                    setState(() {});
                  }
                },
              ),
              // B399-A: user-downloaded local models.
              SettingsTile(
                leading: AnikumoIcons.memory_rounded,
                title: Text(S.t('本地 AI 模型')),
                description: Text(S.t('下载并管理手机上的本地模型文件')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const LocalModelPage(),
                  ),
                ),
              ),
              SettingsTile(
                leading: AnikumoIcons.delete_outline_rounded,
                title: Text(S.t('清空对话历史')),
                description: Text(S.t('删除本机保存的 AI 对话')),
                onPressed: (_) async {
                  await AiAssistantService.clearHistory();
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
          SettingsSection(
            title: Text(S.t('数据')),
            tiles: [
              SettingsTile(
                leading: AnikumoIcons.storage_rounded,
                title: Text(S.t('存储管理')),
                description: Text(S.t('图片缓存、漫画下载、文档占用与清理')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const StorageManagePage(),
                  ),
                ),
              ),
              SettingsTile(
                leading: AnikumoIcons.history_rounded,
                title: Text(S.t('统一历史搜索')),
                description: Text(S.t('动漫观看 + 漫画阅读历史一起搜')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const UnifiedHistoryPage(),
                  ),
                ),
              ),
              SettingsTile(
                leading: AnikumoIcons.pie_chart_rounded,
                title: Text(S.t('追番进度总览')),
                description: Text(S.t('每部在看番剧看到第几话')),
                onPressed: (context) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WatchingProgressPage(),
                  ),
                ),
              ),
              SettingsTile(
                leading: AnikumoIcons.file_download_outlined,
                title: Text(S.t('导出历史 CSV')),
                description: Text(S.t('动漫 + 漫画记录导出为表格文件')),
                onPressed: (_) => _exportHistory(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// Title keyword filter editor (G7).
class TitleFilterPage extends StatefulWidget {
  const TitleFilterPage({super.key});

  @override
  State<TitleFilterPage> createState() => _TitleFilterPageState();
}

class _TitleFilterPageState extends State<TitleFilterPage> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final word = _controller.text.trim();
    if (word.isEmpty) return;
    final keywords = {...TitleFilterStore.loadKeywords(), word}.toList();
    await TitleFilterStore.saveKeywords(keywords);
    _controller.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final keywords = TitleFilterStore.loadKeywords();
    return Scaffold(
      appBar: AppBar(title: Text(S.t('标题关键词过滤'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  decoration: InputDecoration(
                    hintText: S.t('输入要屏蔽的关键词，如：剧场版'),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _add, child: Text(S.t('添加'))),
            ],
          ),
          const SizedBox(height: 16),
          if (keywords.isEmpty) Text(S.t('还没有关键词。添加后，标题含该词的番剧会从热门和发现里隐藏。')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final keyword in keywords)
                Chip(
                  deleteButtonTooltipMessage: S.t('删除'),
                  label: Text(
                    keyword,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onDeleted: () async {
                    await TitleFilterStore.saveKeywords([
                      for (final k in keywords)
                        if (k != keyword) k,
                    ]);
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Storage manager (G1).
class StorageManagePage extends StatefulWidget {
  const StorageManagePage({super.key});

  @override
  State<StorageManagePage> createState() => _StorageManagePageState();
}

class _StorageManagePageState extends State<StorageManagePage> {
  int _imageBytes = 0;
  int _downloadBytes = 0;
  int _docsBytes = 0;
  bool _loading = true;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<int> _dirSize(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    try {
      final temp = await getTemporaryDirectory();
      final image = await _dirSize(
        Directory('${temp.path}/libCachedImageData'),
      );
      final downloads = await MangaDownloadStore.totalSizeBytes();
      final docs = await getApplicationDocumentsDirectory();
      final docsSize = await _dirSize(docs);
      if (!mounted) return;
      setState(() {
        _imageBytes = image;
        _downloadBytes = downloads;
        _docsBytes = docsSize;
        _loading = false;
      });
    } catch (_) {
      // B379 （中）: a failed size walk used to leave the
      // spinner up forever; land in a retryable error.
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  String _label(int bytes) {
    final mb = bytes / (1024 * 1024);
    return mb >= 100
        ? '${mb.toStringAsFixed(0)} MB'
        : '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(S.t('存储管理'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(S.t('加载失败')),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _load, child: Text(S.t('重试'))),
                ],
              ),
            )
          : ListView(
              children: [
                ListTile(
                  title: Text(S.t('图片缓存')),
                  subtitle: Text(_label(_imageBytes)),
                  trailing: TextButton(
                    onPressed: () async {
                      final temp = await getTemporaryDirectory();
                      final dir = Directory('${temp.path}/libCachedImageData');
                      if (await dir.exists()) {
                        await dir.delete(recursive: true);
                      }
                      await _load();
                    },
                    child: Text(S.t('清理')),
                  ),
                ),
                ListTile(
                  title: Text(S.t('漫画下载')),
                  subtitle: Text(_label(_downloadBytes)),
                  trailing: TextButton(
                    onPressed: () async {
                      // B376: confirm before deleting every
                      // downloaded manga file.
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: Text(S.t('清理漫画下载？')),
                          content: Text(
                            S.f('将删除全部已下载漫画的文件（共 {}），不可恢复；需要时可重新下载。', [
                              _label(_downloadBytes),
                            ]),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(false),
                              child: Text(S.t('取消')),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(true),
                              child: Text(S.t('删除')),
                            ),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      await MangaDownloadStore.clearAll();
                      await _load();
                    },
                    child: Text(S.t('清理')),
                  ),
                ),
                ListTile(
                  title: Text(S.t('应用文档总量')),
                  subtitle: Text(_label(_docsBytes)),
                ),
                // B415: gap29 wiring toggles (were setting-only).
                for (final (label, key) in [
                  (S.t('源沙箱严格模式'), SettingsKeys.gapSandboxStrict),
                  (S.t('请求录制'), SettingsKeys.gapRequestRecorderEnabled),
                  (S.t('预下载多章'), SettingsKeys.gapPreDownloadEnabled),
                  (S.t('源健康巡检'), SettingsKeys.gapHealthPatrolEnabled),
                ])
                  SwitchListTile(
                    title: Text(label),
                    value: GStorage.getSetting(key),
                    onChanged: (v) async {
                      await GStorage.putSetting(key, v);
                      if (mounted) setState(() {});
                    },
                  ),
              ],
            ),
    );
  }
}

/// Unified history search (G5).
class UnifiedHistoryPage extends StatefulWidget {
  const UnifiedHistoryPage({super.key});

  @override
  State<UnifiedHistoryPage> createState() => _UnifiedHistoryPageState();
}

class _UnifiedHistoryPageState extends State<UnifiedHistoryPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final needle = _query.trim().toLowerCase();
    bool matches(String title) =>
        needle.isEmpty || title.toLowerCase().contains(needle);
    final anime = [
      for (final h in inject<IHistoryRepository>().getAllHistories())
        if (matches(
          h.bangumiItem.nameCn.isNotEmpty
              ? h.bangumiItem.nameCn
              : h.bangumiItem.name,
        ))
          h,
    ];
    final manga = [
      for (final p in MangaLibraryStore.loadProgressList())
        if (matches(p.mangaTitle)) p,
    ];
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          decoration: InputDecoration(
            hintText: S.t('搜索全部历史'),
            border: InputBorder.none,
          ),
          onChanged: (value) => setState(() => _query = value),
        ),
      ),
      body: ListView(
        children: [
          if (anime.isNotEmpty) ...[
            _SectionTitle(S.t('动漫历史')),
            for (var i = 0; i < anime.length; i++)
              SlideInX(
                delay: Duration(milliseconds: i * 30),
                child: ListTile(
                  title: Text(
                    anime[i].bangumiItem.nameCn.isNotEmpty
                        ? anime[i].bangumiItem.nameCn
                        : anime[i].bangumiItem.name,
                  ),
                  subtitle: Text(
                    S.f('看到第 {} 话 · {}', [
                      anime[i].lastWatchEpisode,
                      anime[i].adapterName,
                    ]),
                  ),
                  trailing: const Icon(AnikumoIcons.chevron_right_rounded),
                  onTap: () => context.pushNamed(
                    '/info/',
                    arguments: anime[i].bangumiItem,
                  ),
                ),
              ),
          ],
          if (manga.isNotEmpty) ...[
            _SectionTitle(S.t('漫画历史')),
            for (final p in manga)
              ListTile(
                title: Text(p.mangaTitle),
                subtitle: Text(
                  S.f('{} · 第 {} 页 · {}', [
                    p.chapterLabel,
                    p.page + 1,
                    p.mangaSource,
                  ]),
                ),
                trailing: const Icon(AnikumoIcons.chevron_right_rounded),
                onTap: () => context.pushNamed(
                  '/manga/detail',
                  arguments: MangaItem(
                    id: p.mangaId,
                    title: p.mangaTitle,
                    description: '',
                    coverUrl: p.coverUrl,
                    author: '',
                    status: '',
                    year: null,
                    tags: const [],
                    source: p.mangaSource,
                  ),
                ),
              ),
          ],
          if (anime.isEmpty && manga.isEmpty)
            GeneralEmptyState(
              icon: AnikumoIcons.search_off_rounded,
              title: S.t('没有匹配的历史记录'),
              compact: true,
            ),
        ],
      ),
    );
  }
}

/// Watching progress overview (G9).
class WatchingProgressPage extends StatelessWidget {
  const WatchingProgressPage({super.key});

  @override
  Widget build(BuildContext context) {
    final histories = inject<IHistoryRepository>().getAllHistories()
      ..sort((a, b) => b.lastWatchTime.compareTo(a.lastWatchTime));
    return Scaffold(
      appBar: AppBar(title: Text(S.t('追番进度总览'))),
      body: histories.isEmpty
          ? GeneralEmptyState(
              icon: AnikumoIcons.history_rounded,
              title: S.t('还没有观看记录'),
            )
          : ListView(
              children: [
                for (final h in histories)
                  ListTile(
                    title: Text(
                      h.bangumiItem.nameCn.isNotEmpty
                          ? h.bangumiItem.nameCn
                          : h.bangumiItem.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          S.f('已看 {} 集 · 最新第 {} 话', [
                            h.progresses.length,
                            h.lastWatchEpisode,
                          ]),
                        ),
                        const SizedBox(height: 4),
                        AnimatedBar(
                          value: h.lastWatchEpisode <= 0
                              ? 0
                              : (h.progresses.length / h.lastWatchEpisode)
                                    .clamp(0.0, 1.0),
                        ),
                      ],
                    ),
                    trailing: const Icon(AnikumoIcons.chevron_right_rounded),
                    onTap: () =>
                        context.pushNamed('/info/', arguments: h.bangumiItem),
                  ),
              ],
            ),
    );
  }
}
