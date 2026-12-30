import 'package:flutter/material.dart';
import 'package:anikumo/bean/card/rule_card.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/plugin_editor/rule_fix_section.dart';
import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/rule_health_check.dart';

/// Batch 321 (#3): shared probe store so results persist
/// between the rule list page and this health page.
final RuleHealthStore ruleHealthStore = RuleHealthStore();

class RuleHealthCountChip extends StatelessWidget {
  const RuleHealthCountChip({
    required this.label,
    required this.background,
    required this.foreground,
  });
  final String label;
  final Color background;
  final Color foreground;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: foreground,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class RuleHealthCard extends StatelessWidget {
  const RuleHealthCard({
    super.key,
    required this.plugin,
    required this.result,
    required this.running,
    required this.onEdit,
    this.onApplyFix,
  });
  final Plugin plugin;
  final RuleHealthResult? result;
  final bool running;
  final VoidCallback onEdit;

  /// B385 (#34): saves an auto-fixed copy; null hides
  /// the one-tap fixes (advice still shows).
  final Future<bool> Function(Plugin fixed)? onApplyFix;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final value = result;
    final failed = value?.isFailed ?? false;
    final status = value?.status;
    final statusColor = switch (status) {
      RuleHealthStatus.ok => colors.tertiary,
      RuleHealthStatus.timeout || RuleHealthStatus.error => colors.error,
      null => colors.onSurfaceVariant,
    };
    final statusIcon = switch (status) {
      RuleHealthStatus.ok => AnikumoIcons.check_circle_rounded,
      RuleHealthStatus.timeout => AnikumoIcons.timer_rounded,
      RuleHealthStatus.error => AnikumoIcons.error_outline_rounded,
      null => AnikumoIcons.radio_button_unchecked,
    };
    final statusLabel = value == null
        ? (running ? S.t('检测中…') : S.t('未检测'))
        : S.t(ruleHealthStatusLabelKey(value.status));
    final host = Uri.tryParse(plugin.baseUrl)?.host ?? plugin.baseUrl;
    final suggestion = failed
        ? (value!.status == RuleHealthStatus.timeout && host.isNotEmpty
              ? S.f('规则站点响应超时：可检查网络或代理、稍后重测；也可编辑规则，把站点地址（{}）换成可访问的镜像。', [
                  plugin.baseUrl.trim(),
                ])
              : S.t(ruleHealthSuggestionKey(value!.status)))
        : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: failed
            ? colors.errorContainer.withValues(alpha: 0.55)
            : colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: failed ? colors.error : Colors.transparent,
            width: failed ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onEdit,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(statusIcon, color: statusColor, size: 26),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            plugin.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: failed ? colors.onErrorContainer : null,
                            ),
                          ),
                          if (host.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              host,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: failed
                                    ? colors.onErrorContainer
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: failed
                                      ? colors.error
                                      : colors.tertiaryContainer,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  statusLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: failed
                                        ? colors.onError
                                        : colors.onTertiaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (value != null && !value.isFailed)
                                Text(
                                  '${value.latencyMs} ms',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: S.t('编辑规则'),
                      onPressed: onEdit,
                      icon: const Icon(AnikumoIcons.edit_outlined),
                    ),
                  ],
                ),
                if (failed) ...[
                  const SizedBox(height: 10),
                  if (value!.detail.isNotEmpty) ...[
                    Text(
                      value!.detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          AnikumoIcons.warning_amber_rounded,
                          size: 18,
                          color: colors.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${S.t('修复建议')}：$suggestion',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onApplyFix case final applyFix?)
                    RuleFixSection(
                      plugin: plugin,
                      status: value.status,
                      onApplyFix: applyFix,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Batch 321 (#3): red 失效 tag shown on rule cards in the
/// rule list whenever the latest health probe failed.
class RuleHealthBadge extends StatelessWidget {
  const RuleHealthBadge({super.key, required this.pluginName});
  final String pluginName;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ruleHealthStore,
    builder: (context, _) {
      final result = ruleHealthStore.resultFor(pluginName);
      if (result == null || !result.isFailed) {
        return const SizedBox.shrink();
      }
      final colors = Theme.of(context).colorScheme;
      return RuleTag(
        label: '${S.t('失效')} · ${S.t(ruleHealthStatusLabelKey(result.status))}',
        background: colors.errorContainer,
        foreground: colors.onErrorContainer,
      );
    },
  );
}
