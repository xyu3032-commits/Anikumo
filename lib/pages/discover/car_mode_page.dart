import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B373 (#30): car big-button mode.
///
/// A driving-friendly home: four huge targets （继续观看 /
/// 搜索 / 下载 / 设置）, landscape-first grid, nothing
/// else to read. Entering prefers landscape; leaving
/// restores all orientations. This is the in-app big
/// button surface — the Android Auto companion toggle
/// in extras settings is a separate thing.
class CarModePage extends StatefulWidget {
  const CarModePage({super.key});

  @override
  State<CarModePage> createState() => _CarModePageState();
}

class _CarModePageState extends State<CarModePage> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
      DeviceOrientation.portraitUp,
    ]);
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final tiles = <(IconData, String, String)>[
      (
        Icons.play_circle_fill_rounded,
        S.t('继续观看'),
        '/tab/discover/cross-continue/',
      ),
      (Icons.search_rounded, S.t('搜索'), '/search/'),
      (Icons.download_rounded, S.t('下载'), '/settings/download/'),
      (Icons.settings_rounded, S.t('设置'), '/settings/'),
    ];
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        S.t('车载大按钮模式'),
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.close_rounded, size: 28),
                      label: Text(
                        S.t('退出'),
                        style: const TextStyle(fontSize: 20),
                      ),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 16,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  S.t('大字大钮，横屏使用；退出后恢复原界面。行车中请勿操作屏幕。'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                Expanded(
                  child: GridView.count(
                    crossAxisCount: landscape ? 4 : 2,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    childAspectRatio: landscape ? 0.85 : 1,
                    children: [
                      for (final (icon, label, route) in tiles)
                        _CarTile(
                          icon: icon,
                          label: label,
                          onTap: () => context.pushNamed(route),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CarTile extends StatelessWidget {
  const _CarTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 72, color: ImmersivePalette.accent),
            const SizedBox(height: 14),
            Text(
              label,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
