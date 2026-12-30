import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/plugin/rule_import_validation.dart';
import 'package:anikumo/services/plugin/rule_repository.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 287 (#8): anime rule-source update checking,
/// the counterpart of the manga lane (batch 190).
///
/// The version signal, stated plainly: a rule file
/// declares a `version`, and the ONE repository the
/// user configured (规则仓库, [SettingsKeys.ruleRepositoryUrl])
/// lists every rule's current version in its
/// `index.json` catalog. So the check is one catalog
/// fetch compared against the installed rules by name —
/// the same "repository index" path the manga checker
/// tries first. Rules imported from a pasted URL or a
/// file record no origin (plugins.json stores only the
/// rule itself), so for them there is nothing to compare
/// against; they are simply absent from the verdict
/// unless the configured repository also lists them.
///
/// Novel sources were evaluated for the same treatment
/// and have NO usable signal — see the batch note:
/// the Legado source format defines no version field
/// (LegadoSourceDef carries name/url/rules only) and
/// imports record no origin URL or repository, so any
/// "update check" there would have to invent one.
///
/// Everything is best-effort: no repository configured,
/// a failed fetch or a broken catalog all yield an
/// empty verdict, never an error.

/// Fetches a repository catalog; injected in tests.
typedef RuleCatalogFetcher = Future<RuleCatalog> Function(String base);

/// Downloads one rule file from a repository; injected
/// in tests.
typedef RulePluginFetcher = Future<Plugin> Function(String base, String name);

/// One installed rule with a newer version available.
class RuleSourceUpdate {
  const RuleSourceUpdate({
    required this.name,
    required this.installedVersion,
    required this.latestVersion,
  });

  final String name;
  final String installedVersion;
  final String latestVersion;
}

/// Segment-wise dotted version compare — the same
/// semantics as the manga lane's (kept as a local copy
/// so the anime zone does not import the manga zone).
/// Empty versions never count as newer (or older): a
/// rule whose version is unknown is left alone.
bool isNewerRuleVersion(String latest, String installed) {
  final a = latest.trim();
  final b = installed.trim();
  if (a.isEmpty || b.isEmpty || a == b) return false;
  final pa = a.split('.');
  final pb = b.split('.');
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final sa = i < pa.length ? pa[i] : '';
    final sb = i < pb.length ? pb[i] : '';
    if (sa == sb) continue;
    final na = _segmentNumber(sa);
    final nb = _segmentNumber(sb);
    if (na != null && nb != null) {
      if (na != nb) return na > nb;
      continue;
    }
    return sa.compareTo(sb) > 0;
  }
  return false;
}

int? _segmentNumber(String segment) {
  final match = RegExp(r'^\d+').firstMatch(segment);
  if (match == null) return null;
  return int.tryParse(match.group(0)!);
}

/// The pure core: which installed rules does [catalog]
/// offer a newer version of? Matched by rule name
/// (case-insensitive, the collection's own keying);
/// catalog entries for rules that are not installed,
/// and rules the catalog does not list, are ignored.
/// Sorted by display name.
List<RuleSourceUpdate> ruleUpdatesFromCatalog({
  required List<Plugin> installed,
  required List<RuleCatalogItem> catalog,
}) {
  final byKey = <String, RuleCatalogItem>{};
  for (final item in catalog) {
    if (item.version.isEmpty) continue;
    byKey[pluginNameKey(item.name)] = item;
  }
  final updates = <RuleSourceUpdate>[];
  for (final plugin in installed) {
    final hit = byKey[pluginNameKey(plugin.name)];
    if (hit == null) continue;
    if (isNewerRuleVersion(hit.version, plugin.version)) {
      updates.add(
        RuleSourceUpdate(
          name: plugin.name,
          installedVersion: plugin.version,
          latestVersion: hit.version,
        ),
      );
    }
  }
  updates.sort((a, b) => a.name.compareTo(b.name));
  return updates;
}

abstract final class RuleSourceUpdates {
  /// Finds every installed rule the configured
  /// repository offers a newer version of. No
  /// repository configured → no verdict, by design.
  static Future<List<RuleSourceUpdate>> check({
    required List<Plugin> installed,
    RuleCatalogFetcher fetchCatalog = RuleRepository.fetchCatalog,
  }) async {
    final base = GStorage.getSetting(SettingsKeys.ruleRepositoryUrl);
    if (base.isEmpty) return const [];
    final RuleCatalog catalog;
    try {
      catalog = await fetchCatalog(base);
    } catch (_) {
      return const [];
    }
    return ruleUpdatesFromCatalog(
      installed: installed,
      catalog: catalog.items,
    );
  }

  /// Downloads each update from the configured
  /// repository and installs it through the controller
  /// (same-name overwrite, the repository page's own
  /// install path). Returns success/failure counts.
  static Future<({int updated, int failed})> apply({
    required PluginsController controller,
    required List<RuleSourceUpdate> updates,
    RulePluginFetcher fetchRule = RuleRepository.fetchRule,
  }) async {
    final base = GStorage.getSetting(SettingsKeys.ruleRepositoryUrl);
    if (base.isEmpty) return (updated: 0, failed: updates.length);
    final plugins = <Plugin>[];
    var failed = 0;
    for (final update in updates) {
      try {
        plugins.add(await fetchRule(base, update.name));
      } catch (_) {
        failed++;
      }
    }
    // B396 (#13): updates go through the same import
    // validation as every other door. No context here
    // for a confirm dialog, so blocked rules (unusable
    // base URL / in-batch site duplicate) are skipped
    // and counted as failed instead of installed.
    final validation = validateRuleImportBatch(
      plugins,
      installed: controller.pluginList,
    );
    failed += validation.skippedCount;
    if (validation.accepted.isNotEmpty) {
      try {
        await controller.updatePlugins(validation.accepted);
      } catch (_) {
        return (updated: 0, failed: updates.length);
      }
    }
    return (updated: validation.accepted.length, failed: failed);
  }
}
