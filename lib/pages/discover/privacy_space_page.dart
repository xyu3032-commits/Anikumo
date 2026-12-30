import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/services/collect/collect_groups.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B372 (#27): privacy space management. Hidden works
/// and collect groups stay out of lists until unlocked
/// with the space PIN, or device biometrics/PIN where
/// the platform offers it (stated honestly; desktop
/// falls back to the space PIN). Display-only hiding.
class PrivacySpacePage extends StatefulWidget {
  const PrivacySpacePage({super.key});

  @override
  State<PrivacySpacePage> createState() => _PrivacySpacePageState();
}

class _PrivacySpacePageState extends State<PrivacySpacePage> {
  final PrivacySpaceState _state = PrivacySpace.load();

  /// B375: film favorites load async from the engine;
  /// (mediaId, title) pairs for the hide switches.
  List<(String, String)> _filmFavorites = const [];

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final engine = await VideoEngineService.instance.engine();
        final favorites = await engine.favorites.list();
        if (!mounted) return;
        setState(() {
          _filmFavorites = [
            for (final f in favorites)
              if (f.mediaSnapshot.isNotEmpty)
                (
                  f.mediaId,
                  f.mediaSnapshot['title']?.toString() ??
                      f.mediaSnapshot['name']?.toString() ??
                      f.mediaId,
                ),
          ];
        });
      } catch (_) {}
    }();
  }

  Future<void> _save() async {
    // B376 (M6): _state is a snapshot from page entry;
    // verifyPin may have updated the attempt limiter in
    // storage since. Refresh those fields from storage
    // so saving hidden-set changes never resurrects a
    // stale fail count / lockout.
    final fresh = PrivacySpace.load();
    _state.pinFailCount = fresh.pinFailCount;
    _state.pinLockLevel = fresh.pinLockLevel;
    _state.pinLockUntilMs = fresh.pinLockUntilMs;
    await PrivacySpace.save(_state);
    if (mounted) setState(() {});
  }

  Future<String?> _askPin(String title) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: Builder(
          builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          obscureText: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: S.t('4-8 位数字 PIN')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(S.t('确定')),
          ),
        ],
          ),
        ),
      ),
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setPin() async {
    final pin = await _askPin(S.t('设置隐私空间 PIN'));
    if (pin == null) return;
    if (!isValidPrivacyPin(pin)) {
      _toast(S.t('PIN 需为 4-8 位数字'));
      return;
    }
    final again = await _askPin(S.t('再输入一次确认'));
    if (again != pin) {
      _toast(S.t('两次输入不一致'));
      return;
    }
    _state.pinSalt =
        '${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
    _state.pinHash = hashPrivacyPin(pin, _state.pinSalt);
    PrivacySpace.markUnlocked();
    await _save();
    _toast(S.t('PIN 已设置'));
  }

  Future<void> _unlock() async {
    if (await PrivacyGate.canAuthenticate()) {
      if (await PrivacyGate.authenticate()) {
        PrivacySpace.markUnlocked();
        if (mounted) setState(() {});
        return;
      }
    }
    final wait = PrivacySpace.pinLockRemainingSeconds();
    if (wait > 0) {
      _toast(S.f('PIN 输入错误次数过多，请 {} 秒后再试', [wait]));
      return;
    }
    final pin = await _askPin(S.t('输入 PIN 解锁'));
    if (pin == null) return;
    if (await PrivacySpace.verifyPin(pin)) {
      if (mounted) setState(() {});
    } else {
      final waitAfter = PrivacySpace.pinLockRemainingSeconds();
      _toast(
        waitAfter > 0
            ? S.f('PIN 输入错误次数过多，请 {} 秒后再试', [waitAfter])
            : S.t('PIN 不正确'),
      );
    }
  }

  /// Novel favorites + in-progress, deduped — a hidden
  /// in-progress-only book must be hideable too.
  List<({String title, String storageKey})> _novelWorks() {
    final seen = <String>{};
    return [
      for (final n in NovelLibraryStore.loadFavorites())
        if (seen.add(n.storageKey))
          (title: n.title, storageKey: n.storageKey),
      for (final e in NovelLibraryStore.loadProgressList())
        if (seen.add(e.item.storageKey))
          (title: e.item.title, storageKey: e.item.storageKey),
    ];
  }

  /// B387 (#13): while disguised and locked, the landing
  /// page itself wears the disguise name — opening the
  /// plain-looking entry must not announce 隐私空间.
  String get _pageTitle {
    if (PrivacySpace.disguiseEnabled && !PrivacySpace.unlocked) {
      final name = PrivacySpace.disguiseName;
      return name.isEmpty ? S.t('数据管理') : name;
    }
    return S.t('隐私空间');
  }

  /// B387 (#13): turning the disguise OFF reveals the
  /// entry, so it requires the space PIN (attempt-limited)
  /// unless the space is already unlocked or no PIN is
  /// set (nothing can be hidden yet then).
  Future<bool> _confirmUndisguise() async {
    if (!_state.hasPin || PrivacySpace.unlocked) return true;
    final wait = PrivacySpace.pinLockRemainingSeconds();
    if (wait > 0) {
      _toast(S.f('PIN 输入错误次数过多，请 {} 秒后再试', [wait]));
      return false;
    }
    final pin = await _askPin(S.t('输入 PIN 解锁'));
    if (pin == null) return false;
    if (await PrivacySpace.verifyPin(pin, unlock: false)) return true;
    final waitAfter = PrivacySpace.pinLockRemainingSeconds();
    _toast(
      waitAfter > 0
          ? S.f('PIN 输入错误次数过多，请 {} 秒后再试', [waitAfter])
          : S.t('PIN 不正确'),
    );
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // B375: no privacy entry at all in guest mode.
    if (PrivacyGate.guestMode) {
      return Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: Scaffold(
          backgroundColor: ImmersivePalette.background,
          appBar: AppBar(
            backgroundColor: ImmersivePalette.background,
            foregroundColor: ImmersivePalette.ink,
            title: Text(_pageTitle),
          ),
          body: Center(
            child: Text(
              PrivacySpace.disguiseEnabled
                  ? S.t('访客模式下此页面已隐藏')
                  : S.t('访客模式下隐私空间已隐藏'),
            ),
          ),
        ),
      );
    }
    final unlocked = PrivacySpace.unlocked;
    final groups = CollectGroupsState.load().groups;
    final collectibles = GStorage.collectibles.values.toList();
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(builder: (context) {
        final theme = Theme.of(context);
        return Scaffold(
          backgroundColor: ImmersivePalette.background,
          appBar: AppBar(
            backgroundColor: ImmersivePalette.background,
            foregroundColor: ImmersivePalette.ink,
            title: Text(_pageTitle),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Text(
                  // B387 (#13): disguised + locked shows only
                  // the plain caption, not the privacy brief.
                  PrivacySpace.disguiseEnabled && !unlocked
                      ? S.t('管理本机数据与显示选项')
                      : S.t('隐藏的作品与收藏夹不会出现在收藏、历史、继续观看、首页推荐、搜索建议、热力图、分组与导出里，智能分组也不会把隐藏标题发给 AI；解锁后恢复显示。只隐藏显示，不删数据。解锁可用设备指纹/面容/密码（平台支持时），否则用空间 PIN。PIN 连续输错 5 次会锁定一段时间，解锁后切到后台超时会自动重锁。'),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                // B383 (#18): disguise the My-page entry as a
                // plain settings item with a chosen name.
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(S.t('伪装入口')),
                  subtitle: Text(
                    S.t('「我的」页入口改成普通设置项的名字与图标，命令搜索里也不出现'),
                  ),
                  value: readSettingOrDefault(
                    SettingsKeys.privacyDisguiseEnabled,
                  ),
                  onChanged: (on) async {
                    // B387 (#13): undisguising needs the PIN.
                    if (!on && !await _confirmUndisguise()) {
                      if (mounted) setState(() {});
                      return;
                    }
                    await GStorage.putSetting(
                      SettingsKeys.privacyDisguiseEnabled,
                      on,
                    );
                    if (mounted) setState(() {});
                  },
                ),
                if (readSettingOrDefault(
                  SettingsKeys.privacyDisguiseEnabled,
                )) ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final preset in const ['数据管理', '存储空间', '缓存清理'])
                        ChoiceChip(
                          label: Text(S.t(preset)),
                          selected:
                              readSettingOrDefault(
                                SettingsKeys.privacyDisguiseName,
                              ) ==
                              preset,
                          onSelected: (_) async {
                            await GStorage.putSetting(
                              SettingsKeys.privacyDisguiseName,
                              preset,
                            );
                            if (mounted) setState(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: TextEditingController(
                      text: readSettingOrDefault(
                        SettingsKeys.privacyDisguiseName,
                      ),
                    ),
                    maxLength: 12,
                    decoration: InputDecoration(
                      labelText: S.t('自定义伪装名（留空用「数据管理」）'),
                    ),
                    onSubmitted: (value) async {
                      await GStorage.putSetting(
                        SettingsKeys.privacyDisguiseName,
                        value.trim(),
                      );
                      if (mounted) setState(() {});
                    },
                  ),
                ],
                const SizedBox(height: 8),
                if (!_state.hasPin)
                  FilledButton(
                    onPressed: _setPin,
                    child: Text(S.t('设置 PIN 后开始隐藏')),
                  )
                else if (!unlocked)
                  FilledButton(
                    onPressed: _unlock,
                    child: Text(S.t('解锁隐私空间')),
                  )
                else ...[
                  Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _setPin,
                        child: Text(S.t('修改 PIN')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          PrivacySpace.lock();
                          setState(() {});
                        },
                        child: Text(S.t('立即锁定')),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 20),
                  Text(S.t('隐藏收藏夹'), style: theme.textTheme.titleMedium),
                  if (groups.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(S.t('还没有收藏夹分组。'),
                          style: theme.textTheme.bodyMedium),
                    ),
                  for (final group in groups)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(group.name),
                      value: _state.hiddenGroupIds.contains(group.id),
                      onChanged: (on) {
                        on
                            ? _state.hiddenGroupIds.add(group.id)
                            : _state.hiddenGroupIds.remove(group.id);
                        _save();
                      },
                    ),
                  const SizedBox(height: 20),
                  Text(S.t('隐藏作品（动漫收藏）'),
                      style: theme.textTheme.titleMedium),
                  for (final c in collectibles)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        c.bangumiItem.nameCn.isNotEmpty
                            ? c.bangumiItem.nameCn
                            : c.bangumiItem.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      value: _state.hiddenKeys
                          .contains('anime:${c.bangumiItem.id}'),
                      onChanged: (on) {
                        final key = 'anime:${c.bangumiItem.id}';
                        on
                            ? _state.hiddenKeys.add(key)
                            : _state.hiddenKeys.remove(key);
                        _save();
                      },
                    ),
                  const SizedBox(height: 20),
                  Text(S.t('隐藏作品（影视收藏）'),
                      style: theme.textTheme.titleMedium),
                  if (_filmFavorites.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(S.t('还没有影视收藏。'),
                          style: theme.textTheme.bodyMedium),
                    ),
                  for (final (mediaId, title) in _filmFavorites)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      value: _state.hiddenKeys.contains('film:$mediaId'),
                      onChanged: (on) {
                        final key = 'film:$mediaId';
                        on
                            ? _state.hiddenKeys.add(key)
                            : _state.hiddenKeys.remove(key);
                        _save();
                      },
                    ),
                  const SizedBox(height: 20),
                  Text(S.t('隐藏作品（漫画收藏）'),
                      style: theme.textTheme.titleMedium),
                  for (final f in MangaLibraryStore.loadFavorites())
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(f.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      value: _state.hiddenKeys.contains('manga:${f.key}'),
                      onChanged: (on) {
                        final key = 'manga:${f.key}';
                        on
                            ? _state.hiddenKeys.add(key)
                            : _state.hiddenKeys.remove(key);
                        _save();
                      },
                    ),
                  const SizedBox(height: 20),
                  Text(S.t('隐藏作品（小说收藏与在读）'),
                      style: theme.textTheme.titleMedium),
                  for (final n in _novelWorks())
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(n.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      value:
                          _state.hiddenKeys.contains('novel:${n.storageKey}'),
                      onChanged: (on) {
                        final key = 'novel:${n.storageKey}';
                        on
                            ? _state.hiddenKeys.add(key)
                            : _state.hiddenKeys.remove(key);
                        _save();
                      },
                    ),
                ],
              ],
            ),
          ),
        );
      }),
    );
  }
}
