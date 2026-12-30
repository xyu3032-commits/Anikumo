import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/pages/collect/collect_controller.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/collect/library_health.dart';
import 'package:anikumo/services/collect/watch_progress.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 335 (#33): 收藏健康度 audit page. Cleanup is
/// suggestion-only: per-item confirmation, normal
/// collect deletion path (Bangumi sync rules included).
class LibraryHealthPage extends StatefulWidget {
  const LibraryHealthPage({super.key});

  @override
  State<LibraryHealthPage> createState() => _LibraryHealthPageState();
}

class _LibraryHealthPageState extends State<LibraryHealthPage> {
  HealthReport? _report;
  Map<int, BangumiItem> _itemsById = const {};
  int _staleDays = 180;

  @override
  void initState() {
    super.initState();
    try {
      _staleDays = GStorage.getSetting(SettingsKeys.libraryHealthStaleDays);
    } catch (_) {}
    _run();
  }

  void _run() {
    final collectibles = GStorage.collectibles.values.toList();
    final histories = GStorage.histories.values.toList();
    final watched = watchedEpisodesById(histories);
    final sourcesById = <int, List<String>>{};
    final lastWatchById = <int, DateTime>{};
    for (final history in histories) {
      final id = history.bangumiItem.id;
      sourcesById.putIfAbsent(id, () => []).add(history.adapterName);
      final previous = lastWatchById[id];
      if (previous == null || history.lastWatchTime.isAfter(previous)) {
        lastWatchById[id] = history.lastWatchTime;
      }
    }
    Set<String> installed = const {};
    try {
      installed = {
        for (final plugin in inject<PluginsController>().pluginList)
          plugin.name,
      };
    } catch (_) {}
    final entries = [
      for (final collected in collectibles)
        HealthEntry(
          id: collected.bangumiItem.id,
          title: collected.bangumiItem.nameCn.isNotEmpty
              ? collected.bangumiItem.nameCn
              : collected.bangumiItem.name,
          coverUrl:
              collected.bangumiItem.images['large'] ??
              collected.bangumiItem.images['common'] ??
              '',
          collectType: collected.type,
          collectedAt: collected.time,
          totalEpisodes: collected.bangumiItem.totalEpisodes,
          watchedEpisodes: watched[collected.bangumiItem.id] ?? 0,
          lastWatchAt: lastWatchById[collected.bangumiItem.id],
          sourceNames: sourcesById[collected.bangumiItem.id] ?? const [],
        ),
    ];
    setState(() {
      _itemsById = {
        for (final collected in collectibles)
          collected.bangumiItem.id: collected.bangumiItem,
      };
      _report = analyzeLibraryHealth(
        entries: entries,
        installedSources: installed,
        now: DateTime.now(),
        staleDays: _staleDays,
      );
    });
  }

  Future<void> _setStaleDays(int days) async {
    setState(() => _staleDays = days);
    try {
      await GStorage.putSetting(SettingsKeys.libraryHealthStaleDays, days);
    } catch (_) {}
    _run();
  }

  Future<void> _confirmRemove(HealthIssue issue) async {
    final item = _itemsById[issue.entryId];
    if (item == null) return;
    final confirmed = await AnikumoDialog.show<bool>(
      immersive: true,
      builder: (context) => AlertDialog(
        title: Text(S.t('删除这条收藏？')),
        content: Text(S.f('「{}」将从收藏中删除，此操作不可撤销。', [issue.title])),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(S.t('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await inject<CollectController>().deleteCollect(item);
    if (mounted) _run();
  }

  Future<void> _export() async {
    final report = _report;
    if (report == null) return;
    await Clipboard.setData(
      ClipboardData(text: encodeHealthReportJson(report, DateTime.now())),
    );
    if (mounted) {
      AnikumoDialog.showToast(message: S.t('健康报告已复制到剪贴板'), context: context);
    }
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('收藏健康度'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final report = _report;
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: ImmersivePalette.ink,
          title: Text(S.t('收藏健康度')),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: S.t('重新检查'),
              onPressed: _run,
            ),
            IconButton(
              icon: const Icon(Icons.ios_share_rounded),
              tooltip: S.t('导出报告'),
              onPressed: _export,
            ),
          ],
        ),
        body: report == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Card(
                    color: ImmersivePalette.soft,
                    child: ListTile(
                      leading: Text(
                        '${report.score}',
                        style: const TextStyle(
                          color: ImmersivePalette.accent,
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      title: Text(
                        S.f('共 {} 条收藏，{} 个问题', [
                          report.total,
                          report.issues.length,
                        ]),
                        style: const TextStyle(color: ImmersivePalette.ink),
                      ),
                      subtitle: Text(
                        S.t('清理只是建议，删除前逐条确认，不会自动删除'),
                        style: const TextStyle(color: ImmersivePalette.muted),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final kind in HealthIssueKind.values)
                        Chip(
                          label: Text(
                            '${healthKindLabel(kind)} ${report.countOf(kind)}',
                          ),
                          backgroundColor: ImmersivePalette.capsule,
                          labelStyle: const TextStyle(
                            color: ImmersivePalette.ink,
                          ),
                          side: BorderSide.none,
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // B346: label + three chips overflow a
                  // 320dp row (worse at 1.3x) — wrap instead.
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Text(
                          S.t('长期未看判定'),
                          style: const TextStyle(color: ImmersivePalette.ink),
                        ),
                      ),
                      for (final days in const [90, 180, 365])
                        ChoiceChip(
                          label: Text(S.f('{} 天', [days])),
                          selected: _staleDays == days,
                          onSelected: (_) => _setStaleDays(days),
                          selectedColor: ImmersivePalette.accent,
                          backgroundColor: ImmersivePalette.capsule,
                          labelStyle: TextStyle(
                            color: _staleDays == days
                                ? ImmersivePalette.onAccent
                                : ImmersivePalette.ink,
                          ),
                          side: BorderSide.none,
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (report.issues.isEmpty)
                    Text(
                      S.t('收藏库很健康，没有发现问题'),
                      style: const TextStyle(color: ImmersivePalette.muted),
                    )
                  else
                    for (final kind in HealthIssueKind.values)
                      if (report.countOf(kind) > 0) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            '${healthKindLabel(kind)}（${report.countOf(kind)}）',
                            style: const TextStyle(
                              color: ImmersivePalette.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        for (final issue in report.issuesOf(kind))
                          Card(
                            color: ImmersivePalette.soft,
                            child: ListTile(
                              title: Text(
                                issue.title,
                                style: const TextStyle(
                                  color: ImmersivePalette.ink,
                                ),
                              ),
                              subtitle: Text(
                                healthDetailLabel(issue),
                                style: const TextStyle(
                                  color: ImmersivePalette.muted,
                                ),
                              ),
                              trailing:
                                  report.suggestedRemovalIds.contains(
                                    issue.entryId,
                                  )
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: ImmersivePalette.muted,
                                      ),
                                      tooltip: S.t('删除'),
                                      onPressed: () => _confirmRemove(issue),
                                    )
                                  : null,
                            ),
                          ),
                      ],
                ],
              ),
      ),
    );
  }
}
