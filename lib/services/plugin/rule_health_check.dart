import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:anikumo/plugins/plugins.dart';

/// Batch 321 (#3): installed rule-source health probe.
///
/// Every installed rule is probed once through its real
/// search entry (`queryBangumi`), with a short timeout:
/// - [RuleHealthStatus.ok]      — the site answered (results,
///                                empty results, or a captcha
///                                page all mean it is alive);
/// - [RuleHealthStatus.timeout] — no answer within the probe
///                                deadline;
/// - [RuleHealthStatus.error]   — the request threw.
///
/// Probing is read-only: a failed rule is only marked and
/// given a repair suggestion — never deleted automatically.
enum RuleHealthStatus { ok, timeout, error }

class RuleHealthResult {
  const RuleHealthResult({
    required this.pluginName,
    required this.status,
    required this.latencyMs,
    this.detail = '',
  });

  final String pluginName;
  final RuleHealthStatus status;
  final int latencyMs;
  final String detail;

  bool get isFailed => status != RuleHealthStatus.ok;
}

/// Probe keyword: a common short title so the rule's search
/// list can parse normally. Pure.
const String kRuleHealthProbeKeyword = '进击的巨人';

/// Default per-rule probe deadline. Pure.
const Duration kRuleHealthProbeTimeout = Duration(seconds: 10);

/// Maps a probe outcome to a status: timeout exception →
/// timeout; captcha / empty results mean the site answered,
/// so they count as alive (ok); anything else → error.
/// Pure, so the status rule is unit-testable.
RuleHealthStatus classifyRuleProbeError(Object error) {
  if (error is TimeoutException) return RuleHealthStatus.timeout;
  if (error is CaptchaRequiredException) return RuleHealthStatus.ok;
  if (error is NoResultException) return RuleHealthStatus.ok;
  return RuleHealthStatus.error;
}

/// Chinese status label key (for S.t). Pure.
String ruleHealthStatusLabelKey(RuleHealthStatus status) => switch (status) {
  RuleHealthStatus.ok => '正常',
  RuleHealthStatus.timeout => '超时',
  RuleHealthStatus.error => '报错',
};

/// Chinese repair-suggestion key (for S.t) shown under a
/// failed rule. It only advises the user; nothing is
/// changed or removed automatically. Pure.
String ruleHealthSuggestionKey(RuleHealthStatus status, {String? baseUrl}) {
  final host = (baseUrl ?? '').trim();
  switch (status) {
    case RuleHealthStatus.ok:
      return '';
    case RuleHealthStatus.timeout:
      return host.isEmpty
          ? '规则站点响应超时：可检查网络或代理、稍后重测；也可编辑规则更换可用的站点地址。'
          : '规则站点响应超时：可检查网络或代理、稍后重测；也可编辑规则，把站点地址（$host）换成可访问的镜像。';
    case RuleHealthStatus.error:
      return '规则站点请求报错：站点可能改版、失效或拦截了请求；可编辑规则更新地址与解析规则，或重新导入新版规则。';
  }
}

/// One-line detail for a failed probe (host + short reason).
String describeRuleProbeError(RuleHealthStatus status, String detail) {
  final trimmed = detail.trim();
  if (status == RuleHealthStatus.timeout) {
    return '超过 ${kRuleHealthProbeTimeout.inSeconds} 秒未响应';
  }
  if (trimmed.isEmpty) return '请求失败';
  return trimmed.length > 80 ? '${trimmed.substring(0, 80)}…' : trimmed;
}

/// Injectable single-rule probe (tests replace the network
/// call; production uses [RuleSourceHealthService.probePlugin]).
typedef RuleProbe = Future<RuleHealthResult> Function(Plugin plugin);

abstract final class RuleSourceHealthService {
  /// Probes one rule through its own search path. Never
  /// throws: every failure becomes a [RuleHealthResult].
  static Future<RuleHealthResult> probePlugin(
    Plugin plugin, {
    String keyword = kRuleHealthProbeKeyword,
    Duration timeout = kRuleHealthProbeTimeout,
  }) async {
    final watch = Stopwatch()..start();
    try {
      await plugin.queryBangumi(keyword, shouldRethrow: true).timeout(timeout);
      watch.stop();
      return RuleHealthResult(
        pluginName: plugin.name,
        status: RuleHealthStatus.ok,
        latencyMs: watch.elapsedMilliseconds,
      );
    } catch (error) {
      watch.stop();
      final status = classifyRuleProbeError(error);
      return RuleHealthResult(
        pluginName: plugin.name,
        status: status,
        latencyMs: watch.elapsedMilliseconds,
        detail: status == RuleHealthStatus.ok
            ? ''
            : describeRuleProbeError(status, '$error'),
      );
    }
  }

  /// Probes every rule concurrently; results keep the
  /// installed order. Injectable [probe] for tests.
  static Future<List<RuleHealthResult>> probeAll(
    List<Plugin> plugins, {
    RuleProbe? probe,
    String keyword = kRuleHealthProbeKeyword,
    Duration timeout = kRuleHealthProbeTimeout,
  }) async {
    final run =
        probe ?? (p) => probePlugin(p, keyword: keyword, timeout: timeout);
    final results = await Future.wait(plugins.map(run));
    return results;
  }
}

/// Batch 321 (#3): holds the latest probe results for the
/// rule list page (statuses, retest, failed-rule lookups).
/// Pure state holder — no deletion, no persistence.
class RuleHealthStore extends ChangeNotifier {
  final Map<String, RuleHealthResult> _results = {};
  bool _running = false;
  int _runId = 0;

  bool get running => _running;
  Map<String, RuleHealthResult> get results => Map.unmodifiable(_results);

  RuleHealthResult? resultFor(String pluginName) => _results[pluginName];

  /// B385 (#34): replaces one rule's result after an
  /// auto-fix retest, without a full probe pass.
  void updateResult(RuleHealthResult result) {
    _results[result.pluginName] = result;
    notifyListeners();
  }

  bool isFailed(String pluginName) => _results[pluginName]?.isFailed ?? false;

  List<RuleHealthResult> get failedResults =>
      _results.values.where((r) => r.isFailed).toList(growable: false);

  /// Runs a probe pass (one-click retest calls this again).
  /// A newer pass supersedes an in-flight older one.
  Future<List<RuleHealthResult>> run(
    List<Plugin> plugins, {
    RuleProbe? probe,
    String keyword = kRuleHealthProbeKeyword,
    Duration timeout = kRuleHealthProbeTimeout,
  }) async {
    final runId = ++_runId;
    _running = true;
    notifyListeners();
    try {
      final list = await RuleSourceHealthService.probeAll(
        plugins,
        probe: probe,
        keyword: keyword,
        timeout: timeout,
      );
      if (runId == _runId) {
        _results
          ..clear()
          ..addEntries(list.map((r) => MapEntry(r.pluginName, r)));
      }
      return list;
    } finally {
      if (runId == _runId) {
        _running = false;
        notifyListeners();
      }
    }
  }
}
