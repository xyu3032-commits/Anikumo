import 'package:flutter/material.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/feature_customization.dart';

/// B425: 功能自定义 — hide entries the user does not use,
/// drag the ones they need to the front, restore a single
/// entry / one surface / everything. Applies live to the
/// main nav, settings categories and My-page entries.
class FeatureCustomizePage extends StatefulWidget {
  const FeatureCustomizePage({super.key});

  @override
  State<FeatureCustomizePage> createState() => _FeatureCustomizePageState();
}

class _FeatureCustomizePageState extends State<FeatureCustomizePage> {
  FeatureSurface _surface = FeatureSurface.nav;
  String _query = '';

  FeatureSurfaceDef get _def => featureSurfaceDef(_surface);
  FeatureLayout get _layout => FeatureLayouts.of(_surface);

  Future<void> _apply(FeatureLayout layout) async {
    await FeatureLayouts.set(_surface, layout);
    if (mounted) setState(() {});
  }

  void _undoable(String message, Map<FeatureSurface, FeatureLayout> before) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: S.t('撤销'),
          onPressed: () async {
            await FeatureLayouts.replaceAll(before);
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  Future<void> _toggle(String id) async {
    final next = toggleHidden(_def, _layout, id);
    if (next == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.f('至少保留 {} 个入口', [_def.minVisible]))),
      );
      return;
    }
    final before = FeatureLayouts.snapshot();
    final hiding = !isHidden(_def, _layout, id);
    await _apply(next);
    if (!mounted || !hiding) return;
    _undoable(S.f('已隐藏「{}」', [S.t(_def.byId(id)?.label ?? id)]), before);
  }

  Future<void> _confirmRestoreAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('一键恢复全部默认？')),
        content: Text(S.t('主导航、设置类目和我的入口的顺序与隐藏都会恢复默认。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('一键恢复')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final before = FeatureLayouts.snapshot();
    await FeatureLayouts.restoreAll();
    if (!mounted) return;
    setState(() {});
    _undoable(S.t('已恢复全部默认'), before);
  }

  Future<void> _applyMinimal() async {
    final before = FeatureLayouts.snapshot();
    await FeatureLayouts.replaceAll({
      for (final def in featureSurfaces)
        def.surface: minimalLayout(def, FeatureLayouts.of(def.surface)),
    });
    if (!mounted) return;
    setState(() {});
    _undoable(S.t('已应用简洁布局'), before);
  }

  @override
  Widget build(BuildContext context) {
    final def = _def;
    final layout = _layout;
    final order = effectiveOrder(def, layout);
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final id in order)
        if (q.isEmpty ||
            S.t(def.byId(id)!.label).toLowerCase().contains(q) ||
            def.byId(id)!.label.contains(q))
          id,
    ];
    final hiddenCount = order.where((id) => isHidden(def, layout, id)).length;
    return Scaffold(
      appBar: SysAppBar(
        title: Text(S.t('功能自定义')),
        actions: [
          IconButton(
            tooltip: S.t('一键恢复'),
            icon: const Icon(Icons.restart_alt_rounded),
            onPressed: FeatureLayouts.anyCustomized ? _confirmRestoreAll : null,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: SegmentedButton<FeatureSurface>(
              segments: [
                for (final d in featureSurfaces)
                  ButtonSegment(value: d.surface, label: Text(S.t(d.title))),
              ],
              selected: {_surface},
              onSelectionChanged: (s) => setState(() => _surface = s.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              decoration: InputDecoration(
                hintText: S.t('搜索入口'),
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    S.f('拖动排序，点眼睛隐藏不用入口。已隐藏 {} 个。', [hiddenCount]),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                TextButton(onPressed: _applyMinimal, child: Text(S.t('简洁布局'))),
                TextButton(
                  onPressed: isCustomized(def, layout)
                      ? () async {
                          final before = FeatureLayouts.snapshot();
                          await FeatureLayouts.restoreSurface(_surface);
                          if (!mounted) return;
                          setState(() {});
                          _undoable(S.t('本页已恢复默认'), before);
                        }
                      : null,
                  child: Text(S.t('恢复本页')),
                ),
              ],
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
              itemCount: shown.length,
              // Dragging a filtered subset would scramble the
              // full order; search is for finding, not sorting.
              buildDefaultDragHandles: q.isEmpty,
              onReorderItem: (oldIndex, newIndex) {
                if (q.isNotEmpty) return;
                _apply(reorderLayout(def, layout, oldIndex, newIndex));
              },
              itemBuilder: (context, index) {
                final id = shown[index];
                final item = def.byId(id)!;
                final hidden = isHidden(def, layout, id);
                final customized =
                    hidden || order.indexOf(id) != def.defaultOrder.indexOf(id);
                return ListTile(
                  key: ValueKey('${_surface.name}:$id'),
                  leading: Icon(
                    item.protected
                        ? Icons.lock_outline_rounded
                        : Icons.drag_handle_rounded,
                    color: hidden ? Theme.of(context).disabledColor : null,
                  ),
                  title: Text(
                    S.t(item.label),
                    style: hidden
                        ? TextStyle(
                            color: Theme.of(context).disabledColor,
                            decoration: TextDecoration.lineThrough,
                          )
                        : null,
                  ),
                  subtitle: item.protected
                      ? Text(S.t('必需入口，只能排序不能隐藏'))
                      : hidden
                      ? Text(S.t('已隐藏'))
                      : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (customized)
                        IconButton(
                          tooltip: S.t('恢复此项'),
                          icon: const Icon(Icons.restart_alt_rounded),
                          onPressed: () => _apply(restoreOne(def, layout, id)),
                        ),
                      IconButton(
                        tooltip: S.t(hidden ? '显示' : '隐藏'),
                        icon: Icon(
                          hidden
                              ? Icons.visibility_off_rounded
                              : Icons.visibility_rounded,
                        ),
                        onPressed: item.protected ? null : () => _toggle(id),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
