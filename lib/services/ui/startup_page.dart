import 'package:anikumo/services/storage/storage.dart';

/// B379 （高5): the single source of truth for the default
/// startup page.
///
/// Two settings used to compete: 界面设置 wrote
/// [SettingsKeys.defaultStartupPage] (a route string,
/// read by init / onboarding / the tab guard) while
/// Anikumo 增强 wrote [SettingsKeys.startTabIndex] (an
/// int, applied once by the anime shell after landing on
/// 推荐）. Each page showed only its own value, the two
/// could disagree, and which one won depended on the
/// entry path.
///
/// Now [SettingsKeys.defaultStartupPage] is the only
/// stored choice and both pages render [options] from
/// [resolve]. A legacy start-tab value is honoured once
/// — when the route setting was never stored — so an
/// existing 增强 choice survives the merge; the first
/// explicit pick in either page writes the route and
/// the legacy int stops mattering.
abstract final class StartupPage {
  /// Route → label, in shell channel order, plus the
  /// manga zone the old int setting could also pick.
  static const options = <String, String>{
    '/tab/popular/': '推荐',
    '/tab/featured/': '精选',
    '/tab/discover/': '发现',
    '/tab/moments/': '时光',
    '/tab/timeline/': '时间表',
    '/tab/collect/': '追番',
    '/tab/my/': '我的',
    '/manga/': '漫画',
  };

  static const fallback = '/tab/popular/';

  /// Legacy startTabIndex → route. Indices are the
  /// post-remap shell order (batch 37/55); a value stored
  /// before those remaps ran is shifted the same way the
  /// shell used to shift it.
  static String? _legacyRoute() {
    var index = GStorage.getSetting(SettingsKeys.startTabIndex);
    if (!GStorage.getSetting(SettingsKeys.navTabsV2Migrated)) {
      index = const {3: 5, 4: 6, 5: 7, 6: 8}[index] ?? index;
    }
    if (!GStorage.getSetting(SettingsKeys.navTabsV3Migrated)) {
      index = const {3: 2, 4: 3, 5: 4, 6: 5, 7: 6, 8: 7}[index] ?? index;
    }
    if (index <= 0) return null;
    final routes = options.keys.toList();
    return index < routes.length ? routes[index] : null;
  }

  /// The route the app should open on, and the value both
  /// settings pages display.
  static String resolve() {
    if (GStorage.hasStoredSetting(SettingsKeys.defaultStartupPage)) {
      final stored = GStorage.getSetting(
        SettingsKeys.defaultStartupPage,
      );
      if (options.containsKey(stored)) return stored;
    }
    return _legacyRoute() ?? fallback;
  }

  static Future<void> set(String route) async {
    if (!options.containsKey(route)) return;
    await GStorage.putSetting(SettingsKeys.defaultStartupPage, route);
  }
}
