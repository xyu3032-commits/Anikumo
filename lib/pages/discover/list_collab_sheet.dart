import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/library/list_collab.dart';
import 'package:anikumo/services/library/list_collab_store.dart';
import 'package:anikumo/services/library/user_library.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B394 (#27): collaborative editing sheet for one
/// list. The sync address is user-supplied (their own
/// host); credentials in the URL are refused. Pull
/// three-way merges, push refuses on conflict and
/// says so. Locked-hidden works are never uploaded
/// and survive a pull locally.
Future<void> showListCollabSheet(
  BuildContext context, {
  required UserList list,
  required Future<void> Function(List<int> mergedIds) onMerged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: ImmersivePalette.background,
    builder: (context) => _ListCollabSheet(list: list, onMerged: onMerged),
  );
}

class _ListCollabSheet extends StatefulWidget {
  const _ListCollabSheet({required this.list, required this.onMerged});

  final UserList list;
  final Future<void> Function(List<int> mergedIds) onMerged;

  @override
  State<_ListCollabSheet> createState() => _ListCollabSheetState();
}

class _ListCollabSheetState extends State<_ListCollabSheet> {
  late final TextEditingController _url;
  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(
      text: ListCollabStore.stateFor(widget.list.id).url,
    );
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  List<int> get _visibleIds {
    final hidden = PrivacySpace.hiddenChecker();
    return [
      for (final id in widget.list.bangumiIds)
        if (!hidden('anime:$id')) id,
    ];
  }

  List<int> get _hiddenIds {
    final hidden = PrivacySpace.hiddenChecker();
    return [
      for (final id in widget.list.bangumiIds)
        if (hidden('anime:$id')) id,
    ];
  }

  Future<bool> _saveUrl() async {
    final raw = _url.text.trim();
    if (raw.isEmpty) {
      setState(() => _status = S.t('先填写你自己的同步地址'));
      return false;
    }
    final normalized = normalizeCollabUrl(raw);
    if (normalized == null) {
      setState(() => _status = S.t('地址无效：需要 http/https 地址，且不能带账号密码或密钥参数'));
      return false;
    }
    final state = ListCollabStore.stateFor(widget.list.id);
    await ListCollabStore.saveState(
      widget.list.id,
      state.copyWith(url: normalized),
    );
    return true;
  }

  String _statusText(CollabSyncOutcome outcome, {required bool pull}) {
    return switch (outcome.status) {
      CollabSyncStatus.ok =>
        pull
            ? S.f('已合并：新增 {} 部，移除 {} 部{}', [
                outcome.merge?.addedByRemote.length ?? 0,
                outcome.merge?.removedByRemote.length ?? 0,
                (outcome.merge?.hasConflict ?? false)
                    ? S.f('；有 {} 处冲突已保留双方条目，请检查', [
                        outcome.merge!.conflictIds.length +
                            (outcome.merge!.orderConflict ? 1 : 0),
                      ])
                    : '',
              ])
            : S.t('已推送到同步地址'),
      CollabSyncStatus.noUrl => S.t('先填写你自己的同步地址'),
      CollabSyncStatus.badUrl => S.t('地址无效：需要 http/https 地址，且不能带账号密码或密钥参数'),
      CollabSyncStatus.fetchFailed => S.t('连接同步地址失败，本地片单未改动'),
      CollabSyncStatus.badDocument => S.t('同步地址返回的内容不是片单文档，本地未改动'),
      CollabSyncStatus.conflict => S.t('冲突：远端已被他人修改且本地也有改动，未覆盖。请先拉取合并再推送'),
    };
  }

  Future<void> _pull() async {
    if (_busy || !await _saveUrl()) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    final outcome = await ListCollabStore.pull(
      listId: widget.list.id,
      localIds: _visibleIds,
    );
    if (outcome.status == CollabSyncStatus.ok && outcome.merge != null) {
      final merged = [...outcome.merge!.mergedIds, ..._hiddenIds];
      await widget.onMerged(merged);
      await ListCollabStore.markSynced(
        widget.list.id,
        outcome.merge!.mergedIds,
        outcome.doc?.updatedMs ?? 0,
      );
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = _statusText(outcome, pull: true);
    });
  }

  Future<void> _push() async {
    if (_busy || !await _saveUrl()) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    final outcome = await ListCollabStore.push(
      listId: widget.list.id,
      name: widget.list.name,
      localIds: _visibleIds,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = _statusText(outcome, pull: false);
    });
    if (outcome.status == CollabSyncStatus.ok) {
      AnikumoDialog.showToast(context: context, message: _status!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ListCollabStore.stateFor(widget.list.id);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                S.f('协作编辑「{}」', [widget.list.name]),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                S.t(
                  '填你自己的同步地址（能 GET 返回片单文档、接受 PUT 的 http/https 地址，'
                  '例如你自己的服务器或网盘直链接口）。应用不提供服务器；地址不能带账号密码或密钥。'
                  '拉取会三方合并，冲突会保留双方条目并提示；推送发现远端已被修改会拒绝覆盖。'
                  '隐私空间隐藏的作品不会上传。',
                ),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: S.t('同步地址'),
                  hintText: 'https://example.com/my-list.json',
                  border: const OutlineInputBorder(),
                ),
              ),
              if (state.lastSyncMs > 0) ...[
                const SizedBox(height: 8),
                Text(
                  S.f('上次同步：{}', [
                    DateTime.fromMillisecondsSinceEpoch(
                      state.lastSyncMs,
                    ).toString().substring(0, 16),
                  ]),
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (_status != null) ...[
                const SizedBox(height: 12),
                Text(_status!, style: theme.textTheme.bodyMedium),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _pull,
                      icon: const Icon(Icons.cloud_download_outlined),
                      label: Text(S.t('拉取合并')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _push,
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: Text(S.t('推送')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
