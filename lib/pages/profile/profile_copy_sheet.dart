import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/profile/app_profiles.dart';
import 'package:anikumo/services/profile/profile_copy.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B392 (#16): profile data copy sheet — pick source,
/// target and categories, confirm with entry counts,
/// then merge-copy (source kept, same-key entries in
/// the target overwritten, target-only entries kept).
Future<void> showProfileCopySheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    // B378: sheet surface pinned — an inner Theme does
    // not repaint the sheet itself.
    backgroundColor: ImmersivePalette.background,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: const _ProfileCopySheet(),
    ),
  );
}

const _categoryLabels = <ProfileCopyCategory, String>{
  ProfileCopyCategory.favorites: '收藏',
  ProfileCopyCategory.history: '历史与搜索记录',
  ProfileCopyCategory.settings: '设置（不含 PIN、隐私与密钥）',
  ProfileCopyCategory.downloads: '下载记录与屏蔽词',
  ProfileCopyCategory.film: '影视与小说书库',
};

class _ProfileCopySheet extends StatefulWidget {
  const _ProfileCopySheet();

  @override
  State<_ProfileCopySheet> createState() => _ProfileCopySheetState();
}

class _ProfileCopySheetState extends State<_ProfileCopySheet> {
  String _sourceId = AppProfiles.activeId;
  String? _targetId;
  final Set<ProfileCopyCategory> _categories = {
    ProfileCopyCategory.favorites,
  };
  bool _busy = false;

  List<AppProfile> get _targets => [
    for (final p in AppProfiles.profiles)
      if (p.id != _sourceId) p,
  ];

  Future<void> _run() async {
    final targetId = _targetId;
    if (targetId == null || _categories.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final counts = await ProfileCopy.preview(
        sourceId: _sourceId,
        categories: _categories,
      );
      if (!mounted) return;
      final sourceName = AppProfiles.profiles
          .firstWhere((p) => p.id == _sourceId)
          .name;
      final targetName = AppProfiles.profiles
          .firstWhere((p) => p.id == targetId)
          .name;
      final lines = [
        for (final category in _categories)
          '${S.t(_categoryLabels[category]!)}：${counts[category] ?? 0}',
      ].join('\n');
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => Theme(
          data: immersiveHomeTheme(Theme.of(dialogContext)),
          child: AlertDialog(
            title: Text(S.t('确认复制档案数据？')),
            content: Text(
              '${S.f('把「{}」的数据复制到「{}」。同名条目会被覆盖，目标档案独有的条目保留，源档案不删除。', [sourceName, targetName])}\n\n$lines',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(S.t('取消')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(S.t('开始复制')),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      final copied = await ProfileCopy.copy(
        sourceId: _sourceId,
        targetId: targetId,
        categories: _categories,
      );
      if (!mounted) return;
      final total = copied.values.fold<int>(0, (a, b) => a + b);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.f('复制完成，共 {} 条', [total]))),
      );
      Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          SnackBar(content: Text(S.t('复制失败，已回滚，源与目标档案数据未改动'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _profilePicker({
    required String label,
    required String? value,
    required List<AppProfile> profiles,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final p in profiles)
          DropdownMenuItem(value: p.id, child: Text(p.name)),
      ],
      onChanged: _busy ? null : onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final targets = _targets;
    if (_targetId != null && !targets.any((p) => p.id == _targetId)) {
      _targetId = null;
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              S.t('档案数据复制'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              S.t('把一个档案的收藏、历史等复制到另一个档案。只复制不删除源数据；设置类不复制 PIN、隐私状态、密钥与自填地址；隐藏标记会随复制，下载只复制记录、不共享文件，需在目标档案重新下载。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            _profilePicker(
              label: S.t('源档案'),
              value: _sourceId,
              profiles: AppProfiles.profiles,
              onChanged: (id) => setState(() => _sourceId = id ?? _sourceId),
            ),
            const SizedBox(height: 12),
            _profilePicker(
              label: S.t('目标档案'),
              value: _targetId,
              profiles: targets,
              onChanged: (id) => setState(() => _targetId = id),
            ),
            const SizedBox(height: 8),
            for (final category in ProfileCopyCategory.values)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(S.t(_categoryLabels[category]!)),
                value: _categories.contains(category),
                onChanged: _busy
                    ? null
                    : (on) => setState(() {
                        if (on == true) {
                          _categories.add(category);
                        } else {
                          _categories.remove(category);
                        }
                      }),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed:
                    _busy || _targetId == null || _categories.isEmpty
                    ? null
                    : _run,
                child: Text(_busy ? S.t('复制中…') : S.t('复制到目标档案')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
