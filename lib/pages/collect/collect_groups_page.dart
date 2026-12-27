import 'package:flutter/material.dart';

import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/pages/collect/collect_share_dialog.dart';
import 'package:anikumo/pages/collect/smart_groups_sheet.dart';
import 'package:anikumo/services/collect/collect_groups.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B310 #6 manage custom groups/tags and assign collectibles.
class CollectGroupsPage extends StatefulWidget {
  const CollectGroupsPage({super.key});
  @override
  State<CollectGroupsPage> createState() => _CollectGroupsPageState();
}

class _CollectGroupsPageState extends State<CollectGroupsPage> {
  late CollectGroupsState _state;
  static const _palette = [
    0xFFDCBFA0,
    0xFF7FB2E5,
    0xFF9BD1A8,
    0xFFE59BB0,
    0xFFB9A7E5,
  ];

  @override
  void initState() {
    super.initState();
    _state = CollectGroupsState.load();
    PrivacySpace.revision.addListener(_onPrivacyChanged);
    PrivacyGate.guestRevision.addListener(_onPrivacyChanged);
  }

  @override
  void dispose() {
    PrivacySpace.revision.removeListener(_onPrivacyChanged);
    PrivacyGate.guestRevision.removeListener(_onPrivacyChanged);
    super.dispose();
  }

  void _onPrivacyChanged() {
    if (mounted) setState(() => _state = CollectGroupsState.load());
  }

  Future<void> _persist() async {
    await _state.save();
    if (mounted) setState(() {});
  }

  Future<void> _addGroup() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (c) => Theme(
        data: immersiveHomeTheme(Theme.of(c)),
        child: Builder(
          builder: (c) => AlertDialog(
            title: Text(S.t('新建分组')),
            content: TextField(
              controller: ctrl,
              autofocus: true,
              decoration: InputDecoration(hintText: S.t('分组名称')),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(S.t('取消')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(c, ctrl.text.trim()),
                child: Text(S.t('确定')),
              ),
            ],
          ),
        ),
      ),
    );
    if (name == null || name.isEmpty) return;
    _state.addGroup(name, _palette[_state.groups.length % _palette.length]);
    await _persist();
  }

  Future<void> _editTags(BangumiItem item) async {
    final key = CollectGroupsState.itemKey('anime', item.id);
    final ctrl = TextEditingController(
      text: (_state.tagsOf[key] ?? []).join(' '),
    );
    final text = await showDialog<String>(
      context: context,
      builder: (c) => Theme(
        data: immersiveHomeTheme(Theme.of(c)),
        child: Builder(
          builder: (c) => AlertDialog(
            title: Text(S.t('编辑标签')),
            content: TextField(
              controller: ctrl,
              autofocus: true,
              decoration: InputDecoration(hintText: S.t('空格分隔多个标签')),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(S.t('取消')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(c, ctrl.text),
                child: Text(S.t('确定')),
              ),
            ],
          ),
        ),
      ),
    );
    if (text == null) return;
    _state.setTags(key, text.split(RegExp(r'\s+')));
    await _persist();
  }

  @override
  Widget build(BuildContext context) {
    // B375: guest mode hides grouping; locked privacy
    // space hides hidden groups (name included) and works.
    if (PrivacyGate.guestMode) {
      return Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: Scaffold(
          appBar: AppBar(title: Text(S.t('收藏分组'))),
          body: Center(child: Text(S.t('访客模式下分组已隐藏'))),
        ),
      );
    }
    final hidden = PrivacySpace.hiddenChecker();
    final visibleGroups = [
      for (final g in _state.groups)
        if (!PrivacySpace.isHiddenGroup(g.id)) g,
    ];
    final items = GStorage.collectibles.values
        .where((c) => !hidden('anime:${c.bangumiItem.id}'))
        .map((c) => c.bangumiItem)
        .toList();
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        appBar: AppBar(
          title: Text(S.t('收藏分组')),
          actions: [
            // B371 (#20): smart grouping preview.
            IconButton(
              icon: const Icon(Icons.auto_awesome_outlined),
              tooltip: S.t('智能分组'),
              onPressed: () async {
                final changed =
                    await showSmartGroupsSheet(context, state: _state);
                if (changed && mounted) {
                  setState(() => _state = CollectGroupsState.load());
                }
              },
            ),
            // Batch 358 (#38): import a shared group.
            IconButton(
              icon: const Icon(Icons.qr_code_scanner_rounded),
              tooltip: S.t('导入分享码'),
              onPressed: () async {
                final changed = await importGroupShareCode(
                  context,
                  state: _state,
                );
                if (changed && mounted) {
                  setState(() => _state = CollectGroupsState.load());
                }
              },
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _addGroup,
          icon: const Icon(Icons.add),
          label: Text(S.t('新建分组')),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (visibleGroups.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(S.t('还没有分组，点右下角新建'), textAlign: TextAlign.center),
              ),
            for (final g in visibleGroups)
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Color(g.colorValue),
                  radius: 10,
                ),
                title: Text(g.name),
                subtitle: Text(
                  S.f('{} 部作品', [
                    _state.groupOf.values.where((l) => l.contains(g.id)).length,
                  ]),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.share_outlined),
                      tooltip: S.t('分享分组'),
                      onPressed: () =>
                          showGroupShareCode(context, group: g, state: _state),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: S.t('删除分组（不删收藏）'),
                      onPressed: () async {
                        _state.deleteGroup(g.id);
                        await _persist();
                      },
                    ),
                  ],
                ),
              ),
            const Divider(height: 32),
            for (final item in items)
              ListTile(
                title: Text(
                  item.nameCn.isEmpty ? item.name : item.nameCn,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Wrap(
                  spacing: 6,
                  children: [
                    for (final g in visibleGroups)
                      FilterChip(
                        label: Text(
                          g.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected:
                            _state
                                .groupOf[CollectGroupsState.itemKey(
                                  'anime',
                                  item.id,
                                )]
                                ?.contains(g.id) ??
                            false,
                        onSelected: (on) async {
                          _state.assign(
                            CollectGroupsState.itemKey('anime', item.id),
                            g.id,
                            on,
                          );
                          await _persist();
                        },
                      ),
                    for (final t
                        in _state.tagsOf[CollectGroupsState.itemKey(
                              'anime',
                              item.id,
                            )] ??
                            const <String>[])
                      Chip(
                        label: Text(
                          '#$t',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.label_outline),
                  tooltip: S.t('编辑标签'),
                  onPressed: () => _editTags(item),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
