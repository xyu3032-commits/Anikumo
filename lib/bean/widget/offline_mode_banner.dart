import 'package:flutter/material.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/download/offline_mode.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// B363 (#58): the "offline mode is filtering this
/// list" banner, with a one-tap way out. Renders
/// nothing when offline mode is off.
class OfflineModeBanner extends StatelessWidget {
  const OfflineModeBanner({super.key, this.onChanged});

  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: OfflineMode.revision,
      builder: (context, _, _) {
        if (!OfflineMode.enabled) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                AnikumoIcons.download_for_offline_rounded,
                size: 18,
                color: theme.colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  S.t('离线模式已开启，只显示已下载内容'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
              TextButton(
                onPressed: () async {
                  await OfflineMode.setEnabled(false);
                  onChanged?.call();
                },
                child: Text(S.t('关闭')),
              ),
            ],
          ),
        );
      },
    );
  }
}
