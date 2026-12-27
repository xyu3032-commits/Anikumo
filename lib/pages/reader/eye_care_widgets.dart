import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/reader/eye_care.dart';

/// B359 (#41): pointer-transparent warm/dim overlay for readers.
/// Re-checks the schedule every minute so a timed window turns
/// on/off while reading. Renders nothing when inactive.
class EyeCareOverlay extends StatefulWidget {
  const EyeCareOverlay({super.key});

  @override
  State<EyeCareOverlay> createState() => _EyeCareOverlayState();
}

class _EyeCareOverlayState extends State<EyeCareOverlay> {
  Timer? _timer;
  EyeCareConfig _config = EyeCareConfig.load();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _config = EyeCareConfig.load());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_config.activeAt(DateTime.now())) return const SizedBox.shrink();
    return Positioned.fill(
      child: IgnorePointer(
        child: Stack(
          children: [
            if (_config.warmth > 0)
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(
                    0xFFFF9E3D,
                  ).withValues(alpha: eyeCareWarmAlpha(_config.warmth)),
                ),
              ),
            if (_config.extraDim > 0)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: _config.extraDim),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Settings section shared by manga/novel reading settings.
class EyeCareSettingsSection extends StatefulWidget {
  const EyeCareSettingsSection({super.key});

  @override
  State<EyeCareSettingsSection> createState() => _EyeCareSettingsSectionState();
}

class _EyeCareSettingsSectionState extends State<EyeCareSettingsSection> {
  EyeCareConfig _config = EyeCareConfig.load();

  Future<void> _update(EyeCareConfig next) async {
    setState(() => _config = next);
    await next.save();
  }

  Widget _hourRow(String label, int value, ValueChanged<int> onChanged) {
    return ListTile(
      title: Text(label),
      trailing: DropdownButton<int>(
        value: value,
        items: [
          for (var h = 0; h < 24; h++)
            DropdownMenuItem(value: h, child: Text('$h:00')),
        ],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = _config.activeAt(DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          title: Text(S.t('阅读护眼模式')),
          subtitle: Text(S.t('漫画与小说阅读时叠加暖色滤镜并额外压暗（不改变系统背光）')),
          value: _config.enabled,
          onChanged: (v) => _update(_config.copyWith(enabled: v)),
        ),
        if (_config.enabled) ...[
          SwitchListTile(
            title: Text(S.t('定时自动开启')),
            subtitle: Text(active ? S.t('当前时段内，护眼已生效') : S.t('当前不在设定时段内')),
            value: _config.scheduleEnabled,
            onChanged: (v) => _update(_config.copyWith(scheduleEnabled: v)),
          ),
          if (_config.scheduleEnabled) ...[
            _hourRow(
              S.t('开始时间'),
              _config.startHour,
              (v) => _update(_config.copyWith(startHour: v)),
            ),
            _hourRow(
              S.t('结束时间'),
              _config.endHour,
              (v) => _update(_config.copyWith(endHour: v)),
            ),
          ],
          ListTile(
            title: Text(S.t('暖色强度')),
            subtitle: Slider(
              value: _config.warmth,
              onChanged: (v) =>
                  setState(() => _config = _config.copyWith(warmth: v)),
              onChangeEnd: (v) => _update(_config.copyWith(warmth: v)),
            ),
          ),
          ListTile(
            title: Text(S.t('额外压暗')),
            subtitle: Slider(
              value: _config.extraDim,
              max: 0.6,
              onChanged: (v) =>
                  setState(() => _config = _config.copyWith(extraDim: v)),
              onChangeEnd: (v) => _update(_config.copyWith(extraDim: v)),
            ),
          ),
        ],
      ],
    );
  }
}
