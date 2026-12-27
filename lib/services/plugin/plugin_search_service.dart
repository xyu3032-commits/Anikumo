import 'dart:async';

import 'package:anikumo/modules/search/plugin_search_module.dart';
import 'package:anikumo/pages/info/info_controller.dart';
import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/plugin/plugin_circuit_breaker.dart';
import 'package:anikumo/services/plugin/source_health_report.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/plugin/rule_engine_models.dart';
import 'package:anikumo/utils/async_session.dart';

class PluginSearchService {
  PluginSearchService({
    required this.infoController,
    required this.pluginsController,
    PluginCircuitBreaker? circuitBreaker,
  }) : circuitBreaker = circuitBreaker ?? PluginCircuitBreaker();

  final InfoController infoController;
  final PluginsController pluginsController;

  /// Skips plugins that keep failing after a short streak, so one dead
  /// source can no longer stall every search for a full timeout window.
  final PluginCircuitBreaker circuitBreaker;

  /// Upper bound for a single plugin's search. One hung source must not
  /// stall the whole multi-source search: after this the plugin is
  /// marked [PluginSearchStatus.timeout] and the rest move on, which
  /// also bounds how long [queryAllSource] can take overall.
  static const Duration perPluginTimeout = Duration(seconds: 12);

  final RuleCancelToken _cancelToken = RuleCancelToken();

  /// Per-plugin sessions so a replacement query (alias/manual search)
  /// invalidates the write-back of the still-running previous one.
  final Map<String, AsyncSessionOwner> _querySessions = {};
  bool _isCancelled = false;

  /// B375: search generation. Every new top-level search
  /// (single source, fallback chain, all sources) bumps
  /// it; in-flight work from an older generation must
  /// not write results/status over the newer search.
  /// The per-plugin sessions alone could not stop a
  /// fallback chain for an old keyword from continuing
  /// to query (and publish) after a new search started,
  /// nor a disabled source's late result landing after
  /// queryAllSource cleared the lists.
  int _generation = 0;

  bool _isStale(int generation) => _isCancelled || generation != _generation;

  Future<void> querySource(String keyword, String pluginName) =>
      _querySource(keyword, pluginName, ++_generation);

  Future<void> _querySource(
    String keyword,
    String pluginName,
    int generation,
  ) async {
    for (final plugin in pluginsController.pluginList) {
      if (plugin.name == pluginName) {
        infoController.pluginSearchResponseList.removeWhere(
          (response) => response.pluginName == pluginName,
        );
        infoController.pluginSearchStatus[pluginName] =
            PluginSearchStatus.pending;
        // A manual single-source query is the user's explicit retry, so it
        // may probe even while the circuit is open.
        await _queryPlugin(
          plugin,
          keyword,
          forceProbe: true,
          generation: generation,
        );
        return;
      }
    }
  }

  bool _hasResults(String pluginName) =>
      infoController.pluginSearchStatus[pluginName] ==
          PluginSearchStatus.success &&
      infoController.pluginSearchResponseList.any(
        (r) => r.pluginName == pluginName && r.data.isNotEmpty,
      );

  /// B370 (#15): single-source search with auto-fallback.
  /// On no-result/failure (not captcha — the user may
  /// solve it), try up to [SettingsKeys.searchAutoFallbackCount]
  /// other enabled sources in list order. Returns the
  /// source that actually produced results, or null.
  /// Pure candidate order is [searchFallbackOrder].
  Future<String?> querySourceWithFallback(
    String keyword,
    String pluginName,
  ) async {
    final generation = ++_generation;
    await _querySource(keyword, pluginName, generation);
    if (_isStale(generation)) return null;
    if (_hasResults(pluginName)) return pluginName;
    if (infoController.pluginSearchStatus[pluginName] ==
        PluginSearchStatus.captcha) {
      return null;
    }
    var limit = 0;
    try {
      limit = GStorage.getSetting(SettingsKeys.searchAutoFallbackCount);
    } catch (_) {}
    if (limit <= 0) return null;
    final disabled = DisabledRuleSources.load();
    final candidates = searchFallbackOrder(
      [for (final p in pluginsController.pluginList) p.name],
      pluginName,
      disabled: disabled,
      limit: limit,
    );
    for (final name in candidates) {
      if (_isStale(generation)) return null;
      await _querySource(keyword, name, generation);
      if (_isStale(generation)) return null;
      if (_hasResults(name)) return name;
      if (infoController.pluginSearchStatus[name] ==
          PluginSearchStatus.captcha) {
        continue;
      }
    }
    return null;
  }

  /// Publishes the result page harvested by the captcha webview, skipping
  /// one network round trip. Returns false when the HTML does not parse
  /// into results; callers should fall back to [querySource].
  bool applyHarvestedSearchResult(String pluginName, String html) {
    if (_isCancelled) return false;
    // B375: publishing a harvested result supersedes any
    // in-flight search for an older keyword.
    _generation++;
    for (final plugin in pluginsController.pluginList) {
      if (plugin.name != pluginName) continue;
      final result = plugin.parseHarvestedSearch(html);
      if (result == null) return false;
      infoController.pluginSearchResponseList.removeWhere(
        (response) => response.pluginName == pluginName,
      );
      infoController.pluginSearchStatus[pluginName] =
          PluginSearchStatus.success;
      circuitBreaker.recordSuccess(pluginName);
      pluginsController.validityTracker.markSearchValid(pluginName);
      infoController.pluginSearchResponseList.add(result);
      return true;
    }
    return false;
  }

  Future<void> queryAllSource(String keyword) async {
    final generation = ++_generation;
    infoController.pluginSearchResponseList.clear();
    infoController.pluginSearchStatus.clear();

    // B360 (#47): sources disabled from the health report
    // are skipped by multi-source search (never deleted;
    // a manual single-source query still probes them).
    final disabled = DisabledRuleSources.load();
    final plugins = [
      for (final p in pluginsController.pluginList)
        if (!disabled.contains(p.name)) p,
    ];
    for (final plugin in plugins) {
      infoController.pluginSearchStatus[plugin.name] =
          PluginSearchStatus.pending;
    }
    await Future.wait(
      plugins.map(
        (plugin) => _queryPlugin(plugin, keyword, generation: generation),
      ),
    );
  }

  Future<void> _queryPlugin(
    Plugin plugin,
    String keyword, {
    bool forceProbe = false,
    required int generation,
  }) async {
    if (_isStale(generation)) return;
    if (!circuitBreaker.canExecute(plugin.name, forceProbe: forceProbe)) {
      AnikumoLogger().i(
        'PluginSearchService: circuit open, skipping ${plugin.name} '
        '(${circuitBreaker.consecutiveFailures(plugin.name)} consecutive '
        'failures)',
      );
      if (!_isStale(generation)) {
        infoController.pluginSearchStatus[plugin.name] =
            PluginSearchStatus.circuitOpen;
      }
      return;
    }
    final session = _querySessions
        .putIfAbsent(plugin.name, AsyncSessionOwner.new)
        .begin();
    try {
      final rawResult = await plugin
          .queryBangumi(keyword, shouldRethrow: true, cancelToken: _cancelToken)
          .timeout(perPluginTimeout);
      // Rule sites often repeat an entry (e.g. a "recommended" block
      // duplicating the first hit); collapse those before publishing.
      final result = PluginSearchResponse(
        pluginName: rawResult.pluginName,
        data: dedupeSearchItems(rawResult.data),
      );
      if (_isStale(generation) || session.isStale) {
        circuitBreaker.releaseProbe(plugin.name);
        return;
      }
      circuitBreaker.recordSuccess(plugin.name);
      infoController.pluginSearchStatus[plugin.name] =
          PluginSearchStatus.success;
      if (result.data.isNotEmpty) {
        pluginsController.validityTracker.markSearchValid(plugin.name);
      }
      infoController.pluginSearchResponseList.add(result);
    } catch (error) {
      if (_isStale(generation) || session.isStale) {
        circuitBreaker.releaseProbe(plugin.name);
        return;
      }
      if (error is TimeoutException) {
        // The source is reachable too slowly to be useful right now;
        // count it as a failure so repeated stalls trip the breaker.
        circuitBreaker.recordFailure(plugin.name);
        AnikumoLogger().w(
          'PluginSearchService: search timed out for ${plugin.name}',
        );
        infoController.pluginSearchStatus[plugin.name] =
            PluginSearchStatus.timeout;
        return;
      }
      _handleSearchError(plugin, error);
    }
  }

  void _handleSearchError(Plugin plugin, Object error) {
    if (error is CaptchaRequiredException) {
      // The site answered with a challenge: it is alive, not failing.
      circuitBreaker.recordAlive(error.pluginName);
      AnikumoLogger().i(
        'PluginSearchService: captcha required for ${error.pluginName}',
      );
      infoController.pluginSearchStatus[error.pluginName] =
          PluginSearchStatus.captcha;
      return;
    }
    if (error is NoResultException) {
      // The site answered with an empty result set: also alive.
      circuitBreaker.recordAlive(error.pluginName);
      AnikumoLogger().i(
        'PluginSearchService: no results for ${error.pluginName}',
      );
      infoController.pluginSearchStatus[error.pluginName] =
          PluginSearchStatus.noResult;
      return;
    }
    final name = error is SearchErrorException ? error.pluginName : plugin.name;
    circuitBreaker.recordFailure(name);
    AnikumoLogger().w('PluginSearchService: search error for $name');
    infoController.pluginSearchStatus[name] = PluginSearchStatus.error;
  }

  void cancel() {
    _isCancelled = true;
    _generation++;
    _cancelToken.cancel();
  }
}

/// B375: hard cap for auto-fallback retries, matching
/// the settings dropdown (0-5). A stored value outside
/// that range (older build, hand-edited backup) must
/// not turn one failed search into dozens of queries.
const int maxSearchAutoFallback = 5;

/// Pure fallback candidate order: every other enabled
/// source in list order, deduplicated, capped at
/// [limit] clamped to [maxSearchAutoFallback].
List<String> searchFallbackOrder(
  List<String> allNames,
  String failedName, {
  required Set<String> disabled,
  required int limit,
}) {
  final capped = limit.clamp(0, maxSearchAutoFallback);
  if (capped <= 0) return const [];
  final seen = <String>{};
  return [
    for (final name in allNames)
      if (name != failedName && !disabled.contains(name) && seen.add(name))
        name,
  ].take(capped).toList();
}
