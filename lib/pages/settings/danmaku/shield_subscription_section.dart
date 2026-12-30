import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/content_section.dart';
import 'package:anikumo/services/danmaku/shield_word_subscription.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/utils/user_url_guard.dart';

/// B325 #12: manage user-pasted shield word list subscriptions.
/// No preset sources are offered; the user supplies every URL.
class ShieldSubscriptionSection extends StatefulWidget {
  const ShieldSubscriptionSection({super.key});

  @override
  State<ShieldSubscriptionSection> createState() =>
      _ShieldSubscriptionSectionState();
}

class _ShieldSubscriptionSectionState extends State<ShieldSubscriptionSection> {
  final _urlController = TextEditingController();
  final _store = ShieldWordSubscriptions.instance;
  final Set<String> _refreshing = {};

  @override
  void initState() {
    super.initState();
    _store.revision.addListener(_onChanged);
  }

  @override
  void dispose() {
    _store.revision.removeListener(_onChanged);
    _urlController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    // B389: name the credential case explicitly; the
    // store refuses user:pass@ URLs (see add()).
    if ((Uri.tryParse(url)?.userInfo ?? '').isNotEmpty) {
      AnikumoDialog.showToast(message: S.t('地址不能包含账号密码，请去掉 @ 前的部分'));
      return;
    }
    final added = await _store.add(url);
    if (!mounted) return;
    if (!added) {
      AnikumoDialog.showToast(message: S.t('地址无效或已订阅'));
      return;
    }
    _urlController.clear();
    // B396 (#10): refresh the normalized address the
    // store actually saved, not the raw typing.
    await _refresh(normalizeUserHttpUrl(url) ?? url);
  }

  Future<void> _refresh(String url) async {
    setState(() => _refreshing.add(url));
    final ok = await _store.refresh(url);
    if (!mounted) return;
    setState(() => _refreshing.remove(url));
    AnikumoDialog.showToast(message: ok ? S.t('词库已更新') : S.t('更新失败，已保留旧词库'));
  }

  String _statusText(ShieldWordSubscription sub) {
    if (sub.lastError.isNotEmpty) {
      return S.f('上次更新失败：{}', [sub.lastError]);
    }
    if (sub.lastUpdatedMs == 0) return S.t('尚未更新');
    final time = DateTime.fromMillisecondsSinceEpoch(sub.lastUpdatedMs);
    final stamp =
        '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    return S.f('{} 个词 · 更新于 {}', [sub.words.length, stamp]);
  }

  @override
  Widget build(BuildContext context) {
    final subs = _store.subscriptions;
    final theme = Theme.of(context);
    return ContentSection(
      title: S.t('屏蔽词库订阅'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.t(
              '粘贴你自己的词库地址（每行一词或 JSON 数组），订阅的词会合并进屏蔽过滤。词库里也可以用 /正则/ 格式，写错的正则会被跳过。地址不能带账号密码。应用不内置任何订阅源。',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _urlController,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: 'https://…',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              suffixIcon: IconButton(
                tooltip: S.t('添加订阅'),
                onPressed: _add,
                icon: const Icon(AnikumoIcons.add_rounded),
              ),
            ),
            onSubmitted: (_) => _add(),
          ),
          for (final sub in subs)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                sub.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(_statusText(sub)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: S.t('立即更新'),
                    icon: _refreshing.contains(sub.url)
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(AnikumoIcons.refresh_rounded, size: 20),
                    onPressed: _refreshing.contains(sub.url)
                        ? null
                        : () => _refresh(sub.url),
                  ),
                  Switch(
                    value: sub.enabled,
                    onChanged: (v) => _store.setEnabled(sub.url, v),
                  ),
                  IconButton(
                    tooltip: S.t('删除订阅'),
                    icon: const Icon(AnikumoIcons.close_rounded, size: 20),
                    onPressed: () => _store.remove(sub.url),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
