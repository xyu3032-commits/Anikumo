import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/sync/conflict_items.dart';
import 'package:anikumo/services/sync/conflict_merge.dart';
import 'package:anikumo/services/sync/webdav.dart';
import 'package:anikumo/services/sync/zone_sync.dart';

String _stamp(DateTime time) {
  String pad(int v) => v.toString().padLeft(2, '0');
  return '${time.year}-${pad(time.month)}-${pad(time.day)} '
      '${pad(time.hour)}:${pad(time.minute)}';
}

/// Batch 274 (#39): parked zone-sync conflicts. A
/// conflict means this device and the server copy both
/// changed since the last agreed sync — nothing was
/// overwritten.
///
/// Batch 354 (#23): the card now compares both sides
/// (entry counts + server update time) and offers a
/// third choice — merge both sides (favorites/history
/// union, de-duplicated; progress newer-wins) — next
/// to take-remote and keep-local. Nothing is ever
/// silently overwritten.
class SyncConflictsPage extends StatefulWidget {
  const SyncConflictsPage({super.key});

  @override
  State<SyncConflictsPage> createState() => _SyncConflictsPageState();
}

class _SyncConflictsPageState extends State<SyncConflictsPage> {
  late List<SyncConflict> _conflicts = SyncConflicts.load();
  final Map<String, Map<String, String>> _localPayloads = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadLocalPayloads();
  }

  Future<void> _loadLocalPayloads() async {
    for (final conflict in _conflicts) {
      try {
        _localPayloads[conflict.zone] = await ZoneSyncService.buildPayload(
          conflict.zone,
        );
      } catch (e) {
        AnikumoLogger().w('SyncConflicts: local payload failed', error: e);
      }
    }
    if (mounted) setState(() {});
  }

  /// B396 (#3): re-base the ledger on the remote
  /// bundle, decision hash stripped of any
  /// non-participating manga progress.
  Future<void> _rebaseOnRemote(SyncConflict conflict) =>
      ZoneSyncService.markSynced(
        conflict.zone,
        ZoneSyncService.hashOfPayload(conflict.remotePayload),
        decisionHash: ZoneSyncService.hashOfPayload(
          ZoneSyncService.decisionPayload(
            conflict.zone,
            conflict.remotePayload,
          ),
        ),
        strippedHash: ZoneSyncService.strippedHashOfPayload(
          conflict.zone,
          conflict.remotePayload,
        ),
      );

  void _refresh() {
    _conflicts = SyncConflicts.load();
    _localPayloads.clear();
    _loadLocalPayloads();
  }

  Future<void> _applyRemote(SyncConflict conflict) async {
    // B396 (#7): guest mode never resolves conflicts.
    if (PrivacyGate.guestMode) return;
    setState(() => _busy = true);
    try {
      await WebDav().resolveZoneConflictWithRemote(conflict.zone);
      if (mounted) {
        AnikumoDialog.showToast(context: context, message: S.t('已采用服务器数据'));
      }
    } catch (e) {
      AnikumoLogger().w('SyncConflicts: apply remote failed', error: e);
      if (mounted) {
        AnikumoDialog.showToast(context: context, message: S.t('处理失败，请稍后重试'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
        });
      }
    }
  }

  Future<void> _keepLocal(SyncConflict conflict) async {
    if (PrivacyGate.guestMode) return;
    setState(() => _busy = true);
    await SyncConflicts.drop(conflict.zone);
    // Re-base on the REMOTE hash: the local payload
    // then counts as "changed since the agreement" and
    // the remote as unchanged, so the next sync
    // uploads the local data instead of conflicting
    // (or worse, downloading over it).
    await _rebaseOnRemote(conflict);
    if (mounted) {
      setState(() {
        _busy = false;
        _refresh();
      });
      AnikumoDialog.showToast(
        context: context,
        message: S.t('已保留本机数据，下次同步将上传'),
      );
    }
  }

  Future<void> _merge(SyncConflict conflict) async {
    if (PrivacyGate.guestMode) return;
    setState(() => _busy = true);
    try {
      // B396 (#3/#11): with the cloud bookmark off,
      // manga progress is excluded from the merge
      // (local untouched, server copy preserved at
      // upload); with it on, the merged progress is
      // applied exactly by applyPayloadExact.
      final local = ZoneSyncService.decisionPayload(
        conflict.zone,
        _localPayloads[conflict.zone] ??
            await ZoneSyncService.buildPayload(conflict.zone),
      );
      final merged = mergeZonePayloads(
        conflict.zone,
        local,
        ZoneSyncService.decisionPayload(conflict.zone, conflict.remotePayload),
      );
      await ZoneSyncService.applyPayloadExact(conflict.zone, merged);
      await SyncConflicts.drop(conflict.zone);
      // Same re-base as keep-local: the merged payload
      // differs from the remote, so the next sync
      // uploads it.
      await _rebaseOnRemote(conflict);
      if (mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.t('已合并两边数据，下次同步将上传'),
        );
      }
    } catch (e) {
      AnikumoLogger().w('SyncConflicts: merge failed', error: e);
      if (mounted) {
        AnikumoDialog.showToast(context: context, message: S.t('处理失败，请稍后重试'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
        });
      }
    }
  }

  /// B391 (#14): per-item choice sheet.
  Future<void> _perItem(SyncConflict conflict) async {
    if (PrivacyGate.guestMode) return;
    // B396 (#3/#11): progress items are only offered
    // while the cloud bookmark participates; a
    // choice made here is applied exactly (and then
    // uploaded on the next sync), never re-merged
    // away by newer-wins.
    final local = ZoneSyncService.decisionPayload(
      conflict.zone,
      _localPayloads[conflict.zone] ??
          await ZoneSyncService.buildPayload(conflict.zone),
    );
    final remote = ZoneSyncService.decisionPayload(
      conflict.zone,
      conflict.remotePayload,
    );
    if (!mounted) return;
    final items = diffConflictItems(conflict.zone, local, remote);
    if (items.isEmpty) {
      AnikumoDialog.showToast(context: context, message: S.t('两边没有逐条差异，可直接合并'));
      return;
    }
    final choices = <String, String>{};
    final applied = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    S.f('逐条处理 {} 条差异', [items.length]),
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final item in items)
                        ListTile(
                          title: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            item.bothSides
                                ? S.t('两边都有改动')
                                : item.inLocal
                                ? S.t('仅本机有')
                                : S.t('仅服务器有'),
                          ),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              for (final (value, label) in [
                                ('local', '本机'),
                                ('remote', '服务器'),
                              ])
                                ChoiceChip(
                                  label: Text(S.t(label)),
                                  selected: choices[item.key] == value,
                                  onSelected: (selected) => setSheetState(() {
                                    if (selected) {
                                      choices[item.key] = value;
                                    } else {
                                      choices.remove(item.key);
                                    }
                                  }),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () =>
                              Navigator.of(sheetContext).pop(false),
                          child: Text(S.t('取消')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.of(sheetContext).pop(true),
                          child: Text(S.t('应用逐条选择')),
                        ),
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
    if (applied != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = applyConflictChoices(
        conflict.zone,
        local,
        remote,
        choices,
      );
      await ZoneSyncService.applyPayloadExact(conflict.zone, result);
      await SyncConflicts.drop(conflict.zone);
      await _rebaseOnRemote(conflict);
      if (mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.t('已按逐条选择合并，下次同步将上传'),
        );
      }
    } catch (e) {
      AnikumoLogger().w('SyncConflicts: per-item failed', error: e);
      if (mounted) {
        AnikumoDialog.showToast(context: context, message: S.t('处理失败，请稍后重试'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
        });
      }
    }
  }

  @override
  // B396 (#7): guest mode hides the conflicts page
  // whole (direct routes included); the actions
  // above also refuse in guest mode.
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('同步冲突'), builder: _buildGuarded);

  Widget _buildGuarded(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('同步冲突')),
      body: _conflicts.isEmpty
          ? GeneralEmptyState(
              icon: AnikumoIcons.check_circle_outline_rounded,
              title: S.t('没有待处理的同步冲突'),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  S.t('以下分区在本机和服务器上都有新改动，尚未自动合并：'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                for (final conflict in _conflicts)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            S.t(ZoneSyncService.zoneLabel(conflict.zone)),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            S.f('本机 {} 条 · 服务器 {} 条', [
                              _localPayloads[conflict.zone] == null
                                  ? '…'
                                  : zonePayloadTotalCount(
                                      conflict.zone,
                                      _localPayloads[conflict.zone]!,
                                    ),
                              zonePayloadTotalCount(
                                conflict.zone,
                                ZoneSyncService.decisionPayload(
                                  conflict.zone,
                                  conflict.remotePayload,
                                ),
                              ),
                            ]),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          Text(
                            S.f('服务器数据更新于 {}', [
                              _stamp(
                                DateTime.fromMillisecondsSinceEpoch(
                                  conflict.remoteUpdatedAtMs,
                                ),
                              ),
                            ]),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton(
                                onPressed: _busy
                                    ? null
                                    : () => _merge(conflict),
                                child: Text(S.t('合并两边')),
                              ),
                              OutlinedButton(
                                onPressed: _busy
                                    ? null
                                    : () => _perItem(conflict),
                                child: Text(S.t('逐条处理')),
                              ),
                              OutlinedButton(
                                onPressed: _busy
                                    ? null
                                    : () => _applyRemote(conflict),
                                child: Text(S.t('采用服务器数据')),
                              ),
                              OutlinedButton(
                                onPressed: _busy
                                    ? null
                                    : () => _keepLocal(conflict),
                                child: Text(S.t('保留本机数据')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
