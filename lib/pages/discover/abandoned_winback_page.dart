import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/collect/abandoned_winback.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B365 (#67): shelved / dropped titles and the weekly
/// win-back reminder toggle. At most one reminder a
/// week, three titles, 30-day per-title cooldown.
class AbandonedWinbackPage extends StatefulWidget {
  const AbandonedWinbackPage({super.key});

  @override
  State<AbandonedWinbackPage> createState() => _AbandonedWinbackPageState();
}

class _AbandonedWinbackPageState extends State<AbandonedWinbackPage> {
  bool _busy = false;

  Future<void> _checkNow() async {
    if (_busy) return;
    setState(() => _busy = true);
    final count = await AbandonedWinback.checkAndNotify(force: true);
    if (!mounted) return;
    setState(() => _busy = false);
    AnikumoDialog.showToast(
      message: count > 0
          ? S.f('已提醒 {} 部，理由在通知中心', [count])
          : S.t('暂时没有可提醒的作品（冷却期内或列表为空）'),
    );
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('弃番挽回'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final candidates = AbandonedWinback.candidates()
      ..sort((a, b) => a.touchedMs.compareTo(b.touchedMs));
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('弃番挽回')),
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(S.t('每周挽回提醒')),
                    subtitle: Text(S.t('每周最多提醒一次、最多 3 部，同一部 30 天内不重复')),
                    value: AbandonedWinback.enabled,
                    onChanged: (value) async {
                      await GStorage.putSetting(
                        SettingsKeys.abandonedWinbackEnabled,
                        value,
                      );
                      if (mounted) setState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    onPressed: _busy ? null : _checkNow,
                    child: Text(S.t('现在检查一次')),
                  ),
                  const SizedBox(height: 16),
                  if (candidates.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        S.t('没有搁置或抛弃的作品。'),
                        style: theme.textTheme.bodyLarge,
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    for (final candidate in candidates)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          candidate.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            S.t(candidate.type == 3 ? '搁置' : '抛弃'),
                            localWinbackLine(candidate),
                          ].join(' · '),
                          maxLines: 2,
                        ),
                      ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
