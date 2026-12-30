import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/player/player_enhance.dart';
import 'package:anikumo/services/player/video_filters.dart';

/// B369 (#7): picture filter picker from the player menu.
/// Picking a look applies it to the running player right
/// away and saves it as the default for future playback.
Future<void> showVideoFilterSheet(
  BuildContext context, {
  required PlayerController playerController,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    // B378: player sheets wear the immersive dark theme
    // (colours/theme only; scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _VideoFilterSheet(playerController: playerController),
    ),
  );
}

class _VideoFilterSheet extends StatefulWidget {
  const _VideoFilterSheet({required this.playerController});

  final PlayerController playerController;

  @override
  State<_VideoFilterSheet> createState() => _VideoFilterSheetState();
}

class _VideoFilterSheetState extends State<_VideoFilterSheet> {
  VideoFilterPreset _current = VideoFilters.loadDefault();

  Future<void> _pick(VideoFilterPreset preset) async {
    setState(() => _current = preset);
    await VideoFilters.saveDefault(preset);
    final ok = await VideoFilters.applyToPlayer(
      widget.playerController.playback.mediaPlayer,
      preset,
      enhanceProperties: PlayerEnhance.currentProperties(),
    );
    if (!mounted) return;
    AnikumoDialog.showToast(
      message: ok
          ? S.f('画面滤镜：{}（已设为默认）', [S.t(preset.label)])
          : S.t('当前平台不支持画面滤镜，已保存为默认'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.t('画面滤镜'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              S.t('降噪为去色带柔化（内置内核无真降噪滤镜），暖色为色相近似；选择后立即生效并设为默认。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in VideoFilterPreset.values)
                  ChoiceChip(
                    label: Text(S.t(preset.label)),
                    selected: preset == _current,
                    onSelected: (_) => _pick(preset),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// B369 (#7): settings-side default picker. There is no
/// guaranteed live player here, so it saves the default
/// and says when it takes effect.
class VideoFilterSettingsSection extends StatefulWidget {
  const VideoFilterSettingsSection({super.key});

  @override
  State<VideoFilterSettingsSection> createState() =>
      _VideoFilterSettingsSectionState();
}

class _VideoFilterSettingsSectionState
    extends State<VideoFilterSettingsSection> {
  VideoFilterPreset _current = VideoFilters.loadDefault();

  @override
  Widget build(BuildContext context) {
    return SettingsSection(
      title: Text(S.t('画面滤镜')),
      tiles: [
        SettingsDropdownTile<String>(
          title: Text(S.t('默认画面滤镜')),
          description: Text(S.t('播放时可在播放菜单里随时切换')),
          value: _current.id,
          options: {
            for (final preset in VideoFilterPreset.values)
              preset.id: S.t(preset.label),
          },
          onChanged: (id) async {
            final preset = VideoFilterPreset.fromId(id);
            setState(() => _current = preset);
            await VideoFilters.saveDefault(preset);
            AnikumoDialog.showToast(message: S.t('将在下次开始播放时生效'));
          },
        ),
      ],
    );
  }
}
