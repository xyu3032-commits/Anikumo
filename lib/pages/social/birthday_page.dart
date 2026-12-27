import 'package:flutter/material.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/social/birthday_reminders.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B355 (#27): 角色/声优生日 — followed characters and
/// persons with their cached birthdays. Missing data
/// is stated per person, never guessed.
class BirthdayPage extends StatefulWidget {
  const BirthdayPage({super.key});

  @override
  State<BirthdayPage> createState() => _BirthdayPageState();
}

class _BirthdayPageState extends State<BirthdayPage> {
  List<BirthdayEntry> _entries = const [];
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _entries = BirthdayReminderStore.cache();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_refreshing || PrivacyGate.guestMode) return;
    setState(() => _refreshing = true);
    await BirthdayReminderStore.checkAndNotify();
    if (mounted) {
      setState(() {
        _entries = BirthdayReminderStore.cache();
        _refreshing = false;
      });
    }
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('生日提醒'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    final today = birthdaysOn(_entries, DateTime.now());
    final sorted = [..._entries]
      ..sort((a, b) {
        if (a.hasBirthday != b.hasBirthday) return a.hasBirthday ? -1 : 1;
        final byMonth = a.month.compareTo(b.month);
        return byMonth != 0 ? byMonth : a.day.compareTo(b.day);
      });
    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('生日提醒')),
        actions: [
          IconButton(
            tooltip: S.t('刷新'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refreshing ? null : _refresh,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            title: Text(S.t('生日当天提醒')),
            subtitle: Text(S.t('首页卡片加一条本地通知')),
            value: BirthdayReminderStore.enabled,
            onChanged: (value) async {
              if (value) {
                await UpdateNotificationService.requestPermission();
              }
              await GStorage.putSetting(
                SettingsKeys.birthdayReminderEnabled,
                value,
              );
              if (mounted) setState(() {});
            },
          ),
          if (today.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.cake_rounded),
                title: Text(S.t('今天是生日')),
                subtitle: Text(today.map((e) => e.name).join('、')),
              ),
            ),
          const SizedBox(height: 8),
          if (sorted.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 32),
              child: Text(
                S.t('还没有收藏角色或关注声优。在角色页点「收藏角色」，或在声优页点「关注」，生日就会出现在这里。'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            )
          else
            for (final entry in sorted)
              ListTile(
                leading: ClipOval(
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: entry.image.isEmpty
                        ? const Icon(Icons.person_outline_rounded)
                        : NetworkImgLayer(
                            src: entry.image,
                            width: 40,
                            height: 40,
                          ),
                  ),
                ),
                title: Text(entry.name),
                subtitle: Text(
                  entry.hasBirthday
                      ? S.f('{}月{}日 · {}', [
                          entry.month,
                          entry.day,
                          entry.kind == 'character'
                              ? S.t('角色')
                              : S.t('声优/制作人员'),
                        ])
                      : S.t('资料里没有生日数据'),
                ),
                trailing: entry.isOn(DateTime.now())
                    ? const Icon(Icons.cake_rounded)
                    : null,
              ),
        ],
      ),
    );
  }
}

/// Home card: shows only on a birthday, hides whole
/// otherwise (empty-section rule).
class BirthdayHomeCard extends StatelessWidget {
  const BirthdayHomeCard({super.key});

  @override
  Widget build(BuildContext context) {
    // B376 (H1): followed birthdays are personal.
    if (PrivacyGate.guestMode) return const SizedBox.shrink();
    final today = BirthdayReminderStore.todayFromCache();
    if (today.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
      child: Card(
        child: ListTile(
          leading: const Icon(Icons.cake_rounded),
          title: Text(
            S.t('今天是生日'),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(today.map((e) => e.name).join('、')),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const BirthdayPage())),
        ),
      ),
    );
  }
}
