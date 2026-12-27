import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/stats/weekly_digest.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B355 (#25): AI 观影周报 — the weekly digest card,
/// its push toggle and manual regeneration. AI text is
/// labelled; the local fallback is labelled too.
class WeeklyDigestPage extends StatefulWidget {
  const WeeklyDigestPage({super.key});

  @override
  State<WeeklyDigestPage> createState() => _WeeklyDigestPageState();
}

class _WeeklyDigestPageState extends State<WeeklyDigestPage> {
  WeeklyDigest? _digest;
  bool _busy = false;
  String _preview = '';
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _digest = WeeklyDigestService.loadStored();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _regenerate() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _preview = '';
    });
    _cancelToken = CancelToken();
    try {
      final digest = await WeeklyDigestService.generate(
        cancelToken: _cancelToken,
        onPreview: (preview) {
          if (mounted) setState(() => _preview = preview);
        },
      );
      if (mounted) setState(() => _digest = digest);
    } on AiAssistantException catch (e) {
      if (e.kind != AiAssistantErrorKind.cancelled && mounted) {
        AnikumoDialog.showToast(message: S.t('生成失败，请稍后重试'));
      }
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('生成失败，请稍后重试'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('AI 观影周报'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    final digest = _digest;
    final input = WeeklyDigestService.gatherInput();
    return Scaffold(
      appBar: AppBar(title: Text(S.t('AI 观影周报'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            title: Text(S.t('每周推送周报')),
            subtitle: Text(S.t('新的一周首次打开应用时生成并发本地通知')),
            value: WeeklyDigestService.enabled,
            onChanged: (value) async {
              if (value) {
                await UpdateNotificationService.requestPermission();
              }
              await GStorage.putSetting(
                SettingsKeys.weeklyDigestEnabled,
                value,
              );
              if (mounted) setState(() {});
            },
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    S.f('本周看了 {} 集 · {} 分钟 · 活跃 {} 天', [
                      input.episodes,
                      input.minutes,
                      input.activeDays,
                    ]),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_busy && _preview.isNotEmpty)
                    Text(_preview)
                  else if (digest == null)
                    Text(S.t('还没有生成过周报，点下面生成本周的。'))
                  else
                    Text(digest.text),
                  if (digest != null && !_busy) ...[
                    const SizedBox(height: 12),
                    Text(
                      digest.aiGenerated
                          ? S.t('由 AI 依据你的真实记录生成')
                          : digest.insufficient
                          ? S.t('本周数据不足，未调用 AI')
                          : S.t('AI 不可用，已用本地整理（非 AI）'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy ? null : _regenerate,
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome_rounded),
                  label: Text(_busy ? S.t('生成中…') : S.t('生成本周周报')),
                ),
              ),
              if (_busy)
                TextButton(
                  onPressed: () => _cancelToken?.cancel(),
                  child: Text(S.t('取消')),
                ),
              if (digest != null && !_busy)
                IconButton(
                  tooltip: S.t('复制'),
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: digest.text));
                    AnikumoDialog.showToast(message: S.t('已复制'));
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}
