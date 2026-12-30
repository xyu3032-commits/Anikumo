import 'package:anikumo/plugins/plugins.dart';

/// B394 (#32): batch rule-import dedup + validation.
/// The parser already dedupes by name inside one file;
/// this layer checks the parsed batch against itself
/// and the installed rules before anything is saved:
/// same site under a different name (duplicate base
/// URL), unusable base/search URLs, and missing
/// selectors for the declared mode. Issues are
/// reported per rule; [RuleImportValidation.accepted]
/// drops only exact site duplicates within the batch
/// (first wins) and rules with no usable base URL —
/// everything else imports with its warnings shown,
/// matching the existing replace-by-name semantics.
enum RuleImportIssueKind {
  duplicateSiteInBatch,
  duplicateSiteInstalled,
  replacesInstalled,
  invalidBaseUrl,
  invalidSearchUrl,
  missingSelectors,
}

class RuleImportIssue {
  const RuleImportIssue({
    required this.ruleName,
    required this.kind,
    this.detail = '',
  });

  final String ruleName;
  final RuleImportIssueKind kind;

  /// The other rule's name for duplicate/replace kinds.
  final String detail;

  /// Chinese message key for S.t / S.f. Pure.
  String get messageKey => switch (kind) {
    RuleImportIssueKind.duplicateSiteInBatch => '与本批「{}」是同一站点，已跳过',
    RuleImportIssueKind.duplicateSiteInstalled => '与已安装的「{}」是同一站点',
    RuleImportIssueKind.replacesInstalled => '将替换已安装的同名规则',
    RuleImportIssueKind.invalidBaseUrl => '站点地址无效，已跳过',
    RuleImportIssueKind.invalidSearchUrl => '搜索地址无效，导入后可能搜不到',
    RuleImportIssueKind.missingSelectors => '缺少搜索/选集选择器，导入后可能无法使用',
  };

  bool get blocksImport =>
      kind == RuleImportIssueKind.duplicateSiteInBatch ||
      kind == RuleImportIssueKind.invalidBaseUrl;
}

class RuleImportValidation {
  const RuleImportValidation({required this.accepted, required this.issues});

  final List<Plugin> accepted;
  final List<RuleImportIssue> issues;

  int get skippedCount => issues.where((i) => i.blocksImport).length;
}

/// Site identity: scheme-insensitive host + path,
/// trailing slash and default ports ignored, so
/// http://a.com/ and https://a.com dedupe. Null when
/// the URL is not a usable http(s) address. Pure.
String? ruleSiteKey(String rawUrl) {
  final text = rawUrl.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  var path = uri.path;
  while (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path == '/') path = '';
  final port = uri.hasPort && uri.port != 80 && uri.port != 443
      ? ':${uri.port}'
      : '';
  return '${uri.host.toLowerCase()}$port$path';
}

bool _usableHttpUrl(String raw, {bool allowPlaceholder = false}) {
  var text = raw.trim();
  if (text.isEmpty) return false;
  if (allowPlaceholder) {
    // Search URLs carry a keyword placeholder such as
    // {keyword} / @keyword; strip it before parsing.
    text = text
        .replaceAll(RegExp(r'\{[^}]*\}'), 'x')
        .replaceAll('@keyword', 'x');
  }
  final uri = Uri.tryParse(text);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

/// Validates [batch] against [installed]. Pure.
RuleImportValidation validateRuleImportBatch(
  List<Plugin> batch, {
  List<Plugin> installed = const [],
}) {
  final issues = <RuleImportIssue>[];
  final accepted = <Plugin>[];
  final batchSites = <String, String>{};
  final installedSites = <String, String>{};
  final installedNames = <String>{};
  for (final plugin in installed) {
    installedNames.add(pluginNameKey(plugin.name));
    final key = ruleSiteKey(plugin.baseUrl);
    if (key != null) installedSites.putIfAbsent(key, () => plugin.name);
  }
  for (final plugin in batch) {
    final siteKey = ruleSiteKey(plugin.baseUrl);
    if (siteKey == null) {
      issues.add(
        RuleImportIssue(
          ruleName: plugin.name,
          kind: RuleImportIssueKind.invalidBaseUrl,
        ),
      );
      continue;
    }
    final batchTwin = batchSites[siteKey];
    if (batchTwin != null &&
        pluginNameKey(batchTwin) != pluginNameKey(plugin.name)) {
      issues.add(
        RuleImportIssue(
          ruleName: plugin.name,
          kind: RuleImportIssueKind.duplicateSiteInBatch,
          detail: batchTwin,
        ),
      );
      continue;
    }
    batchSites[siteKey] = plugin.name;
    if (installedNames.contains(pluginNameKey(plugin.name))) {
      issues.add(
        RuleImportIssue(
          ruleName: plugin.name,
          kind: RuleImportIssueKind.replacesInstalled,
        ),
      );
    } else {
      final installedTwin = installedSites[siteKey];
      if (installedTwin != null) {
        issues.add(
          RuleImportIssue(
            ruleName: plugin.name,
            kind: RuleImportIssueKind.duplicateSiteInstalled,
            detail: installedTwin,
          ),
        );
      }
    }
    if (!_usableHttpUrl(plugin.searchURL, allowPlaceholder: true)) {
      issues.add(
        RuleImportIssue(
          ruleName: plugin.name,
          kind: RuleImportIssueKind.invalidSearchUrl,
        ),
      );
    }
    final xpathMode = plugin.searchMode != 'api' && plugin.chapterMode != 'api';
    if (xpathMode &&
        (plugin.searchList.trim().isEmpty ||
            plugin.searchName.trim().isEmpty ||
            plugin.chapterRoads.trim().isEmpty ||
            plugin.chapterResult.trim().isEmpty)) {
      issues.add(
        RuleImportIssue(
          ruleName: plugin.name,
          kind: RuleImportIssueKind.missingSelectors,
        ),
      );
    }
    accepted.add(plugin);
  }
  return RuleImportValidation(accepted: accepted, issues: issues);
}
