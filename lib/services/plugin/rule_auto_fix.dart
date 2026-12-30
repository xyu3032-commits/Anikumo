import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/services/plugin/rule_health_check.dart';

/// B385 (#34): auto-fix suggestions for failed rules.
///
/// Detection is pure and conservative: only mechanical,
/// reversible URL hygiene fixes are offered as one-tap
/// applies (trim stray whitespace, add a missing https
/// scheme, upgrade http to https, drop the base URL's
/// trailing slash, fill an empty referer from the base
/// URL). Anything judgement-based (site moved, parser
/// broken, slow network) stays advice-only text.
///
/// There is no per-rule timeout field in the rule
/// schema, so "raise the timeout" cannot be applied to
/// a rule; timeout failures get advice instead of a
/// fake fix. Applying goes through the existing save
/// path (PluginsController.updatePlugin) after a
/// confirm dialog showing before -> after; the input
/// plugin is never mutated.
enum RuleFixKind {
  trimWhitespace,
  addHttpsScheme,
  upgradeHttp,
  trimTrailingSlash,
  fillReferer,
}

/// One field change inside a suggestion, for the
/// confirm dialog. [fieldKey] is a Chinese label key
/// for S.t.
class RuleFixChange {
  const RuleFixChange({
    required this.fieldKey,
    required this.before,
    required this.after,
  });

  final String fieldKey;
  final String before;
  final String after;
}

class RuleFixSuggestion {
  const RuleFixSuggestion({
    required this.kind,
    required this.titleKey,
    required this.changes,
    required this.apply,
  });

  final RuleFixKind kind;

  /// Chinese title key for S.t.
  final String titleKey;
  final List<RuleFixChange> changes;

  /// Returns a fixed copy; the original is untouched.
  final Plugin Function(Plugin plugin) apply;
}

Plugin _copy(Plugin plugin) => Plugin.fromJson(plugin.toJson());

/// URL-ish fields a fix may touch, with label keys.
typedef _Field = ({
  String labelKey,
  String Function(Plugin) read,
  void Function(Plugin, String) write,
});

final List<_Field> _urlFields = [
  (labelKey: '站点地址', read: (p) => p.baseUrl, write: (p, v) => p.baseUrl = v),
  (
    labelKey: '搜索地址',
    read: (p) => p.searchURL,
    write: (p, v) => p.searchURL = v,
  ),
  (labelKey: 'Referer', read: (p) => p.referer, write: (p, v) => p.referer = v),
];

bool _hasScheme(String value) =>
    value.startsWith('http://') || value.startsWith('https://');

/// A value that looks like a bare host/path missing its
/// scheme. Relative paths, placeholders and empty
/// values are left alone. Pure.
bool _missingScheme(String value) {
  final v = value.trim();
  if (v.isEmpty || _hasScheme(v)) return false;
  if (v.startsWith('/') || v.startsWith('@') || v.contains(' ')) {
    return false;
  }
  // Must look like a host: a dot before any path/query.
  final hostPart = v.split(RegExp(r'[/?#]')).first;
  return hostPart.contains('.');
}

/// Builds one suggestion from per-field transforms;
/// null when no field actually changes.
RuleFixSuggestion? _suggest(
  Plugin plugin,
  RuleFixKind kind,
  String titleKey,
  String? Function(_Field field, String value) transform,
) {
  final changes = <RuleFixChange>[];
  final writes = <(_Field, String)>[];
  for (final field in _urlFields) {
    final before = field.read(plugin);
    final after = transform(field, before);
    if (after == null || after == before) continue;
    changes.add(
      RuleFixChange(fieldKey: field.labelKey, before: before, after: after),
    );
    writes.add((field, after));
  }
  if (changes.isEmpty) return null;
  return RuleFixSuggestion(
    kind: kind,
    titleKey: titleKey,
    changes: changes,
    apply: (original) {
      final fixed = _copy(original);
      for (final (field, value) in writes) {
        field.write(fixed, value);
      }
      return fixed;
    },
  );
}

/// All safe one-tap fixes that apply to [plugin], in a
/// stable order. Pure; call only for failed rules (the
/// health page gates on that).
List<RuleFixSuggestion> ruleFixSuggestions(Plugin plugin) {
  final suggestions = <RuleFixSuggestion?>[
    _suggest(
      plugin,
      RuleFixKind.trimWhitespace,
      '去掉地址首尾空格',
      (_, value) => value.trim() == value ? null : value.trim(),
    ),
    _suggest(
      plugin,
      RuleFixKind.addHttpsScheme,
      '给地址补上 https://',
      (_, value) => _missingScheme(value) ? 'https://${value.trim()}' : null,
    ),
    _suggest(
      plugin,
      RuleFixKind.upgradeHttp,
      '把 http 升级为 https',
      (_, value) => value.trim().startsWith('http://')
          ? 'https://${value.trim().substring('http://'.length)}'
          : null,
    ),
    _suggest(plugin, RuleFixKind.trimTrailingSlash, '去掉站点地址末尾斜杠', (
      field,
      value,
    ) {
      if (field.labelKey != '站点地址') return null;
      final v = value.trim();
      if (!_hasScheme(v) || !v.endsWith('/')) return null;
      final stripped = v.replaceAll(RegExp(r'/+$'), '');
      // Never strip down to a bare scheme.
      return _hasScheme(stripped) && stripped.contains('.') ? stripped : null;
    }),
    _suggest(plugin, RuleFixKind.fillReferer, '用站点地址补上 Referer', (
      field,
      value,
    ) {
      if (field.labelKey != 'Referer' || value.trim().isNotEmpty) {
        return null;
      }
      final base = plugin.baseUrl.trim();
      return _hasScheme(base) ? base : null;
    }),
  ];
  return [for (final s in suggestions) ?s];
}

/// Advice-only lines (Chinese keys for S.t) for a
/// failure that no safe mechanical fix covers. Pure.
List<String> ruleFixAdviceKeys(RuleHealthStatus status) => switch (status) {
  RuleHealthStatus.ok => const [],
  RuleHealthStatus.timeout => const [
    '规则没有单独的超时设置，无法一键调大；可检查网络或代理后重测。',
    '若站点长期超时，多半是地址失效，可编辑规则更换镜像地址。',
  ],
  RuleHealthStatus.error => const ['站点可能改版或拦截了请求：可重新导入新版规则，或编辑解析规则。'],
};
