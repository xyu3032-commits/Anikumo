import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:anikumo/services/storage/storage.dart';

/// B425: user-customizable feature layout — hide unused
/// entries and drag the ones they need to the front, per
/// surface (main nav channels / settings categories /
/// My-page entries). One item can be restored alone, a
/// whole surface at once, or everything with one tap.
///
/// The layout is a pure value (order + hidden ids) so it
/// can be unit-tested without storage; [FeatureLayouts]
/// is the persisted singleton the UI listens to.
enum FeatureSurface { nav, settings, my }

class FeatureItemDef {
  const FeatureItemDef(this.id, this.label, {this.protected = false});

  final String id;

  /// Chinese source string, rendered through S.t.
  final String label;

  /// Protected entries can be reordered but never hidden
  /// (hiding them would trap the user: no way back into
  /// settings / the customize page / guest-mode toggle).
  final bool protected;
}

class FeatureSurfaceDef {
  const FeatureSurfaceDef({
    required this.surface,
    required this.title,
    required this.items,
    required this.minVisible,
    required this.minimalHidden,
  });

  final FeatureSurface surface;
  final String title;
  final List<FeatureItemDef> items;

  /// Hiding stops here so a surface never empties out.
  final int minVisible;

  /// Ids the one-tap 简洁 preset hides on this surface.
  final Set<String> minimalHidden;

  List<String> get defaultOrder => [for (final i in items) i.id];
  Set<String> get protectedIds => {
    for (final i in items)
      if (i.protected) i.id,
  };
  FeatureItemDef? byId(String id) {
    for (final i in items) {
      if (i.id == id) return i;
    }
    return null;
  }
}

/// The catalog. Ids are stable keys: nav channel ids,
/// settings route paths, MyDestination names. Labels reuse
/// the existing i18n source strings of each surface.
const List<FeatureSurfaceDef> featureSurfaces = [
  FeatureSurfaceDef(
    surface: FeatureSurface.nav,
    title: '主导航',
    minVisible: 2,
    minimalHidden: {'featured', 'moments', 'schedule'},
    items: [
      FeatureItemDef('recommend', '推荐'),
      FeatureItemDef('featured', '精选'),
      FeatureItemDef('discover', '发现'),
      FeatureItemDef('moments', '时光'),
      FeatureItemDef('schedule', '时间表'),
      FeatureItemDef('following', '追番'),
      FeatureItemDef('my', '我的', protected: true),
    ],
  ),
  FeatureSurfaceDef(
    surface: FeatureSurface.settings,
    title: '设置类目',
    minVisible: 3,
    minimalHidden: {'/settings/tmdb', '/settings/keyboard', '/settings/mcp'},
    items: [
      FeatureItemDef('/settings/player', '播放设置'),
      FeatureItemDef('/settings/danmaku', '弹幕设置'),
      FeatureItemDef('/settings/tmdb', '剧集图片'),
      FeatureItemDef('/settings/keyboard', '操作设置'),
      FeatureItemDef('/settings/plugin', '规则管理'),
      FeatureItemDef('/settings/mcp', 'MCP 服务'),
      FeatureItemDef('/settings/download-settings', '下载设置'),
      FeatureItemDef('/settings/theme', '外观设置'),
      FeatureItemDef('/settings/interface', '界面设置'),
      FeatureItemDef('/settings/customize', '功能自定义', protected: true),
      FeatureItemDef('/settings/sync', '同步设置'),
      FeatureItemDef('/settings/extras', 'Anikumo 增强'),
      FeatureItemDef('/settings/toolbox', '工具箱'),
      FeatureItemDef('/settings/proxy', '网络设置'),
      FeatureItemDef('/settings/update', '更新设置'),
      FeatureItemDef('/settings/storage', '存储与日志'),
      FeatureItemDef('/settings/about', '关于'),
    ],
  ),
  FeatureSurfaceDef(
    surface: FeatureSurface.my,
    title: '我的入口',
    minVisible: 3,
    minimalHidden: {
      'broadcastCountdown',
      'catchupPlan',
      'dailyPlan',
      'ratingBias',
      'seasonGuide',
      'videoWallpaper',
      'weeklyDigest',
      'ratingPrediction',
      'abandonedWinback',
      'seasonReview',
      'birthdays',
      'personFollows',
      'migration',
      'webRemote',
    },
    items: [
      FeatureItemDef('history', '历史记录'),
      FeatureItemDef('downloads', '离线下载'),
      FeatureItemDef('localVideo', '本地视频'),
      FeatureItemDef('watchCalendar', '观影日历'),
      FeatureItemDef('broadcastCountdown', '放送倒计时'),
      FeatureItemDef('watchRoom', '双人同看'),
      FeatureItemDef('catchupPlan', '补番计划'),
      FeatureItemDef('dailyPlan', '每日计划'),
      FeatureItemDef('watchGoal', '观看目标与番茄钟'),
      FeatureItemDef('staleCollect', '收藏过期提醒'),
      FeatureItemDef('calendarExport', '追番订阅导出'),
      FeatureItemDef('ratingBias', '评分分布与个人偏差'),
      FeatureItemDef('series', '系列合集'),
      FeatureItemDef('seasonGuide', '季度新番导视'),
      FeatureItemDef('sceneMoments', '名场面收藏夹'),
      FeatureItemDef('quoteSearch', '台词搜索'),
      FeatureItemDef('carMode', '车载大按钮模式'),
      FeatureItemDef('videoWallpaper', '视频壁纸'),
      FeatureItemDef('annualReport', '数据年报'),
      FeatureItemDef('weeklyDigest', 'AI 观影周报'),
      FeatureItemDef('watchHeatmap', '观看热力图'),
      FeatureItemDef('moodDiary', '情绪日记'),
      FeatureItemDef('taste', '口味画像'),
      FeatureItemDef('ratingPrediction', '评分预测'),
      FeatureItemDef('abandonedWinback', '弃番挽回'),
      FeatureItemDef('seasonReview', '整季回顾'),
      FeatureItemDef('libraryHealth', '收藏健康度'),
      FeatureItemDef('traffic', '流量用量'),
      FeatureItemDef('watchNotes', '观看笔记'),
      FeatureItemDef('achievements', '成就徽章'),
      FeatureItemDef('birthdays', '生日提醒'),
      FeatureItemDef('notifications', '通知中心'),
      FeatureItemDef('friends', '好友动态'),
      FeatureItemDef('personFollows', '关注人物'),
      FeatureItemDef('migration', '迁移助手'),
      FeatureItemDef('webRemote', '网页遥控器'),
      FeatureItemDef('profiles', '档案切换'),
      FeatureItemDef('privacySpace', '隐私空间'),
      FeatureItemDef('guestMode', '访客模式', protected: true),
      FeatureItemDef('rules', '规则设置'),
      FeatureItemDef('theme', '外观设置'),
      FeatureItemDef('player', '播放设置'),
      FeatureItemDef('danmaku', '弹幕设置'),
      FeatureItemDef('sync', '同步备份'),
      FeatureItemDef('storage', '存储管理'),
      FeatureItemDef('about', '关于 Anikumo'),
    ],
  ),
];

FeatureSurfaceDef featureSurfaceDef(FeatureSurface surface) =>
    featureSurfaces.firstWhere((d) => d.surface == surface);

/// One surface's layout: full order (hidden included, so
/// unhiding restores the dragged position) + hidden ids.
class FeatureLayout {
  const FeatureLayout({this.order = const [], this.hidden = const {}});

  final List<String> order;
  final Set<String> hidden;

  bool get isDefault => order.isEmpty && hidden.isEmpty;

  Map<String, Object?> toJson() => {'order': order, 'hidden': hidden.toList()};

  static FeatureLayout fromJson(Object? raw) {
    if (raw is! Map) return const FeatureLayout();
    List<String> strings(Object? v) => [
      if (v is List)
        for (final e in v)
          if (e is String && e.isNotEmpty) e,
    ];
    return FeatureLayout(
      order: strings(raw['order']),
      hidden: strings(raw['hidden']).toSet(),
    );
  }
}

/// Effective order for [def]: the stored order first
/// (unknown/duplicate ids dropped), then any catalog ids
/// the stored order predates, in default order — a newly
/// shipped feature appears at the end, never vanishes.
List<String> effectiveOrder(FeatureSurfaceDef def, FeatureLayout layout) {
  final known = def.defaultOrder.toSet();
  final seen = <String>{};
  return [
    for (final id in layout.order)
      if (known.contains(id) && seen.add(id)) id,
    for (final id in def.defaultOrder)
      if (seen.add(id)) id,
  ];
}

bool isHidden(FeatureSurfaceDef def, FeatureLayout layout, String id) =>
    layout.hidden.contains(id) && !def.protectedIds.contains(id);

/// Visible ids in display order. Protected ids are always
/// visible even if a stale/corrupt layout hides them, and
/// at least [FeatureSurfaceDef.minVisible] entries stay.
List<String> visibleIds(FeatureSurfaceDef def, FeatureLayout layout) {
  final order = effectiveOrder(def, layout);
  final visible = [
    for (final id in order)
      if (!isHidden(def, layout, id)) id,
  ];
  if (visible.length >= def.minVisible) return visible;
  for (final id in order) {
    if (visible.length >= def.minVisible) break;
    if (!visible.contains(id)) visible.add(id);
  }
  return visible;
}

/// Apply a layout to live items of a surface.
List<T> applyFeatureLayout<T>(
  FeatureSurfaceDef def,
  FeatureLayout layout,
  List<T> items,
  String Function(T) idOf,
) {
  final byId = {for (final item in items) idOf(item): item};
  return [
    for (final id in visibleIds(def, layout))
      if (byId.containsKey(id)) byId[id]!,
  ];
}

/// Whether [id] may be hidden right now.
bool canHide(FeatureSurfaceDef def, FeatureLayout layout, String id) {
  if (def.byId(id) == null || def.protectedIds.contains(id)) return false;
  if (isHidden(def, layout, id)) return false;
  return visibleIds(def, layout).length > def.minVisible;
}

/// Toggle one entry. Returns null when the change is not
/// allowed (protected / would empty the surface).
FeatureLayout? toggleHidden(
  FeatureSurfaceDef def,
  FeatureLayout layout,
  String id,
) {
  final order = effectiveOrder(def, layout);
  if (isHidden(def, layout, id)) {
    return FeatureLayout(order: order, hidden: {...layout.hidden}..remove(id));
  }
  if (!canHide(def, layout, id)) return null;
  return FeatureLayout(order: order, hidden: {...layout.hidden, id});
}

/// Drag-reorder within the effective order. Indices follow
/// ReorderableListView.onReorderItem semantics (newIndex
/// already adjusted for the removed item).
FeatureLayout reorderLayout(
  FeatureSurfaceDef def,
  FeatureLayout layout,
  int oldIndex,
  int newIndex,
) {
  final order = effectiveOrder(def, layout);
  if (oldIndex < 0 || oldIndex >= order.length) return layout;
  final target = newIndex.clamp(0, order.length - 1);
  final moved = order.removeAt(oldIndex);
  order.insert(target, moved);
  return FeatureLayout(order: order, hidden: layout.hidden);
}

/// Restore a single entry: unhide it and move it back to
/// its default position, leaving everything else custom.
FeatureLayout restoreOne(
  FeatureSurfaceDef def,
  FeatureLayout layout,
  String id,
) {
  final order = effectiveOrder(def, layout)..remove(id);
  final defaultIndex = def.defaultOrder.indexOf(id);
  if (defaultIndex < 0) return layout;
  order.insert(defaultIndex.clamp(0, order.length), id);
  return FeatureLayout(order: order, hidden: {...layout.hidden}..remove(id));
}

bool isCustomized(FeatureSurfaceDef def, FeatureLayout layout) {
  if (layout.hidden.any((id) => isHidden(def, layout, id))) return true;
  final order = effectiveOrder(def, layout);
  final defaults = def.defaultOrder;
  for (var i = 0; i < defaults.length; i++) {
    if (order[i] != defaults[i]) return true;
  }
  return false;
}

/// One-tap 简洁 preset: hide the surface's secondary
/// entries, keep the user's order for the rest.
FeatureLayout minimalLayout(FeatureSurfaceDef def, FeatureLayout layout) {
  return FeatureLayout(
    order: effectiveOrder(def, layout),
    hidden: {
      for (final id in def.minimalHidden)
        if (!def.protectedIds.contains(id)) id,
    },
  );
}

/// Persisted layouts for all surfaces + change notifier.
/// Surfaces listen to [revision] and re-apply live, so
/// edits in the customize page show up immediately.
class FeatureLayouts {
  FeatureLayouts._();

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Map<FeatureSurface, FeatureLayout>? _cache;

  static Map<FeatureSurface, FeatureLayout> get _all {
    final cached = _cache;
    if (cached != null) return cached;
    var raw = '';
    try {
      raw = GStorage.getSetting(SettingsKeys.featureLayoutJson);
    } catch (_) {
      // Storage not ready (tests / early startup): default.
    }
    final parsed = <FeatureSurface, FeatureLayout>{};
    try {
      final decoded = raw.isEmpty ? null : jsonDecode(raw);
      if (decoded is Map) {
        for (final surface in FeatureSurface.values) {
          parsed[surface] = FeatureLayout.fromJson(decoded[surface.name]);
        }
      }
    } catch (_) {
      // Corrupt layout JSON falls back to defaults rather
      // than hiding entries the user cannot get back.
    }
    return _cache = parsed;
  }

  static FeatureLayout of(FeatureSurface surface) =>
      _all[surface] ?? const FeatureLayout();

  static bool get anyCustomized =>
      featureSurfaces.any((def) => isCustomized(def, of(def.surface)));

  static Future<void> _save() async {
    final encoded = jsonEncode({
      for (final surface in FeatureSurface.values)
        if (!of(surface).isDefault) surface.name: of(surface).toJson(),
    });
    try {
      await GStorage.putSetting(SettingsKeys.featureLayoutJson, encoded);
    } catch (_) {
      // Keep the in-memory layout; persistence retries on
      // the next change.
    }
    revision.value++;
  }

  static Future<void> set(FeatureSurface surface, FeatureLayout layout) {
    _all[surface] = layout;
    return _save();
  }

  /// Restore one surface to default.
  static Future<void> restoreSurface(FeatureSurface surface) =>
      set(surface, const FeatureLayout());

  /// One-tap restore everything.
  static Future<void> restoreAll() {
    _cache = {};
    return _save();
  }

  /// Replace all layouts (undo / preset application).
  static Future<void> replaceAll(Map<FeatureSurface, FeatureLayout> layouts) {
    _cache = Map.of(layouts);
    return _save();
  }

  static Map<FeatureSurface, FeatureLayout> snapshot() => Map.of(_all);

  /// Test seam.
  static void debugReset() {
    _cache = null;
    revision.value = 0;
  }
}
