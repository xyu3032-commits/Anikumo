import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/dialog/material_bottom_sheet.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/widget/connected_tabs.dart';
import 'package:anikumo/bean/widget/content_section.dart';
import 'package:anikumo/pages/settings/danmaku/danmaku_ch_convert_tile.dart';
import 'package:anikumo/pages/settings/danmaku/danmaku_shield_settings_sheet.dart';
import 'package:anikumo/pages/settings/danmaku/danmaku_time_offset_sheet.dart';
import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/pages/player/danmaku_word_cloud_sheet.dart';
import 'package:anikumo/services/anime/anime_features.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/settings_keys.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

enum _DanmakuSettingsDestination { timeOffset, shield, wordCloud }

Future<void> showDanmakuSettingsSheet({
  required BuildContext context,
  required DanmakuController danmakuController,
  required VoidCallback onUpdateDanmakuSpeed,
  VoidCallback? onTimelineOffsetChanged,
  // Batch 304 (#10): current episode danmaku + seek,
  // feeding the word cloud entry when provided.
  List<DanmakuEntry>? danmakuEntries,
  ValueChanged<double>? onSeekToSecond,
}) async {
  final destination =
      await showAdaptiveBottomSheet<_DanmakuSettingsDestination>(
        // B378: opened from the player — immersive dark sheet.
        immersive: true,
        context: context,
        builder: (context) {
          return _DanmakuSettingsSheet(
            danmakuController: danmakuController,
            onUpdateDanmakuSpeed: onUpdateDanmakuSpeed,
            hasDanmakuEntries: danmakuEntries != null,
          );
        },
      );

  if (!context.mounted || destination == null) return;
  await showAdaptiveBottomSheet<void>(
    immersive: true,
    context: context,
    builder: (context) => switch (destination) {
      _DanmakuSettingsDestination.shield => const DanmakuShieldSettingsSheet(),
      _DanmakuSettingsDestination.timeOffset => DanmakuTimeOffsetSheet(
        onTimelineOffsetChanged: onTimelineOffsetChanged,
      ),
      _DanmakuSettingsDestination.wordCloud => DanmakuWordCloudSheet(
        entries: danmakuEntries ?? const [],
        onSeekToSecond: onSeekToSecond,
      ),
    },
  );
}

class _DanmakuSettingsSheet extends StatefulWidget {
  final DanmakuController danmakuController;
  final VoidCallback onUpdateDanmakuSpeed;

  const _DanmakuSettingsSheet({
    required this.danmakuController,
    required this.onUpdateDanmakuSpeed,
    this.hasDanmakuEntries = false,
  });

  final bool hasDanmakuEntries;

  @override
  State<_DanmakuSettingsSheet> createState() => _DanmakuSettingsSheetState();
}

class _DanmakuSettingsSheetState extends State<_DanmakuSettingsSheet> {
  // The slider uses stored duration, before playback speed scales it.
  late double _duration;

  DanmakuOption get _option => widget.danmakuController.option;

  @override
  void initState() {
    super.initState();
    _duration = GStorage.getSetting(SettingsKeys.danmakuDuration);
  }

  void _applyOption(DanmakuOption option) {
    setState(() => widget.danmakuController.updateOption(option));
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          MaterialBottomSheetHeader(
            title: S.t('弹幕设置'),
            onClose: () => Navigator.of(context).pop(),
          ),
          ConnectedTabs(
            padding: materialBottomSheetTabsPadding,
            labels: [S.t('外观'), S.t('播放')],
          ),
          Expanded(
            child: TabBarView(
              children: [
                ListView(
                  key: const PageStorageKey('danmaku-appearance'),
                  padding: materialBottomSheetContentPadding,
                  children: [
                    // Batch 233 （弹幕个性化 pack): one-tap style
                    // presets over the same settings keys the
                    // sliders below write.
                    if (AnimeFeatures.isInstalled(
                      AnimeFeatures.danmakuStyleId,
                    )) ...[
                      ContentSection.group(
                        title: S.t('一键预设'),
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            child: Wrap(
                              spacing: 8,
                              children: [
                                for (final preset in DanmakuPreset.presets)
                                  ActionChip(
                                    label: Text(S.t(preset.name)),
                                    onPressed: () async {
                                      await preset.apply();
                                      _applyOption(
                                        _option.copyWith(
                                          opacity: preset.opacity,
                                          fontSize: preset.fontSize,
                                          duration: preset.durationSeconds,
                                          area: preset.area,
                                          strokeWidth: preset.border
                                              ? GStorage.getSetting(
                                                  SettingsKeys
                                                      .danmakuBorderSize,
                                                )
                                              : 0,
                                        ),
                                      );
                                      setState(() {
                                        _duration = preset.durationSeconds;
                                      });
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    ContentSection.group(
                      title: S.t('显示效果'),
                      children: [
                        SettingsSliderTile(
                          title: Text(S.t('字体大小')),
                          value: _option.fontSize,
                          min: 10,
                          max: 48,
                          valueLabel: '${_option.fontSize.floor()}',
                          onChanged: (value) {
                            final fontSize = value.floorToDouble();
                            _applyOption(_option.copyWith(fontSize: fontSize));
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuFontSize,
                              fontSize,
                            );
                          },
                        ),
                        SettingsSliderTile(
                          title: Text(S.t('不透明度')),
                          value: _option.opacity,
                          min: 0.1,
                          max: 1,
                          valueLabel: '${(_option.opacity * 100).round()}%',
                          onChanged: (value) {
                            _applyOption(_option.copyWith(opacity: value));
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuOpacity,
                              double.parse(value.toStringAsFixed(2)),
                            );
                          },
                        ),
                        SettingsSliderTile(
                          title: Text(S.t('显示区域')),
                          value: _option.area,
                          min: 0,
                          max: 1,
                          divisions: 8,
                          valueLabel: '${(_option.area * 100).round()}%',
                          onChanged: (value) {
                            _applyOption(_option.copyWith(area: value));
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuArea,
                              value,
                            );
                          },
                        ),
                        SettingsSliderTile(
                          title: Text(S.t('行间距')),
                          value: _option.lineHeight,
                          min: 0,
                          max: 3,
                          divisions: 30,
                          valueLabel: _option.lineHeight.toStringAsFixed(1),
                          onChanged: (value) {
                            final lineHeight = double.parse(
                              value.toStringAsFixed(1),
                            );
                            _applyOption(
                              _option.copyWith(lineHeight: lineHeight),
                            );
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuLineHeight,
                              lineHeight,
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    ContentSection(
                      title: S.t('弹幕类型'),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _typeChip('滚动', !_option.hideScroll, (show) {
                            _applyOption(_option.copyWith(hideScroll: !show));
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuScroll,
                              show,
                            );
                          }),
                          _typeChip('顶部', !_option.hideTop, (show) {
                            _applyOption(_option.copyWith(hideTop: !show));
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuTop,
                              show,
                            );
                          }),
                          _typeChip('底部', !_option.hideBottom, (show) {
                            _applyOption(_option.copyWith(hideBottom: !show));
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuBottom,
                              show,
                            );
                          }),
                        ],
                      ),
                    ),
                  ],
                ),
                ListView(
                  key: const PageStorageKey('danmaku-playback'),
                  padding: materialBottomSheetContentPadding,
                  children: [
                    ContentSection.group(
                      title: S.t('速度'),
                      children: [
                        SettingsSliderTile(
                          title: Text(S.t('停留时间')),
                          value: _duration,
                          min: 2,
                          max: 16,
                          divisions: 14,
                          valueLabel: S.f('{} 秒', [_duration.round()]),
                          onChanged: (value) {
                            final duration = value.roundToDouble();
                            setState(() => _duration = duration);
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuDuration,
                              duration,
                            );
                            widget.onUpdateDanmakuSpeed();
                          },
                        ),
                        SettingsTile.switchTile(
                          onToggle: (value) {
                            bool followSpeed =
                                value ??
                                !GStorage.getSetting<bool>(
                                  SettingsKeys.danmakuFollowSpeed,
                                );
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuFollowSpeed,
                              followSpeed,
                            );
                            widget.onUpdateDanmakuSpeed();
                            setState(() {});
                          },
                          title: Text(S.t('跟随视频倍速')),
                          initialValue: GStorage.getSetting<bool>(
                            SettingsKeys.danmakuFollowSpeed,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    ContentSection.group(
                      title: S.t('弹幕翻译'),
                      children: [
                        SettingsTile.switchTile(
                          onToggle: (value) {
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuTranslateEnabled,
                              value ??
                                  !GStorage.getSetting<bool>(
                                    SettingsKeys.danmakuTranslateEnabled,
                                  ),
                            );
                            setState(() {});
                          },
                          title: Text(S.t('实时翻译弹幕')),
                          description: Text(S.t('端侧机翻，失败显示原文')),
                          initialValue: GStorage.getSetting<bool>(
                            SettingsKeys.danmakuTranslateEnabled,
                          ),
                        ),
                        SettingsTile.switchTile(
                          onToggle: (value) {
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuTranslateDual,
                              value ??
                                  !GStorage.getSetting<bool>(
                                    SettingsKeys.danmakuTranslateDual,
                                  ),
                            );
                            setState(() {});
                          },
                          title: Text(S.t('双行显示')),
                          description: Text(S.t('原文与译文同时显示')),
                          initialValue: GStorage.getSetting<bool>(
                            SettingsKeys.danmakuTranslateDual,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: Wrap(
                            spacing: 8,
                            children: [
                              for (final (code, label) in const [
                                ('zh', '中文'),
                                ('en', 'English'),
                                ('ja', '日本語'),
                                ('ko', '한국어'),
                              ])
                                ChoiceChip(
                                  label: Text(S.t(label)),
                                  selected:
                                      GStorage.getSetting<String>(
                                        SettingsKeys.danmakuTranslateTarget,
                                      ) ==
                                      code,
                                  onSelected: (_) {
                                    GStorage.putSetting<String>(
                                      SettingsKeys.danmakuTranslateTarget,
                                      code,
                                    );
                                    setState(() {});
                                  },
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    ContentSection.group(
                      title: S.t('校准与过滤'),
                      children: [
                        const DanmakuChConvertTile(),
                        SettingsTile(
                          leading: AnikumoIcons.sync_rounded,
                          title: Text(S.t('时间校准')),
                          description: Text(
                            formatDanmakuTimeOffset(
                              normalizeDanmakuTimeOffset(
                                GStorage.getSetting<double>(
                                  SettingsKeys.danmakuTimeOffset,
                                ),
                              ),
                            ),
                          ),
                          onPressed: (context) => Navigator.of(
                            context,
                          ).pop(_DanmakuSettingsDestination.timeOffset),
                        ),
                        if (widget.hasDanmakuEntries)
                          SettingsTile(
                            leading: AnikumoIcons.bar_chart_rounded,
                            title: Text(S.t('弹幕词云')),
                            description: Text(S.t('本集高频词，点词看相关弹幕')),
                            onPressed: (context) => Navigator.of(
                              context,
                            ).pop(_DanmakuSettingsDestination.wordCloud),
                          ),
                        SettingsTile(
                          leading: AnikumoIcons.filter_alt_outlined,
                          title: Text(S.t('屏蔽规则')),
                          description: Text(S.t('关键词与正则表达式')),
                          onPressed: (context) => Navigator.of(
                            context,
                          ).pop(_DanmakuSettingsDestination.shield),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _typeChip(String label, bool selected, ValueChanged<bool> onSelected) {
    return FilterChip(
      label: Text(S.t(label)),
      selected: selected,
      onSelected: onSelected,
    );
  }
}
