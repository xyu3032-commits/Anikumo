import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/rule_source_updates.dart';

/// Batch 287 (#8): the "a rule has a new version"
/// prompt — the anime counterpart of the manga source
/// prompt (batch 190), same shape and rhythm: runs when
/// the rule management page opens (and on demand from
/// its 检查更新 button), asks once when the configured
/// repository offers newer versions, 更新 applies them
/// through the controller, 稍后 leaves everything as-is
/// (the prompt returns on the next visit). Without a
/// configured repository the check has no signal and
/// stays silent. A fresh check is debounced for a
/// minute against rapid page hopping; the cached
/// verdict still drives the prompt on every visit.
class RuleUpdatePrompt {
  RuleUpdatePrompt._();

  static bool _showing = false;
  static bool _checking = false;
  static DateTime? _lastCheckAt;
  static List<RuleSourceUpdate> _cached = const [];

  static Future<void> run(
    BuildContext context, {
    required PluginsController controller,
    bool force = false,
  }) async {
    if (_showing || _checking) return;
    final stale = _lastCheckAt == null ||
        DateTime.now().difference(_lastCheckAt!) >
            const Duration(minutes: 1);
    if (force || stale) {
      _checking = true;
      try {
        _cached = await RuleSourceUpdates.check(
          installed: controller.pluginList.toList(),
        );
        _lastCheckAt = DateTime.now();
      } catch (_) {
        // A failed check stays silent.
      } finally {
        _checking = false;
      }
    }
    if (!context.mounted) return;
    if (_cached.isEmpty) {
      if (force) {
        AnikumoDialog.showToast(message: S.t('所有规则都是最新版'));
      }
      return;
    }
    _showing = true;
    try {
      final updates = _cached;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(S.t('规则源有新版本')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final update in updates)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${update.name}：'
                    '${update.installedVersion} → '
                    '${update.latestVersion}',
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(S.t('稍后')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(S.t('更新')),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      AnikumoDialog.showToast(message: S.f('正在更新 {} 个源…', [updates.length]));
      final result = await RuleSourceUpdates.apply(
        controller: controller,
        updates: updates,
      );
      // Whatever was attempted is re-evaluated by the
      // next fresh check, not by this cached verdict.
      _cached = const [];
      _lastCheckAt = null;
      if (!context.mounted) return;
      AnikumoDialog.showToast(
        message: result.failed == 0
            ? S.f('已更新 {} 个源', [result.updated])
            : S.f('已更新 {} 个，{} 个更新失败', [result.updated, result.failed]),
      );
    } finally {
      _showing = false;
    }
  }
}
