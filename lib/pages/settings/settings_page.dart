import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/settings/back_interceptor.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/widget/content_section.dart';
import 'package:anikumo/pages/settings/player_settings.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/feature_customization.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

class _SettingsCategory {
  const _SettingsCategory({
    required this.label,
    required this.description,
    required this.icon,
    required this.path,
    this.keywords = '',
  });

  final String label;
  final String description;
  final IconData icon;
  final String path;

  /// B421: extra search terms (synonyms / sub-features)
  /// so searching a feature name finds its category.
  final String keywords;
}

class _SettingsGroup {
  const _SettingsGroup({required this.title, required this.categories});

  final String title;
  final List<_SettingsCategory> categories;
}

const List<_SettingsGroup> _settingsGroups = [
  _SettingsGroup(
    title: '播放',
    categories: [
      _SettingsCategory(
        label: '播放设置',
        description: '解码、渲染与播放行为',
        icon: AnikumoIcons.display_settings_rounded,
        path: '/settings/player',
      ),
      _SettingsCategory(
        label: '弹幕设置',
        description: '弹幕来源与显示效果',
        icon: AnikumoIcons.subtitles_rounded,
        path: '/settings/danmaku',
      ),
      _SettingsCategory(
        label: '剧集图片',
        description: '选集里的每集剧照与资料',
        icon: AnikumoIcons.image_rounded,
        path: '/settings/tmdb',
      ),
      _SettingsCategory(
        label: '操作设置',
        description: '播放器按键映射',
        icon: AnikumoIcons.keyboard_rounded,
        path: '/settings/keyboard',
      ),
    ],
  ),
  _SettingsGroup(
    title: '资源',
    categories: [
      _SettingsCategory(
        label: '规则管理',
        description: '番剧资源规则',
        icon: AnikumoIcons.extension_rounded,
        path: '/settings/plugin',
        keywords: '规则 源 插件 仓库',
      ),
      _SettingsCategory(
        label: 'MCP 服务',
        description: '外部 AI / Codex 连接操控漫画源',
        icon: AnikumoIcons.hub_rounded,
        path: '/settings/mcp',
        keywords: 'mcp ai codex 令牌 端口 漫画源 请求头 诊断 插件 token',
      ),
      _SettingsCategory(
        label: '下载设置',
        description: '并发数与弹幕缓存',
        icon: AnikumoIcons.downloading_rounded,
        path: '/settings/download-settings',
        keywords: '下载 并发 缓存',
      ),
    ],
  ),
  _SettingsGroup(
    title: '应用',
    categories: [
      _SettingsCategory(
        label: '外观设置',
        description: '主题、配色与字体',
        icon: AnikumoIcons.palette_rounded,
        path: '/settings/theme',
        keywords: '主题 深色 字体 配色',
      ),
      _SettingsCategory(
        label: '界面设置',
        description: '启动、窗口行为与展示信息',
        icon: AnikumoIcons.pages_rounded,
        path: '/settings/interface',
      ),
      _SettingsCategory(
        label: '功能自定义',
        description: '隐藏不用入口、拖动排序、一键恢复',
        icon: AnikumoIcons.tune_rounded,
        path: '/settings/customize',
        keywords: '隐藏 排序 拖动 恢复 自定义 入口 导航',
      ),
      _SettingsCategory(
        label: '同步设置',
        description: '追番状态与多设备同步',
        icon: AnikumoIcons.cloud_rounded,
        path: '/settings/sync',
        keywords: '同步 webdav bangumi 备份 云',
      ),
      _SettingsCategory(
        label: 'Anikumo 增强',
        description: '字体、启动页、定时深色、应用锁、存储与历史工具',
        icon: AnikumoIcons.auto_awesome_rounded,
        path: '/settings/extras',
        keywords: '应用锁 字体 启动页 历史 存储 备份',
      ),
      _SettingsCategory(
        label: '工具箱',
        description: '卡片样式、玻璃效果、本地备份与常用工具',
        icon: AnikumoIcons.construction_rounded,
        path: '/settings/toolbox',
        keywords: '备份 工具 卡片 玻璃',
      ),
      _SettingsCategory(
        label: '网络设置',
        description: '访问加速与代理',
        icon: AnikumoIcons.language_rounded,
        path: '/settings/proxy',
        keywords: '代理 网络 加速 dns',
      ),
    ],
  ),
  _SettingsGroup(
    title: '其他',
    categories: [
      _SettingsCategory(
        label: '更新设置',
        description: '应用与规则更新',
        icon: AnikumoIcons.update_rounded,
        path: '/settings/update',
        keywords: '更新 热修复 版本 检查',
      ),
      _SettingsCategory(
        label: '存储与日志',
        description: '图片缓存与错误日志',
        icon: AnikumoIcons.storage_rounded,
        path: '/settings/storage',
        keywords: '缓存 日志 存储 清理 沙箱 录制 巡检 预下载',
      ),
      _SettingsCategory(
        label: '关于',
        description: '版本与开源信息',
        icon: AnikumoIcons.info_outline_rounded,
        path: '/settings/about',
      ),
    ],
  ),
];

String _normalizePath(String path) =>
    path.endsWith('/') ? path.substring(0, path.length - 1) : path;

bool _isWithinPath(String location, String path) =>
    location == path || location.startsWith('$path/');

String _categoryPath(String location) {
  if (location == '/settings') {
    return '/settings/player';
  }
  if (_isWithinPath(location, '/settings/bangumi') ||
      _isWithinPath(location, '/settings/webdav')) {
    return '/settings/sync';
  }
  for (final group in _settingsGroups) {
    for (final category in group.categories) {
      if (_isWithinPath(location, category.path)) {
        return category.path;
      }
    }
  }
  return location;
}

class _SettingsCategorySelected extends Notification {
  const _SettingsCategorySelected(this.path);

  final String path;
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.location});

  final String location;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _outletKey = GlobalKey<RouterOutletState>();
  Object? _categoryNavigation;
  late String _location = _normalizePath(widget.location);

  String get _selectedCategoryPath => _categoryPath(_location);
  bool get _isSecondaryRoute =>
      _location != '/settings' && _location != _selectedCategoryPath;

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) {
      _categoryNavigation = null;
      _location = _normalizePath(widget.location);
    }
  }

  void _replaceCategory(String path) {
    final outlet = _outletKey.currentState!;
    // Nested pushes leave _location unchanged, so check the stack as well.
    if (!outlet.canPop && !_isSecondaryRoute && _selectedCategoryPath == path) {
      return;
    }
    _categoryNavigation = null;
    outlet.navigate(path);
    setState(() => _location = path);
  }

  Future<void> _pushCategory(String path) async {
    if (_categoryNavigation != null) return;
    final navigation = Object();
    final previousLocation = _location;
    _categoryNavigation = navigation;
    setState(() => _location = path);
    await _outletKey.currentState!.push<void>(path);
    // Ignore completions from history replaced by a rail selection.
    if (!mounted || _categoryNavigation != navigation) return;
    setState(() {
      _categoryNavigation = null;
      _location = previousLocation;
    });
  }

  void _goBack() {
    // B379 （高3): the outlet pop is declarative and never
    // consults the child page's PopScope, so ask the
    // registered interceptors (sync busy / history edit /
    // rule multi-select / DLNA sub-directory) first.
    if (BackInterceptor.handle()) return;
    if (_outletKey.currentState?.maybePop() ?? false) return;
    _exitSettings();
  }

  void _exitSettings() {
    // The wide-layout app-bar back lands here directly;
    // it must honour the same interception instead of
    // leaving settings mid-sync / mid-edit.
    if (BackInterceptor.handle()) return;
    if (!context.maybePop()) context.navigate('/tab/my');
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth > LayoutBreakpoint.compact['width']!;
        return NavigatorPopHandler<Object?>(
          onPopWithResult: (_) => _goBack(),
          child: Scaffold(
            appBar: wide
                ? SysAppBar(
                    title: Text(S.t('设置')),
                    leading: BackButton(onPressed: _exitSettings),
                  )
                : null,
            body: SafeArea(
              top: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Keep the outlet at the same tree position on resize.
                  SizedBox(
                    width: wide ? 280 : 0,
                    child: Offstage(
                      offstage: !wide,
                      child: _SettingsMenu(
                        wide: true,
                        selectedPath: _selectedCategoryPath,
                        onSelect: _replaceCategory,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SettingsPaneScope(
                      embedded: wide,
                      showBackButton: _isSecondaryRoute,
                      onBack: _goBack,
                      child: NotificationListener<_SettingsCategorySelected>(
                        onNotification: (notification) {
                          _pushCategory(notification.path);
                          return true;
                        },
                        child: Theme(
                          data: Theme.of(context).copyWith(
                            pageTransitionsTheme: settingsPageTransitionsTheme,
                          ),
                          child: RouterOutlet(key: _outletKey),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class SettingsIndexPage extends StatelessWidget {
  const SettingsIndexPage({super.key});

  @override
  Widget build(BuildContext context) {
    if (SettingsPaneScope.of(context)?.embedded ?? false) {
      return const PlayerSettingsPage();
    }
    return Scaffold(
      appBar: SysAppBar(
        title: Text(S.t('设置')),
        leading: BackButton(
          onPressed: () {
            if (!context.maybePop()) context.navigate('/tab/my');
          },
        ),
      ),
      body: _SettingsMenu(
        wide: false,
        onSelect: (path) => _SettingsCategorySelected(path).dispatch(context),
      ),
    );
  }
}

class _SettingsMenu extends StatefulWidget {
  const _SettingsMenu({
    required this.wide,
    this.selectedPath,
    required this.onSelect,
  });

  final bool wide;
  final String? selectedPath;
  final ValueChanged<String> onSelect;

  @override
  State<_SettingsMenu> createState() => _SettingsMenuState();
}

class _SettingsMenuState extends State<_SettingsMenu> {
  // B420 feature layering: settings grew past scanning —
  // a search box filters categories across groups, groups
  // stay as the layer structure when not searching.
  String _query = '';
  final _searchController = TextEditingController();

  bool get wide => widget.wide;
  String? get selectedPath => widget.selectedPath;
  ValueChanged<String> get onSelect => widget.onSelect;

  bool _matches(_SettingsGroup group, _SettingsCategory c, String q) =>
      S.t(c.label).toLowerCase().contains(q) ||
      c.label.toLowerCase().contains(q) ||
      S.t(c.description).toLowerCase().contains(q) ||
      c.description.toLowerCase().contains(q) ||
      c.keywords.toLowerCase().contains(q) ||
      S.t(group.title).toLowerCase().contains(q) ||
      group.title.contains(q);

  // B425: apply the user's hide/order layout. Order is
  // global across groups (applied within each group);
  // searching bypasses hiding so a hidden category is
  // always findable again, never lost.
  List<_SettingsGroup> get _visibleGroups {
    final def = featureSurfaceDef(FeatureSurface.settings);
    final layout = FeatureLayouts.of(FeatureSurface.settings);
    final rank = {
      for (final (i, id) in effectiveOrder(def, layout).indexed) id: i,
    };
    List<_SettingsCategory> ordered(List<_SettingsCategory> cats) => [...cats]
      ..sort(
        (a, b) => (rank[a.path] ?? 1 << 20).compareTo(rank[b.path] ?? 1 << 20),
      );
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return [
        for (final group in _settingsGroups)
          if (group.categories.any((c) => !isHidden(def, layout, c.path)))
            _SettingsGroup(
              title: group.title,
              categories: ordered([
                for (final c in group.categories)
                  if (!isHidden(def, layout, c.path)) c,
              ]),
            ),
      ];
    }
    return [
      for (final group in _settingsGroups)
        if (group.categories.any((c) => _matches(group, c, q)))
          _SettingsGroup(
            title: group.title,
            categories: ordered([
              for (final c in group.categories)
                if (_matches(group, c, q)) c,
            ]),
          ),
    ];
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // B425: rebuild live when the customize page changes
    // the layout (wide rail sits next to the editor).
    return ValueListenableBuilder<int>(
      valueListenable: FeatureLayouts.revision,
      builder: (context, _, _) => _buildMenu(context),
    );
  }

  Widget _buildMenu(BuildContext context) {
    final groups = _visibleGroups;
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: ListView(
        padding: wide
            ? const EdgeInsets.fromLTRB(4, 0, 0, 12)
            : const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(wide ? 16 : 0, 8, wide ? 16 : 0, 4),
            child: TextField(
              decoration: InputDecoration(
                hintText: S.t('搜索设置'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => setState(() {
                          _query = '';
                          _searchController.clear();
                        }),
                      ),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (groups.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(S.t('没有匹配的设置')),
            ),
          for (final group in groups)
            if (wide) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 16, 28, 8),
                child: SectionHeader(title: Text(S.t(group.title))),
              ),
              for (final category in group.categories)
                _RailDestination(
                  category: category,
                  selected: selectedPath == category.path,
                  onTap: () => onSelect(category.path),
                ),
            ] else
              // B425 UI slimming: settings groups collapse
              // into layers (first group open, search opens
              // all) — nothing removed, one tap to expand.
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ExpansionTile(
                  key: ValueKey(
                    'settings-group:${group.title}:${_query.isNotEmpty}',
                  ),
                  initiallyExpanded: _query.isNotEmpty || group == groups.first,
                  title: Text(S.t(group.title)),
                  subtitle: Text(S.f('{} 项', [group.categories.length])),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    for (final category in group.categories)
                      SettingsCategoryTile(
                        icon: category.icon,
                        title: S.t(category.label),
                        description: S.t(category.description),
                        onTap: () => onSelect(category.path),
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _RailDestination extends StatelessWidget {
  const _RailDestination({
    required this.category,
    required this.selected,
    required this.onTap,
  });

  final _SettingsCategory category;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final foreground = selected
        ? colorScheme.onSecondaryContainer
        : colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: selected ? colorScheme.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                const SizedBox(width: 16),
                Icon(category.icon, size: 24, color: foreground),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    S.t(category.label),
                    style: textTheme.labelLarge?.copyWith(color: foreground),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
