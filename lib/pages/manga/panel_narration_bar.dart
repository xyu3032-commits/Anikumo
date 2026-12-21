import 'package:flutter/material.dart';

import 'package:anikumo/pages/manga/panel_narration_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B336 (#36): panel narration controls overlaid on the
/// panel view — previous panel / play-pause / next panel
/// plus a status line (recognizing, paused, degraded
/// reasons stated plainly).
class PanelNarrationBar extends StatelessWidget {
  const PanelNarrationBar({
    super.key,
    required this.controller,
    required this.currentPanel,
  });

  final PanelNarrationController controller;
  final int currentPanel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final status = controller.noticeKey.isNotEmpty
            ? S.t(controller.noticeKey)
            : controller.isPlaying
            ? S.f('朗读中 · 第 {} / {} 格', [
                controller.entryIndex,
                controller.entryCount,
              ])
            : S.t('分镜朗读');
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: S.t('上一格'),
                onPressed: controller.busy ? null : () => controller.skip(-1),
                icon: Icon(
                  Icons.skip_previous_rounded,
                  color: ImmersivePalette.ink,
                  size: 20,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: controller.isPlaying ? S.t('暂停朗读') : S.t('朗读本页分镜'),
                onPressed: controller.busy
                    ? null
                    : () => controller.togglePlay(currentPanel),
                icon: controller.busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white70,
                        ),
                      )
                    : Icon(
                        controller.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: ImmersivePalette.ink,
                        size: 22,
                      ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: S.t('下一格'),
                onPressed: controller.busy ? null : () => controller.skip(1),
                icon: Icon(
                  Icons.skip_next_rounded,
                  color: ImmersivePalette.ink,
                  size: 20,
                ),
              ),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ImmersivePalette.ink, fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
