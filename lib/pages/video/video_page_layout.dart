import 'package:flutter/material.dart';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/split_layout.dart';

typedef VideoPlayerLayout = ({bool fillsWindow, bool hasSidePanel});

/// Fullscreen fills the available window; rotation belongs to the OS.
/// B357 (#35): on wide windows (tablet / unfolded foldable /
/// desktop split) player and detail tabs sit side by side
/// when the split-screen setting is on.
class VideoPageLayout extends StatelessWidget {
  const VideoPageLayout({
    super.key,
    required this.fullscreen,
    required this.isPip,
    required this.playerBuilder,
    required this.tabs,
    this.sidePanel,
  });

  final bool fullscreen;
  final bool isPip;
  final Widget Function(BuildContext context, VideoPlayerLayout layout)
  playerBuilder;
  final Widget tabs;
  final Widget? sidePanel;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final decision = decidePlayerPageLayout(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          fullscreen: fullscreen,
          isPip: isPip,
          splitEnabled: readSettingOrDefault(SettingsKeys.splitScreenEnabled),
        );
        final fillsWindow = decision == PlayerPageLayout.fillsWindow;
        final sideBySide = decision == PlayerPageLayout.sideBySide;
        final hasSidePanel = fillsWindow && !isPip && sidePanel != null;
        final player = Builder(
          builder: (context) => playerBuilder(context, (
            fillsWindow: fillsWindow || sideBySide,
            hasSidePanel: hasSidePanel,
          )),
        );
        return SafeArea(
          top: !fillsWindow,
          bottom: !fillsWindow,
          left: !fillsWindow,
          right: !fillsWindow,
          child: Stack(
            alignment: Alignment.centerRight,
            children: [
              if (sideBySide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: kSplitPlayerFlex.toInt(),
                      child: Center(
                        child: AspectRatio(aspectRatio: 16 / 9, child: player),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(flex: kSplitTabsFlex.toInt(), child: tabs),
                  ],
                )
              else
                Column(
                  children: [
                    Flexible(
                      flex: fillsWindow ? 1 : 0,
                      child: SizedBox(
                        height: fillsWindow ? double.infinity : null,
                        width: double.infinity,
                        child: AspectRatio(aspectRatio: 16 / 9, child: player),
                      ),
                    ),
                    if (!fillsWindow) Expanded(child: tabs),
                  ],
                ),
              if (hasSidePanel) sidePanel!,
            ],
          ),
        );
      },
    );
  }
}
