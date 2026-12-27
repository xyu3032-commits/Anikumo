import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/rule_version_archive.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B370 (#14/#15): rule-source version archive with
/// one-tap rollback, plus the search auto-fallback
/// count. Rollback goes through updatePlugin, which
/// archives the version being replaced — so rolling
/// back is itself reversible.
class RuleArchivePage extends StatefulWidget {
  const RuleArchivePage({super.key});

  @override
  State<RuleArchivePage> createState() => _RuleArchivePageState();
}

class _RuleArchivePageState extends State<RuleArchivePage> {
  int _fallbackCount = 2;

  @override
  void initState() {
    super.initState();
    try {
      _fallbackCount = GStorage.getSetting(
        SettingsKeys.searchAutoFallbackCount,
      );
    } catch (_) {}
  }

  Future<void> _rollback(RuleArchiveEntry entry) async {
    // B375: rollback replaces the live rule — confirm
    // first instead of doing it on a single tap.
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('回滚到这个版本？')),
        content: Text(
          S.f('将用留档版本 {} 替换当前规则源「{}」，当前版会先留档，可再滚回来。', [
            entry.version.isEmpty ? '?' : entry.version,
            entry.name,
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(S.t('回滚')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final controller = inject<PluginsController>();
    await controller.updatePlugin(Plugin.fromJson(entry.pluginJson));
    if (!mounted) return;
    setState(() {});
    AnikumoDialog.showToast(
      message: S.f('已回滚 {} 到版本 {}', [entry.name, entry.version]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final archive = RuleVersionArchive.load();
    final names = archive.keys.toList()..sort();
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
              title: Text(S.t('规则源版本回滚')),
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Text(
                    S.t('源导入或更新时旧版自动留档（每源最多 5 版），回滚时当前版也会留档，可再滚回来。'),
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(S.t('搜索自动换源')),
                    subtitle: Text(S.t('单源无结果或失败时自动切其他源重试的次数，0 为关闭')),
                    trailing: DropdownButton<int>(
                      value: _fallbackCount.clamp(0, 5),
                      items: [
                        for (var i = 0; i <= 5; i++)
                          DropdownMenuItem(value: i, child: Text('$i')),
                      ],
                      onChanged: (value) async {
                        if (value == null) return;
                        setState(() => _fallbackCount = value);
                        await GStorage.putSetting(
                          SettingsKeys.searchAutoFallbackCount,
                          value,
                        );
                      },
                    ),
                  ),
                  const Divider(),
                  if (names.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Text(
                        S.t('暂无留档，导入或更新规则源后旧版会出现在这里。'),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  for (final name in names) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 16, bottom: 4),
                      child: Text(
                        archive[name]!.first.name,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    for (final entry in archive[name]!)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          S.f('版本 {}', [
                            entry.version.isEmpty ? '?' : entry.version,
                          ]),
                        ),
                        subtitle: Text(
                          DateTime.fromMillisecondsSinceEpoch(
                            entry.savedAtMs,
                          ).toString().substring(0, 16),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: () => _rollback(entry),
                              child: Text(S.t('回滚')),
                            ),
                            IconButton(
                              tooltip: S.t('删除留档'),
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                await RuleVersionArchive.removeEntry(entry);
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
