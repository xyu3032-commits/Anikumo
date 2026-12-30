import 'package:flutter/material.dart';

import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/work_storage_ranking.dart';
import 'package:anikumo/utils/format.dart';

/// B391 (#13): per-work storage ranking with cleanup
/// suggestions. Read-only — deleting stays in each
/// zone's download manager.
class WorkStoragePage extends StatefulWidget {
  const WorkStoragePage({super.key});

  @override
  State<WorkStoragePage> createState() => _WorkStoragePageState();
}

class _WorkStoragePageState extends State<WorkStoragePage> {
  late final Future<List<WorkStorageRow>> _rows = WorkStorageRanking.measure();

  String _zoneLabel(String zone) => switch (zone) {
    'anime' => S.t('动漫下载'),
    'manga' => S.t('漫画下载'),
    _ => S.t('影视下载'),
  };

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('按作品占用排行')),
      body: PrivacyGate.guestMode
          ? GeneralEmptyState(
              icon: AnikumoIcons.folder_rounded,
              title: S.t('访客模式不可用'),
            )
          : FutureBuilder<List<WorkStorageRow>>(
              future: _rows,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final rows = snapshot.data!;
                if (rows.isEmpty) {
                  return GeneralEmptyState(
                    icon: AnikumoIcons.folder_rounded,
                    title: S.t('暂无下载占用'),
                  );
                }
                final suggested = rows.where((r) => r.suggestCleanup);
                final suggestedBytes = suggested.fold(
                  0,
                  (sum, r) => sum + r.bytes,
                );
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      S.f('建议清理 {} 部 · 约 {}，删除请到各区下载管理', [
                        suggested.length,
                        formatBytes(suggestedBytes),
                      ]),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    for (final row in rows)
                      Card(
                        child: ListTile(
                          leading: Icon(
                            row.suggestCleanup
                                ? AnikumoIcons.cleaning_services_rounded
                                : AnikumoIcons.folder_rounded,
                          ),
                          title: Text(
                            row.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${_zoneLabel(row.zone)} · '
                            '${formatBytes(row.bytes)}'
                            '${row.suggestCleanup ? ' · ${S.t('建议清理')}' : ''}',
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
