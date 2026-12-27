import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/card/palette_card.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/theme_provider.dart';
import 'package:anikumo/bean/settings/color_type.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:window_manager/window_manager.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/utils/theme.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/zone_switcher.dart';
import 'package:anikumo/bean/theme/signature.dart';
import 'package:anikumo/services/ui/home_sections.dart';
import 'package:anikumo/services/ui/theme_color_choice.dart';
import 'package:anikumo/services/ui/theme_custom.dart';

class ThemeSettingsPage extends StatefulWidget {
  const ThemeSettingsPage({super.key});

  @override
  State<ThemeSettingsPage> createState() => _ThemeSettingsPageState();
}

class _ThemeSettingsPageState extends State<ThemeSettingsPage> {
  late dynamic defaultThemeMode;
  late dynamic defaultThemeColor;
  late bool oledEnhance;
  late bool useDynamicColor;
  late bool showWindowButton;
  late bool useSystemFont;
  late String zoneSwitcherStyleKey;
  late final ThemeProvider themeProvider;

  @override
  void initState() {
    super.initState();
    defaultThemeMode = GStorage.getSetting(SettingsKeys.themeMode);
    defaultThemeColor = GStorage.getSetting(SettingsKeys.themeColor);
    oledEnhance = GStorage.getSetting(SettingsKeys.oledEnhance);
    useDynamicColor = GStorage.getSetting(SettingsKeys.useDynamicColor);
    showWindowButton = GStorage.getSetting(SettingsKeys.showWindowButton);
    useSystemFont = GStorage.getSetting(SettingsKeys.useSystemFont);
    zoneSwitcherStyleKey = currentZoneSwitcherStyle().key;
    themeProvider = context.read<ThemeProvider>();
  }

  void setTheme(Color? color) {
    var defaultDarkTheme = ThemeData(
      useMaterial3: true,
      fontFamily: themeProvider.currentFontFamily,
      brightness: Brightness.dark,
      colorSchemeSeed: color,
      progressIndicatorTheme: progressIndicatorTheme2024,
      sliderTheme: sliderTheme2024,
      pageTransitionsTheme: pageTransitionsTheme2024,
    );
    var oledTheme = oledDarkTheme(defaultDarkTheme);
    themeProvider.setTheme(
      ThemeData(
        useMaterial3: true,
        fontFamily: themeProvider.currentFontFamily,
        brightness: Brightness.light,
        colorSchemeSeed: color,
        progressIndicatorTheme: progressIndicatorTheme2024,
        sliderTheme: sliderTheme2024,
        pageTransitionsTheme: pageTransitionsTheme2024,
      ),
      oledEnhance ? oledTheme : defaultDarkTheme,
    );
    defaultThemeColor = color?.toARGB32().toRadixString(16) ?? 'default';
    GStorage.putSetting(SettingsKeys.themeColor, defaultThemeColor);
  }

  void resetTheme() {
    var defaultDarkTheme = ThemeData(
      useMaterial3: true,
      fontFamily: themeProvider.currentFontFamily,
      brightness: Brightness.dark,
      colorSchemeSeed: Signature.primary,
      progressIndicatorTheme: progressIndicatorTheme2024,
      sliderTheme: sliderTheme2024,
      pageTransitionsTheme: pageTransitionsTheme2024,
    );
    var oledTheme = oledDarkTheme(defaultDarkTheme);
    themeProvider.setTheme(
      ThemeData(
        useMaterial3: true,
        fontFamily: themeProvider.currentFontFamily,
        brightness: Brightness.light,
        colorSchemeSeed: Signature.primary,
        progressIndicatorTheme: progressIndicatorTheme2024,
        sliderTheme: sliderTheme2024,
        pageTransitionsTheme: pageTransitionsTheme2024,
      ),
      oledEnhance ? oledTheme : defaultDarkTheme,
    );
    defaultThemeColor = 'default';
    GStorage.putSetting(SettingsKeys.themeColor, 'default');
  }

  /// Batch 275 (#44): reorder dialog — up/down buttons
  /// per zone, persisted immediately as the order CSV.
  Future<void> _showZoneOrderDialog() async {
    var order = orderedZones();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('专区顺序')),
        content: StatefulBuilder(
          builder: (context, setDialogState) => SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < order.length; i++)
                  ListTile(
                    // B346: trailing controls starve the
                    // title on narrow dialogs.
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(order[i].icon),
                    title: Text(S.t(order[i].label)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(AnikumoIcons.arrow_upward_rounded),
                          tooltip: S.t('上移'),
                          onPressed: i == 0
                              ? null
                              : () async {
                                  final next = [...order];
                                  final moved = next.removeAt(i);
                                  next.insert(i - 1, moved);
                                  await GStorage.putSetting(
                                    SettingsKeys.zoneOrderCsv,
                                    next.map((z) => z.name).join(','),
                                  );
                                  setDialogState(() => order = next);
                                },
                        ),
                        IconButton(
                          icon: const Icon(AnikumoIcons.arrow_downward_rounded),
                          tooltip: S.t('下移'),
                          onPressed: i == order.length - 1
                              ? null
                              : () async {
                                  final next = [...order];
                                  final moved = next.removeAt(i);
                                  next.insert(i + 1, moved);
                                  await GStorage.putSetting(
                                    SettingsKeys.zoneOrderCsv,
                                    next.map((z) => z.name).join(','),
                                  );
                                  setDialogState(() => order = next);
                                },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await GStorage.putSetting(SettingsKeys.zoneOrderCsv, '');
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            },
            child: Text(S.t('恢复默认')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(S.t('完成')),
          ),
        ],
      ),
    );
  }

  /// Batch 289 (#23): home section dialog — up/down
  /// buttons plus a visibility switch per section,
  /// persisted immediately as the sections JSON (the
  /// zone-order dialog's interaction pattern).
  Future<void> _showHomeSectionsDialog() async {
    var sections = decodeHomeSections(
      GStorage.getSetting(SettingsKeys.homeSectionsJson),
    );
    Future<void> persist() => GStorage.putSetting(
      SettingsKeys.homeSectionsJson,
      encodeHomeSections(sections),
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('首页板块')),
        content: StatefulBuilder(
          builder: (context, setDialogState) => SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < sections.length; i++)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      S.t(homeSectionDef(sections[i].id)?.label ?? ''),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(AnikumoIcons.arrow_upward_rounded),
                          tooltip: S.t('上移'),
                          onPressed: i == 0
                              ? null
                              : () async {
                                  sections = moveHomeSection(sections, i, -1);
                                  await persist();
                                  setDialogState(() {});
                                },
                        ),
                        IconButton(
                          icon: const Icon(AnikumoIcons.arrow_downward_rounded),
                          tooltip: S.t('下移'),
                          onPressed: i == sections.length - 1
                              ? null
                              : () async {
                                  sections = moveHomeSection(sections, i, 1);
                                  await persist();
                                  setDialogState(() {});
                                },
                        ),
                        Switch(
                          value: sections[i].visible,
                          onChanged: (value) async {
                            sections = setHomeSectionVisible(
                              sections,
                              sections[i].id,
                              value,
                            );
                            await persist();
                            setDialogState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await GStorage.putSetting(SettingsKeys.homeSectionsJson, '');
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            },
            child: Text(S.t('恢复默认')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(S.t('完成')),
          ),
        ],
      ),
    );
    if (mounted) setState(() {});
  }

  void updateTheme(String theme) async {
    if (theme == 'dark') {
      themeProvider.setThemeMode(ThemeMode.dark);
    }
    if (theme == 'light') {
      themeProvider.setThemeMode(ThemeMode.light);
    }
    if (theme == 'system') {
      themeProvider.setThemeMode(ThemeMode.system);
    }
    await GStorage.putSetting(SettingsKeys.themeMode, theme);
    setState(() {
      defaultThemeMode = theme;
    });

    // Update Windows title bar theme
    if (Platform.isWindows) {
      await windowManager.setBrightness(
        themeProvider.isEffectiveDark() ? Brightness.dark : Brightness.light,
      );
    }
  }

  void updateOledEnhance() {
    oledEnhance = GStorage.getSetting(SettingsKeys.oledEnhance);
    final color =
        parseThemeColorSetting(defaultThemeColor?.toString()) ??
        Signature.primary;
    setTheme(color);
  }

  /// Batch 297 (#18): custom accent picker — RGB
  /// sliders plus a hex field, live preview, applied
  /// as the global seed color on confirm. The
  /// immersive home palette is scoped and untouched.
  Future<void> _showCustomColorPicker() async {
    var picked =
        parseThemeColorSetting(defaultThemeColor?.toString()) ??
        Signature.primary;
    final hexController = TextEditingController(text: hexColorInput(picked));
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          void update(Color color) {
            picked = color;
            hexController.text = hexColorInput(color);
            setDialogState(() {});
          }

          Widget slider(String label, int value, ValueChanged<int> onChanged) {
            return Row(
              children: [
                SizedBox(width: 18, child: Text(label)),
                Expanded(
                  child: Slider(
                    value: value.toDouble(),
                    min: 0,
                    max: 255,
                    divisions: 255,
                    onChanged: (v) => onChanged(v.round()),
                  ),
                ),
                SizedBox(width: 36, child: Text('$value')),
              ],
            );
          }

          final argb = picked.toARGB32();
          final r = (argb >> 16) & 0xFF;
          final g = (argb >> 8) & 0xFF;
          final b = argb & 0xFF;
          return AlertDialog(
            title: Text(S.t('自定义主题色')),
            content: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    height: 48,
                    decoration: BoxDecoration(
                      color: picked,
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  const SizedBox(height: 8),
                  slider('R', r, (v) => update(Color.fromARGB(255, v, g, b))),
                  slider('G', g, (v) => update(Color.fromARGB(255, r, v, b))),
                  slider('B', b, (v) => update(Color.fromARGB(255, r, g, v))),
                  TextField(
                    controller: hexController,
                    decoration: InputDecoration(
                      labelText: S.t('十六进制颜色'),
                      hintText: '#6C5CE7',
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (text) {
                      final parsed = parseHexColorInput(text);
                      if (parsed != null) update(parsed);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(S.t('取消')),
              ),
              FilledButton(
                onPressed: () {
                  final parsed = parseHexColorInput(hexController.text);
                  if (parsed != null) picked = parsed;
                  Navigator.of(dialogContext).pop(true);
                },
                child: Text(S.t('应用')),
              ),
            ],
          );
        },
      ),
    );
    hexController.dispose();
    if (confirmed == true && mounted) {
      setTheme(picked);
      setState(() {});
    }
  }

  /// B353 (#20): current settings as an exportable pack.
  ThemePack _currentPack() => ThemePack(
        color: defaultThemeColor?.toString() ?? 'default',
        mode: defaultThemeMode?.toString() ?? 'system',
        oled: oledEnhance,
        dynamicColor: useDynamicColor,
        systemFont: useSystemFont,
        coverRadius: ThemeCustom.normalizeCoverRadius(
          GStorage.getSetting(SettingsKeys.themeCoverRadius),
        ),
        density: ThemeCustom.normalizeDensity(
          GStorage.getSetting(SettingsKeys.themeDensityLevel),
        ),
        backgroundTone: ThemeCustom.normalizeBackgroundTone(
          GStorage.getSetting(SettingsKeys.themeBackgroundTone),
        ),
      );

  Future<void> _exportThemePack() async {
    await Clipboard.setData(ClipboardData(text: _currentPack().encode()));
    if (mounted) {
      AnikumoDialog.showToast(message: S.t('主题已复制到剪贴板'));
    }
  }

  Future<void> _importThemePack() async {
    final controller = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('导入主题')),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 5,
          decoration: InputDecoration(
            hintText: S.t('粘贴导出的主题 JSON'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('导入')),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final pack = ThemePack.tryParse(controller.text);
    if (pack == null) {
      AnikumoDialog.showToast(message: S.t('主题内容无法识别，未做任何更改'));
      return;
    }
    await GStorage.putSetting(SettingsKeys.themeCoverRadius, pack.coverRadius);
    await GStorage.putSetting(SettingsKeys.themeDensityLevel, pack.density);
    await GStorage.putSetting(
      SettingsKeys.themeBackgroundTone,
      pack.backgroundTone,
    );
    await GStorage.putSetting(SettingsKeys.oledEnhance, pack.oled);
    await GStorage.putSetting(SettingsKeys.useDynamicColor, pack.dynamicColor);
    await GStorage.putSetting(SettingsKeys.useSystemFont, pack.systemFont);
    if (!mounted) return;
    setState(() {
      oledEnhance = pack.oled;
      useDynamicColor = pack.dynamicColor;
      useSystemFont = pack.systemFont;
    });
    themeProvider.setDynamic(pack.dynamicColor);
    themeProvider.setFontFamily(pack.systemFont);
    updateTheme(pack.mode);
    final color = parseThemeColorSetting(pack.color);
    if (color == null) {
      resetTheme();
    } else {
      setTheme(color);
    }
    AnikumoDialog.showToast(message: S.t('主题已导入'));
  }


  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('外观设置')),
      body: SettingsList(
        sections: [
          SettingsSection(
            title: Text(S.t('外观')),
            tiles: [
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.dark_mode_rounded,
                title: Text(S.t('深色模式')),
                value: defaultThemeMode,
                fallbackLabel: S.t('跟随系统'),
                options: {
                  'system': S.t('跟随系统'),
                  'light': S.t('浅色'),
                  'dark': S.t('深色'),
                },
                onChanged: updateTheme,
              ),
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.swap_horiz_rounded,
                title: Text(S.t('专区切换样式')),
                value: zoneSwitcherStyleKey,
                fallbackLabel: S.t('上拉面板'),
                options: {
                  for (final s in ZoneSwitcherStyle.values) s.key: S.t(s.label),
                },
                onChanged: (key) async {
                  await setZoneSwitcherStyle(ZoneSwitcherStyle.fromKey(key));
                  setState(() => zoneSwitcherStyleKey = key);
                },
              ),
              // Batch 275 (#44): custom zone order.
              SettingsTile(
                leading: AnikumoIcons.swap_horiz_rounded,
                title: Text(S.t('专区顺序')),
                description: Text(S.t('调整切换器里四个专区的排列顺序')),
                trailing: const Icon(AnikumoIcons.chevron_right_rounded),
                onPressed: (_) => _showZoneOrderDialog(),
              ),
              // Batch 289 (#23): home section order +
              // visibility.
              SettingsTile(
                leading: AnikumoIcons.dashboard_rounded,
                title: Text(S.t('首页板块')),
                description: Text(S.t('调整首页板块的顺序与显示')),
                trailing: const Icon(AnikumoIcons.chevron_right_rounded),
                onPressed: (_) => _showHomeSectionsDialog(),
              ),
              SettingsTile(
                leading: AnikumoIcons.palette_rounded,
                enabled: !useDynamicColor,
                onPressed: (_) async {
                  AnikumoDialog.show(
                    builder: (context) {
                      return AlertDialog(
                        title: Text(S.t('配色方案')),
                        content: StatefulBuilder(
                          builder:
                              (BuildContext context, StateSetter setState) {
                                final List<Map<String, dynamic>> colorThemes =
                                    colorThemeTypes;
                                return Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 8,
                                  runSpacing: isDesktop() ? 8 : 0,
                                  children: [
                                    ...colorThemes.map((e) {
                                      final index = colorThemes.indexOf(e);
                                      return GestureDetector(
                                        onTap: () {
                                          index == 0
                                              ? resetTheme()
                                              : setTheme(e['color']);
                                          AnikumoDialog.dismiss();
                                        },
                                        child: Column(
                                          children: [
                                            PaletteCard(
                                              color: e['color'],
                                              selected:
                                                  (e['color'].value
                                                          .toRadixString(16) ==
                                                      defaultThemeColor ||
                                                  (defaultThemeColor ==
                                                          'default' &&
                                                      index == 0)),
                                            ),
                                            Text(S.t(e['label'])),
                                          ],
                                        ),
                                      );
                                    }),
                                    // Batch 297 (#18): custom accent
                                    // color beyond the presets.
                                    GestureDetector(
                                      onTap: () async {
                                        AnikumoDialog.dismiss();
                                        await _showCustomColorPicker();
                                      },
                                      child: Column(
                                        children: [
                                          PaletteCard(
                                            color:
                                                parseThemeColorSetting(
                                                  defaultThemeColor?.toString(),
                                                ) ??
                                                Signature.primary,
                                            selected: isCustomThemeColor(
                                              defaultThemeColor?.toString(),
                                              [
                                                for (final e in colorThemes)
                                                  e['color'] as Color,
                                              ],
                                            ),
                                          ),
                                          Text(S.t('自定义')),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              },
                        ),
                        actions: [
                          TextButton(
                            onPressed: () {
                              resetTheme();
                              AnikumoDialog.dismiss();
                              setState(() {});
                            },
                            child: Text(S.t('恢复默认')),
                          ),
                        ],
                      );
                    },
                  );
                },
                title: Text(S.t('配色方案')),
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.colorize_rounded,
                enabled: !Platform.isIOS,
                onToggle: (value) async {
                  useDynamicColor = value ?? !useDynamicColor;
                  await GStorage.putSetting(
                    SettingsKeys.useDynamicColor,
                    useDynamicColor,
                  );
                  themeProvider.setDynamic(useDynamicColor);
                  setState(() {});
                },
                title: Text(S.t('动态配色')),
                initialValue: useDynamicColor,
              ),
              SettingsTile.switchTile(
                leading: AnikumoIcons.font_download_rounded,
                onToggle: (value) async {
                  useSystemFont = value ?? !useSystemFont;
                  await GStorage.putSetting(
                    SettingsKeys.useSystemFont,
                    useSystemFont,
                  );
                  themeProvider.setFontFamily(useSystemFont);
                  final color =
                      parseThemeColorSetting(defaultThemeColor?.toString()) ??
                      Signature.primary;
                  setTheme(color);
                  setState(() {});
                },
                title: Text(S.t('使用系统字体')),
                description: Text(S.t('关闭后使用 MI Sans 字体')),
                initialValue: useSystemFont,
              ),
            ],
            bottomInfo: Text(S.t('动态配色仅支持安卓12及以上和桌面平台')),
          ),
          SettingsSection(
            title: Text(S.t('显示')),
            tiles: [
              SettingsTile.switchTile(
                leading: AnikumoIcons.contrast_rounded,
                onToggle: (value) async {
                  oledEnhance = value ?? !oledEnhance;
                  await GStorage.putSetting(
                    SettingsKeys.oledEnhance,
                    oledEnhance,
                  );
                  updateOledEnhance();
                  setState(() {});
                },
                title: Text(S.t('OLED优化')),
                description: Text(S.t('深色模式下使用纯黑背景')),
                initialValue: oledEnhance,
              ),
            ],
          ),
          // B353 (#20): theme pack extras + export/import.
          SettingsSection(
            title: Text(S.t('主题自定义')),
            tiles: [
              SettingsSliderTile(
                leading: Icons.rounded_corner_rounded,
                title: Text(S.t('封面圆角')),
                value: ThemeCustom.normalizeCoverRadius(
                  GStorage.getSetting(SettingsKeys.themeCoverRadius),
                ),
                valueLabel:
                    '${ThemeCustom.normalizeCoverRadius(GStorage.getSetting(SettingsKeys.themeCoverRadius)).round()}',
                min: ThemeCustom.minCoverRadius,
                max: ThemeCustom.maxCoverRadius,
                divisions: 32,
                onChanged: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.themeCoverRadius,
                    value,
                  );
                  setState(() {});
                },
              ),
              SettingsSliderTile(
                leading: Icons.density_medium_rounded,
                title: Text(S.t('界面密度')),
                description: Text(S.t('左疏右密，影响列表与按钮的间距')),
                value: ThemeCustom.normalizeDensity(
                  GStorage.getSetting(SettingsKeys.themeDensityLevel),
                ).toDouble(),
                valueLabel:
                    '${ThemeCustom.normalizeDensity(GStorage.getSetting(SettingsKeys.themeDensityLevel))}',
                min: ThemeCustom.minDensity.toDouble(),
                max: ThemeCustom.maxDensity.toDouble(),
                divisions: 4,
                onChanged: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.themeDensityLevel,
                    value.round(),
                  );
                  setState(() {});
                },
              ),
              SettingsDropdownTile<String>(
                leading: AnikumoIcons.contrast_rounded,
                title: Text(S.t('背景色调')),
                value: ThemeCustom.normalizeBackgroundTone(
                  GStorage.getSetting(SettingsKeys.themeBackgroundTone),
                ),
                fallbackLabel: S.t('默认'),
                options: {
                  '': S.t('默认'),
                  'deep': S.t('深沉'),
                  'soft': S.t('柔和'),
                },
                onChanged: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.themeBackgroundTone,
                    value,
                  );
                  setState(() {});
                },
              ),
              SettingsTile(
                leading: AnikumoIcons.ios_share_rounded,
                title: Text(S.t('导出主题')),
                description: Text(S.t('复制主题 JSON，可分享给别人导入')),
                onPressed: (_) => _exportThemePack(),
              ),
              SettingsTile(
                leading: AnikumoIcons.download_rounded,
                title: Text(S.t('导入主题')),
                description: Text(S.t('粘贴主题 JSON 一键套用；前景对比会自动校验，不会看不清字')),
                onPressed: (_) => _importThemePack(),
              ),
            ],
          ),
          if (isDesktop())
            SettingsSection(
              title: Text(S.t('窗口')),
              tiles: [
                SettingsTile.switchTile(
                  leading: AnikumoIcons.web_asset_rounded,
                  onToggle: (value) async {
                    showWindowButton = value ?? !showWindowButton;
                    await GStorage.putSetting(
                      SettingsKeys.showWindowButton,
                      showWindowButton,
                    );
                    setState(() {});
                  },
                  title: Text(S.t('使用系统标题栏')),
                  description: Text(S.t('重启应用生效')),
                  initialValue: showWindowButton,
                ),
              ],
            ),
          if (Platform.isAndroid)
            SettingsSection(
              title: Text(S.t('屏幕')),
              tiles: [
                SettingsTile(
                  leading: AnikumoIcons.sixty_fps_rounded,
                  onPressed: (_) async {
                    context.pushNamed('/settings/theme/display');
                  },
                  title: Text(S.t('屏幕帧率')),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
