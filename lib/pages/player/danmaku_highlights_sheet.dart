import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/danmaku_highlights.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 352 (#16): danmaku highlight moments — densest
/// stretches of the loaded danmaku as jump targets,
/// each with a couple of sample messages so the moment
/// is recognizable before jumping.
class DanmakuHighlightsSheet extends StatelessWidget {
  const DanmakuHighlightsSheet({
    super.key,
    required this.bySecond,
    required this.totalSeconds,
    required this.onSeekToSecond,
  });

  final Map<int, List<DanmakuEntry>> bySecond;
  final int totalSeconds;

  /// Source-timeline second; the caller re-applies the
  /// danmaku timeline offset.
  final void Function(int second) onSeekToSecond;

  static Future<void> show(
    BuildContext context, {
    required Map<int, List<DanmakuEntry>> bySecond,
    required int totalSeconds,
    required void Function(int second) onSeekToSecond,
  }) {
    return showAdaptiveBottomSheet<void>(
      immersive: true,
      context: context,
      useRootNavigator: true,
      maxHeightFactor: .86,
      builder: (_) => DanmakuHighlightsSheet(
        bySecond: bySecond,
        totalSeconds: totalSeconds,
        onSeekToSecond: onSeekToSecond,
      ),
    );
  }

  List<String> _samples(int second) {
    final samples = <String>[];
    for (var s = second; s < second + 15 && samples.length < 2; s++) {
      for (final entry in bySecond[s] ?? const <DanmakuEntry>[]) {
        final text = entry.message.trim();
        if (text.isEmpty || samples.contains(text)) continue;
        samples.add(text);
        if (samples.length >= 2) break;
      }
    }
    return samples;
  }

  @override
  Widget build(BuildContext context) {
    final highlights = danmakuHighlights(bySecond, totalSeconds: totalSeconds);
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              S.t('弹幕高光时刻'),
              style: const TextStyle(
                color: ImmersivePalette.ink,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              S.t('按弹幕密度标出的名场面，点一条跳转'),
              style: const TextStyle(
                color: ImmersivePalette.muted,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 12),
            if (highlights.isEmpty)
              Text(
                S.t('本集弹幕太少，还标不出高光时刻'),
                style: const TextStyle(color: ImmersivePalette.muted),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final h in highlights)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Text(
                          highlightClockLabel(h.second),
                          style: const TextStyle(
                            color: ImmersivePalette.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        title: Text(
                          _samples(h.second).join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: ImmersivePalette.ink),
                        ),
                        subtitle: Text(
                          S.f('{} 条弹幕', [h.count]),
                          style: const TextStyle(
                            color: ImmersivePalette.muted,
                            fontSize: 12,
                          ),
                        ),
                        trailing: SizedBox(
                          width: 56,
                          child: LinearProgressIndicator(
                            value: h.strength.clamp(0.0, 1.0),
                            color: ImmersivePalette.accent,
                            backgroundColor: ImmersivePalette.soft,
                          ),
                        ),
                        onTap: () {
                          Navigator.of(context).pop();
                          onSeekToSecond(h.second);
                        },
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
