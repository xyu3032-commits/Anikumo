import 'dart:async';

import 'package:flutter/material.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/watch_environment.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B357 (#33): watch-environment preset picker for the
/// player. Applying a preset sets brightness, volume,
/// danmaku density, speed and focus mode as one set;
/// customs are captured from the sliders below and saved
/// on device.
class WatchEnvironmentSheet extends StatefulWidget {
  const WatchEnvironmentSheet({super.key, required this.onApplyPlan});

  /// Applies volume + speed through the player controller.
  final Future<void> Function(WatchEnvPlan plan) onApplyPlan;

  static Future<void> show(
    BuildContext context, {
    required Future<void> Function(WatchEnvPlan plan) onApplyPlan,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => WatchEnvironmentSheet(onApplyPlan: onApplyPlan),
    );
  }

  @override
  State<WatchEnvironmentSheet> createState() => _WatchEnvironmentSheetState();
}

class _WatchEnvironmentSheetState extends State<WatchEnvironmentSheet> {
  List<WatchEnvPreset> _presets = WatchEnvironment.all();
  String _activeId = WatchEnvironment.activeId();

  // Custom-capture sliders, seeded from the active preset.
  double _brightness = 0.7;
  double _volume = 60;
  double _density = 0.5;
  double _speed = 1.0;
  bool _focus = false;
  final _nameController = TextEditingController();

  // B367 (#1): apply/save/delete are async; a double tap used
  // to save duplicate customs (fresh timestamp id each time)
  // and re-apply presets concurrently.
  bool _busy = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _apply(WatchEnvPreset preset) async {
    if (_busy) return;
    _busy = true;
    try {
      await _applyLocked(preset);
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _applyLocked(WatchEnvPreset preset) async {
    final plan = await WatchEnvironment.apply(preset);
    try {
      await ScreenBrightnessPlatform.instance.setApplicationScreenBrightness(
        plan.brightness,
      );
    } catch (_) {
      // Desktop has no application brightness; the rest
      // of the preset still applies.
    }
    await widget.onApplyPlan(plan);
    if (!mounted) return;
    setState(() {
      _activeId = preset.id;
      _brightness = preset.brightness;
      _volume = preset.volume;
      _density = preset.danmakuArea;
      _speed = preset.speed;
      _focus = preset.focus;
    });
    AnikumoDialog.showToast(
      message: S.f('已切换到{}环境', [
        preset.builtin ? S.t(preset.name) : preset.name,
      ]),
      force: true,
    );
  }

  Future<void> _saveCustom() async {
    if (_busy) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      AnikumoDialog.showToast(message: S.t('先给预设起个名字'), force: true);
      return;
    }
    _busy = true;
    try {
      final preset = WatchEnvPreset(
        id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        brightness: _brightness,
        volume: _volume,
        danmakuArea: _density,
        danmakuOpacity: 0.5 + _density * 0.5,
        speed: _speed,
        focus: _focus,
      );
      await WatchEnvironment.saveCustom(preset);
      _nameController.clear();
      if (!mounted) return;
      setState(() => _presets = WatchEnvironment.all());
      await _applyLocked(preset);
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
    String display,
  ) {
    // B378: inner Builder context — labels/value take the
    // immersive text theme (State context is above Theme).
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Row(
          children: [
            SizedBox(
              width: 72,
              child: Text(label, style: theme.textTheme.bodyMedium),
            ),
            Expanded(
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                onChanged: (v) => setState(() => onChanged(v)),
              ),
            ),
            SizedBox(
              width: 52,
              child: Text(
                display,
                textAlign: TextAlign.end,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      // B378: Builder below the Theme so the title/subtitle
      // styles read the immersive theme, not the outer one.
      child: Builder(
        builder: (context) => SafeArea(
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            decoration: BoxDecoration(
              color: ImmersivePalette.soft,
              borderRadius: BorderRadius.circular(20),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    S.t('观影环境'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    S.t('一键切换亮度、音量、弹幕密度、倍速与专注模式'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: ImmersivePalette.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in _presets)
                        InputChip(
                          label: Text(
                            preset.builtin ? S.t(preset.name) : preset.name,
                          ),
                          selected: preset.id == _activeId,
                          onPressed: _busy
                              ? null
                              : () => unawaited(_apply(preset)),
                          onDeleted: preset.builtin || _busy
                              ? null
                              : () async {
                                  if (_busy) return;
                                  _busy = true;
                                  try {
                                    await WatchEnvironment.deleteCustom(
                                      preset.id,
                                    );
                                    if (!mounted) return;
                                    setState(() {
                                      _presets = WatchEnvironment.all();
                                      _activeId = WatchEnvironment.activeId();
                                    });
                                  } finally {
                                    _busy = false;
                                    if (mounted) setState(() {});
                                  }
                                },
                        ),
                    ],
                  ),
                  const Divider(height: 28),
                  Text(
                    S.t('自定义预设'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  _slider(
                    S.t('亮度'),
                    _brightness,
                    0.05,
                    1,
                    (v) => _brightness = v,
                    '${(_brightness * 100).round()}%',
                  ),
                  _slider(
                    S.t('音量'),
                    _volume,
                    0,
                    100,
                    (v) => _volume = v,
                    '${_volume.round()}',
                  ),
                  _slider(
                    S.t('弹幕密度'),
                    _density,
                    0.1,
                    1,
                    (v) => _density = v,
                    '${(_density * 100).round()}%',
                  ),
                  _slider(
                    S.t('倍速'),
                    _speed,
                    0.25,
                    3,
                    (v) => _speed = v,
                    '${_speed.toStringAsFixed(2)}x',
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(S.t('专注模式')),
                    value: _focus,
                    onChanged: (v) => setState(() => _focus = v),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _nameController,
                          decoration: InputDecoration(
                            hintText: S.t('预设名称'),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () => unawaited(_saveCustom()),
                        child: Text(S.t('保存并应用')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
