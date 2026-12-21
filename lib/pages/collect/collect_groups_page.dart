import 'package:flutter/material.dart';

import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/services/collect/collect_groups.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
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
  }

  Future<void> _persist() async {
    await _state.save();
    if (mounted) setState(() {});
  }

  Future<void> _addGroup() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(S.t('新建分组')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(hintText: S.t('分组名称')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(S.t('取消'))),
          TextButton(
            onPressed: () => Navigator.pop(c, ctrl.text.trim()),
            child: Text(S.t('确定')),
          ),
        ],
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
      builder: (c) => AlertDialog(
        title: Text(S.t('编辑标签')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(hintText: S.t('空格分隔多个标签')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(S.t('取消'))),
          TextButton(
            onPressed: () => Navigator.pop(c, ctrl.text),
            child: Text(S.t('确定')),
          ),
        ],
      ),
    );
    if (text == null) return;
    _state.setTags(key, text.split(RegExp(r'\s+')));
    await _persist();
  }

  @override
  Widget build(BuildContext context) {
    final items = GStorage.collectibles.values
        .map((c) => c.bangumiItem)
        .toList();
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        appBar: AppBar(title: Text(S.t('收藏分组'))),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _addGroup,
          icon: const Icon(Icons.add),
          label: Text(S.t('新建分组')),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_state.groups.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(S.t('还没有分组，点右下角新建'), textAlign: TextAlign.center),
              ),
            for (final g in _state.groups)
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
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: S.t('删除分组（不删收藏）'),
                  onPressed: () async {
                    _state.deleteGroup(g.id);
                    await _persist();
                  },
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
                    for (final g in _state.groups)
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
