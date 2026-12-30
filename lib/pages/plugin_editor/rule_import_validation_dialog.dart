import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/rule_import_validation.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B394 (#32): pre-import validation report. Returns
/// true when the user confirms importing the accepted
/// rules despite the listed issues; no issues means
/// no dialog at all.
Future<bool> confirmRuleImportValidation(
  BuildContext context,
  RuleImportValidation validation,
) async {
  if (validation.issues.isEmpty) return true;
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: ImmersivePalette.background,
    // B396 (#4): the sheet surface is pinned dark above,
    // so the content must wear the immersive theme too —
    // the captured app theme can be light, which leaked
    // dark ink / light controls onto the dark sheet.
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                S.t('导入校验'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                S.f('将导入 {} 条，跳过 {} 条。以下问题请确认：', [
                  validation.accepted.length,
                  validation.skippedCount,
                ]),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final issue in validation.issues)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                issue.blocksImport
                                    ? Icons.block_outlined
                                    : Icons.warning_amber_outlined,
                                size: 18,
                                color: issue.blocksImport
                                    ? theme.colorScheme.error
                                    : theme.colorScheme.tertiary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${issue.ruleName}：'
                                  '${issue.detail.isEmpty ? S.t(issue.messageKey) : S.f(issue.messageKey, [issue.detail])}',
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: Text(S.t('取消导入')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: validation.accepted.isEmpty
                          ? null
                          : () => Navigator.of(context).pop(true),
                      child: Text(
                        S.f('仍导入 {} 条', [validation.accepted.length]),
                      ),
                    ),
                  ),
                ],
              ),
            ],
              ),
            ),
          );
        },
      ),
    ),
  );
  return result ?? false;
}

/// Toast helper kept here so both import doors phrase
/// the summary the same way.
void showRuleImportSummary(
  BuildContext context, {
  required int imported,
  required int duplicates,
  required int failures,
}) {
  AnikumoDialog.showToast(
    context: context,
    message: S.f('已导入 {} 条规则，跳过重复 {} 条，失败 {} 条', [
      imported,
      duplicates,
      failures,
    ]),
  );
}
