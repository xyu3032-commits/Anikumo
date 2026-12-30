import 'package:flutter/material.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/social/birthday_reminders.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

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
    // B378: pushed from the home birthday card — immersive
    // shell like CharacterPage (B377); Builder hands
    // _buildGuarded a descendant context of the Theme.
    builder: (context) => Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(builder: _buildGuarded),
    ),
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
      backgroundColor: ImmersivePalette.background,
      appBar: AppBar(
        backgroundColor: ImmersivePalette.background,
        foregroundColor: ImmersivePalette.ink,
        title: Text(S.t('生日提醒')),
        actions: [
          IconButton(
            tooltip: S.t('刷新'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refreshing ? null : _refresh,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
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
            // B395 (#34): advance window + upcoming list;
            // entries without real birthday data are
            // counted and stated, never guessed.
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final days in const [0, 1, 3, 7])
                    ChoiceChip(
                      label: Text(
                        days == 0 ? S.t('只提醒当天') : S.f('提前 {} 天', [days]),
                      ),
                      selected: BirthdayReminderStore.advanceDays == days,
                      onSelected: (_) async {
                        await GStorage.putSetting(
                          SettingsKeys.birthdayAdvanceDays,
                          days,
                        );
                        if (mounted) setState(() {});
                      },
                    ),
                ],
              ),
            ),
            Builder(
              builder: (context) {
                final upcoming = upcomingBirthdays(
                  _entries,
                  DateTime.now(),
                  BirthdayReminderStore.advanceDays,
                );
                final missing = _entries.where((e) => !e.hasBirthday).length;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final u in upcoming)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.cake_outlined),
                          title: Text(u.entry.name),
                          subtitle: Text(
                            S.f('{}月{}日 · 还有 {} 天', [
                              u.entry.month,
                              u.entry.day,
                              u.daysUntil,
                            ]),
                          ),
                        ),
                      ),
                    if (missing > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          S.f('{} 位资料里没有生日数据，不会提醒', [missing]),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      ),
                  ],
                );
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
                Semantics(
                  label: entry.hasBirthday
                      ? S.f('{}，{}月{}日生日', [entry.name, entry.month, entry.day])
                      : S.f('{}，资料里没有生日数据', [entry.name]),
                  child: ListTile(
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
                ),
          ],
        ),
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
