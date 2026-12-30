import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/utils/error_message.dart';
import 'package:anikumo/services/platform/app_exit.dart';
import 'package:anikumo/services/profile/app_profiles.dart';
import 'package:anikumo/pages/profile/profile_copy_sheet.dart';
import 'package:anikumo/services/profile/family_sync.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/ui/wide_layout.dart';

/// Batch 306 (#15): local profile switcher.
///
/// Each profile owns its Hive boxes (favorites, history,
/// follows, reading progress, settings); the default
/// profile keeps the legacy box names so existing data
/// is untouched. Switching writes the registry and
/// restarts the app — boxes already open in this
/// process keep serving the old profile until then, so
/// there is no half-switched state.
class ProfilesPage extends StatefulWidget {
  const ProfilesPage({super.key});

  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage> {
  static const _colors = [
    0xFFDCBFA0,
    0xFF8FB8DE,
    0xFFA8D8A8,
    0xFFF2B8C6,
    0xFFC3B2E8,
    0xFFF5C97B,
  ];

  AppProfile? _selected;

  Future<void> _create() async {
    final controller = TextEditingController();
    var color = _colors.first;
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text(S.t('新建档案')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  decoration: InputDecoration(hintText: S.t('档案名称')),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  children: [
                    for (final value in _colors)
                      Semantics(
                        button: true,
                        selected: color == value,
                        label: S.t('档案颜色'),
                        child: InkWell(
                          onTap: () => setDialogState(() => color = value),
                          customBorder: const CircleBorder(),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: Color(value),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: color == value
                                    ? Colors.white
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(S.t('取消')),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.of(dialogContext).pop(controller.text.trim()),
                child: Text(S.t('创建')),
              ),
            ],
          ),
        ),
      ),
    );
    if (name == null || name.isEmpty) return;
    await AppProfiles.create(name, color);
    if (mounted) setState(() {});
  }

  Future<void> _switchTo(AppProfile profile) async {
    if (profile.id == AppProfiles.activeId) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: Text(S.f('切换到「{}」？', [profile.name])),
          content: Text(S.t('收藏、历史、追番、阅读进度和设置都会换成这个档案的。切换需要重启应用，现在重启吗？')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(S.t('切换并重启')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    await AppProfiles.switchTo(profile.id);
    await AppExit.quit();
  }

  Future<void> _delete(AppProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: Text(S.f('删除档案「{}」？', [profile.name])),
          content: Text(S.t('这个档案的收藏、历史和设置会被删除，无法恢复。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(S.t('删除')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    await AppProfiles.delete(profile.id);
    if (mounted) {
      setState(() {
        if (_selected?.id == profile.id) _selected = null;
      });
    }
  }

  Widget _profileTile(AppProfile profile) {
    final active = profile.id == AppProfiles.activeId;
    return ListTile(
      minTileHeight: 56,
      leading: CircleAvatar(
        backgroundColor: Color(profile.colorValue),
        child: Text(
          profile.name.isEmpty ? '?' : profile.name.characters.first,
          style: const TextStyle(color: Color(0xFF211A13)),
        ),
      ),
      title: Text(profile.name),
      subtitle: Text(
        active
            ? S.t('当前档案')
            : profile.isDefault
            ? S.t('原有数据都在这个档案')
            : S.t('独立收藏与设置'),
      ),
      trailing: active
          ? const Icon(Icons.check_circle_rounded)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => unawaited(_switchTo(profile)),
                  child: Text(S.t('切换')),
                ),
                if (!profile.isDefault)
                  IconButton(
                    tooltip: S.t('删除档案'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => unawaited(_delete(profile)),
                  ),
              ],
            ),
      onTap: () => setState(() => _selected = profile),
    );
  }

  Widget _detailPane() {
    final profile = _selected ?? AppProfiles.active;
    // B378: read the theme from a descendant of the
    // immersive Theme below, not the State context above
    // it (which still carries the light app theme).
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 36,
                backgroundColor: Color(profile.colorValue),
                child: Text(
                  profile.name.isEmpty ? '?' : profile.name.characters.first,
                  style: const TextStyle(
                    color: Color(0xFF211A13),
                    fontSize: 28,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(profile.name, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                profile.id == AppProfiles.activeId
                    ? S.t('当前正在使用这个档案。')
                    : S.t('切换后收藏、历史、追番、阅读进度和设置都会换成这个档案的，需要重启应用生效。'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (profile.id != AppProfiles.activeId) ...[
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => unawaited(_switchTo(profile)),
                  child: Text(S.t('切换并重启')),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// Batch 312 (#15): family sharing — designate a main
  /// profile and optionally mirror its collectibles
  /// read-only in this profile.
  Widget _familySection() {
    final mainId = FamilySync.mainProfileId;
    // B378: inner Builder context (immersive descendant),
    // not the guarded-build context above the Theme.
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                S.t('家庭共享'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                S.t(
                  '每个档案的同步账号与远端目录互相独立，不会互相覆盖。'
                  '把一个档案设为家庭主档案后，其他档案可以只读镜像它的收藏（拉取不回写）。',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final profile in AppProfiles.profiles)
                    ChoiceChip(
                      label: Text(profile.name),
                      selected: mainId == profile.id,
                      onSelected: (selected) async {
                        await FamilySync.setMainProfile(
                          selected ? profile.id : '',
                        );
                        if (mounted) setState(() {});
                      },
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(S.t('镜像主档案收藏（只读）')),
                value: FamilySync.mirrorEnabled,
                onChanged: (value) async {
                  await FamilySync.setMirrorEnabled(value);
                  if (mounted) setState(() {});
                },
              ),
              if (FamilySync.mirroring)
                FilledButton.tonal(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const _FamilyMirrorPage(),
                    ),
                  ),
                  child: Text(S.t('查看主档案收藏')),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('档案切换'), builder: _buildGuarded);

  Widget _buildGuarded(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: SysAppBar(
          title: Text(S.t('档案切换')),
          backgroundColor: ImmersivePalette.background,
          actions: [
            IconButton(
              tooltip: S.t('新建档案'),
              icon: const Icon(Icons.person_add_alt_rounded),
              onPressed: () => unawaited(_create()),
            ),
          ],
        ),
        body: AdaptiveTwoPane(
          list: ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                // B378: inner context so the caption takes
                // the immersive muted colour, not light-theme
                // onSurfaceVariant on the dark background.
                child: Builder(
                  builder: (context) => Text(
                    S.t('家人共用一台设备时，每人一个档案，收藏、历史和设置互不干扰。'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              for (final profile in AppProfiles.profiles) _profileTile(profile),
              // B392 (#16): copy data between profiles.
              if (AppProfiles.profiles.length > 1)
                ListTile(
                  leading: const Icon(Icons.copy_all_rounded),
                  title: Text(S.t('档案数据复制')),
                  subtitle: Text(S.t('把收藏、历史等复制到另一个档案，不删除源数据')),
                  onTap: () => unawaited(showProfileCopySheet(context)),
                ),
              const Divider(height: 32),
              _familySection(),
            ],
          ),
          detail: _detailPane(),
        ),
      ),
    );
  }
}

/// Batch 312 (#15): read-only mirror list.
class _FamilyMirrorPage extends StatefulWidget {
  const _FamilyMirrorPage();

  @override
  State<_FamilyMirrorPage> createState() => _FamilyMirrorPageState();
}

class _FamilyMirrorPageState extends State<_FamilyMirrorPage> {
  // B347: cached future (was recreated in build, refetching
  // on every rebuild) + error state with retry (a failure
  // used to render as "主档案暂无收藏").
  late Future<List<CollectedBangumi>> _future = FamilySync.mirrorCollectibles();

  void _retry() => setState(() => _future = FamilySync.mirrorCollectibles());

  @override
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('主档案收藏（只读）'), builder: _buildGuarded);

  Widget _buildGuarded(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: SysAppBar(
          title: Text(S.t('主档案收藏（只读）')),
          backgroundColor: ImmersivePalette.background,
        ),
        body: FutureBuilder(
          future: _future,
          builder: (context, snapshot) {
            final items = snapshot.data ?? const [];
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        friendlyError(snapshot.error!),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonal(
                      onPressed: _retry,
                      child: Text(S.t('重试')),
                    ),
                  ],
                ),
              );
            }
            if (items.isEmpty) {
              return Center(child: Text(S.t('主档案暂无收藏')));
            }
            return ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, index) {
                final work = items[index].bangumiItem;
                final title = work.nameCn.isNotEmpty ? work.nameCn : work.name;
                return ListTile(
                  title: Text(title),
                  subtitle: work.ratingScore > 0
                      ? Text('★ ${work.ratingScore.toStringAsFixed(1)}')
                      : null,
                );
              },
            );
          },
        ),
      ),
    );
  }
}
