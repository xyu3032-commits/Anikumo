import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/rule_auto_fix.dart';
import 'package:anikumo/services/plugin/rule_health_check.dart';

/// B385 (#34): auto-fix suggestions under a failed
/// rule card. Safe mechanical fixes get a one-tap
/// apply behind a confirm dialog that lists every
/// before -> after change; judgement-based problems
/// stay as advice text. Applying delegates to
/// [onApplyFix] (the health page saves through
/// PluginsController.updatePlugin and retests).
class RuleFixSection extends StatelessWidget {
  const RuleFixSection({
    super.key,
    required this.plugin,
    required this.status,
    required this.onApplyFix,
  });

  final Plugin plugin;
  final RuleHealthStatus status;

  /// Saves the fixed copy; true when it persisted.
  final Future<bool> Function(Plugin fixed) onApplyFix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final suggestions = ruleFixSuggestions(plugin);
    final advice = ruleFixAdviceKeys(status);
    if (suggestions.isEmpty && advice.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.t('自动修复建议'),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          if (suggestions.isEmpty)
            Text(
              S.t('没有可一键应用的安全修复，请按上面的建议手动处理。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          for (final suggestion in suggestions)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      S.t(suggestion.titleKey),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  FilledButton.tonal(
                    onPressed: () =>
                        unawaited(_confirmAndApply(context, suggestion)),
                    child: Text(S.t('一键应用')),
                  ),
                ],
              ),
            ),
          for (final line in advice)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '· ${S.t(line)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmAndApply(
    BuildContext context,
    RuleFixSuggestion suggestion,
  ) async {
    final confirmed = await AnikumoDialog.show<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t(suggestion.titleKey)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(S.f('将修改规则「{}」的以下字段：', [plugin.name])),
              const SizedBox(height: 8),
              for (final change in suggestion.changes) ...[
                Text(
                  S.t(change.fieldKey),
                  style: Theme.of(dialogContext).textTheme.labelLarge,
                ),
                Text(
                  change.before.isEmpty ? S.t('（空）') : change.before,
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
                Text(
                  '→ ${change.after}',
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
              ],
              Text(S.t('应用后会自动重新检测这条规则；不满意可在编辑规则里改回。')),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('应用修复')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final saved = await onApplyFix(suggestion.apply(plugin));
    if (!context.mounted) return;
    AnikumoDialog.showToast(
      message: saved ? S.t('修复已应用，正在重新检测') : S.t('修复保存失败，请重试'),
    );
  }
}
