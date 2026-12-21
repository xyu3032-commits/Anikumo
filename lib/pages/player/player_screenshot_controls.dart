import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:anikumo/pages/player/controller/player_screenshot_controller.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

class PlayerScreenshotControls extends StatelessWidget {
  const PlayerScreenshotControls({
    super.key,
    required this.controller,
    required this.onCapture,
    required this.onReview,
  });
  final PlayerScreenshotController controller;
  final VoidCallback onCapture;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) => Observer(
    builder: (context) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: S.t('截取当前画面'),
          // Batch 346: no forced 48dp minimum, so the
          // compact top row can shrink these too.
          style: IconButton.styleFrom(foregroundColor: Colors.white),
          onPressed: controller.busy ? null : onCapture,
          icon: controller.capturing
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(AnikumoIcons.photo_camera_outlined),
        ),
        if (controller.candidates.isNotEmpty)
          IconButton(
            tooltip: S.f('挑选截图 · {} 张', [controller.candidates.length]),
            style: IconButton.styleFrom(
              foregroundColor: Colors.white,
              minimumSize: const Size(48, 48),
            ),
            onPressed: controller.saving ? null : onReview,
            icon: Badge.count(
              count: controller.candidates.length,
              backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
              textColor: Theme.of(context).colorScheme.onSecondaryContainer,
              child: const Icon(AnikumoIcons.photo_library_outlined),
            ),
          ),
      ],
    ),
  );
}
