import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/manga/manga_feature_repo_page.dart';
import 'package:anikumo/pages/settings/language_setting_tile.dart';
import 'package:anikumo/pages/reader/eye_care_widgets.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/pages/manga/manga_downloads_page.dart';
import 'package:anikumo/pages/manga/manga_sources_page.dart';
import 'package:anikumo/services/manga/manga_features.dart';
import 'package:anikumo/services/manga/manga_image_enhance.dart';
import 'package:anikumo/services/reader_chrome_prefs.dart';
import 'package:anikumo/services/manga/manga_image_pipeline.dart';
import 'package:anikumo/services/manga/manga_sources.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/manga/manga_page_cache.dart';
import 'package:anikumo/services/manga/reader_settings.dart';
import 'package:anikumo/services/manga/reader_spread.dart';
import 'package:anikumo/services/sync/zone_sync.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/bean/widget/endpoint_fields.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// Manga settings, structured after Venera's SettingsPage: an
/// index of categories （探索 / 阅读 / 外观 / 本地收藏 / 网络 /
/// 关于）, each opening its own detail page. Used both as the
/// zone's 设置 tab and as a pushed page from the reader.
class MangaSettingsIndex extends StatelessWidget {
  const MangaSettingsIndex({super.key, this.showHeader = true});

  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = <(IconData, String, Widget Function())>[
      (AnikumoIcons.explore_rounded, '探索', () => const _ExploreSettingsPage()),
      (AnikumoIcons.hub_rounded, '漫画源', () => const MangaSourcesPage()),
      (AnikumoIcons.memory_rounded, '漫画引擎', () => const _EngineSettingsPage()),
      (
        AnikumoIcons.menu_book_rounded,
        '阅读',
        () => const _ReadingSettingsPage(),
      ),
      (
        AnikumoIcons.color_lens_rounded,
        '外观',
        () => const _AppearanceSettingsPage(),
      ),
      (
        AnikumoIcons.collections_bookmark_rounded,
        '本地收藏',
        () => const _DataSettingsPage(),
      ),
      (AnikumoIcons.download_rounded, '下载管理', () => const MangaDownloadsPage()),
      (AnikumoIcons.bar_chart_rounded, '阅读数据', () => const MangaStatsPage()),
      (
        AnikumoIcons.extension_rounded,
        '扩展功能',
        () => const MangaFeatureRepoPage(),
      ),
      (AnikumoIcons.public_rounded, '网络', () => const _NetworkSettingsPage()),
      (AnikumoIcons.info_rounded, '关于', () => const _AboutSettingsPage()),
    ];
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeader)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Text(
                S.t('设置'),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          Expanded(
            child: ListView(
              children: [
                const LanguageSettingTile(),
                // B361 (#51): manga update alerts + pile-up threshold.
                StatefulBuilder(
                  builder: (context, setLocal) => Column(
                    children: [
                      SwitchListTile(
                        title: Text(S.t('漫画追更提醒')),
                        subtitle: Text(S.t('收藏漫画更新时通知')),
                        value: readSettingOrDefault(
                          SettingsKeys.mangaUpdateAlertEnabled,
                        ),
                        onChanged: (v) async {
                          await GStorage.putSetting(
                            SettingsKeys.mangaUpdateAlertEnabled,
                            v,
                          );
                          setLocal(() {});
                        },
                      ),
                      ListTile(
                        title: Text(S.t('攒话提醒')),
                        subtitle: Text(S.t('攒满几话再提醒，1 为有更新就提醒')),
                        trailing: DropdownButton<int>(
                          value: readSettingOrDefault(
                            SettingsKeys.mangaUpdateAlertThreshold,
                          ),
                          items: [
                            for (final n in [1, 2, 3, 5, 10])
                              DropdownMenuItem(
                                value: n,
                                child: Text(S.f('{} 话', [n])),
                              ),
                          ],
                          onChanged: (v) async {
                            if (v == null) return;
                            await GStorage.putSetting(
                              SettingsKeys.mangaUpdateAlertThreshold,
                              v,
                            );
                            setLocal(() {});
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                for (final (icon, title, builder) in entries)
                  ListTile(
                    leading: Icon(icon),
                    title: Text(S.t(title)),
                    trailing: const Icon(AnikumoIcons.chevron_right_rounded),
                    onTap: () => Navigator.of(
                      context,
                    ).push(MaterialPageRoute<void>(builder: (_) => builder())),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Route wrapper used when settings are opened from the reader.
class MangaSettingsPage extends StatelessWidget {
  const MangaSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(S.t('漫画设置'))),
      body: const MangaSettingsIndex(showHeader: false),
    );
  }
}

// ── shared rows ─────────────────────────────────────────────────

class _SettingsScaffold extends StatelessWidget {
  const _SettingsScaffold({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(S.t(title))),
      body: ListView(children: children),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      title: Text(S.t(title)),
      subtitle: subtitle == null ? null : Text(S.t(subtitle!)),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _SelectRow<T> extends StatelessWidget {
  const _SelectRow({
    required this.title,
    required this.valueLabel,
    required this.options,
    required this.onSelected,
  });

  final String title;
  final String valueLabel;

  /// (value, label) pairs.
  final List<(T, String)> options;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(S.t(title)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            S.t(valueLabel),
            style: TextStyle(color: Theme.of(context).colorScheme.outline),
          ),
          const Icon(AnikumoIcons.chevron_right_rounded),
        ],
      ),
      onTap: () async {
        final selected = await showDialog<T>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(S.t(title)),
            children: [
              for (final (value, label) in options)
                SimpleDialogOption(
                  onPressed: () => Navigator.of(context).pop(value),
                  child: Row(
                    children: [
                      Expanded(child: Text(S.t(label))),
                      if (label == valueLabel)
                        Icon(
                          AnikumoIcons.check_rounded,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
        if (selected != null) onSelected(selected);
      },
    );
  }
}

// ── 漫画引擎 ────────────────────────────────────────────────────

/// Batch 199: the engine switch — JS sources run on
/// MangaKit by default and can be flipped back to the
/// legacy engine here. Both engines share the same
/// persisted source data, settings and cookies, so
/// switching loses nothing; pages already open keep the
/// engine they started with, and the zone picks the new
/// engine up on re-entry.
class _EngineSettingsPage extends StatefulWidget {
  const _EngineSettingsPage();

  @override
  State<_EngineSettingsPage> createState() => _EngineSettingsPageState();
}

class _EngineSettingsPageState extends State<_EngineSettingsPage> {
  String get _kind => GStorage.getSetting(SettingsKeys.mangaEngineKind);

  Future<void> _select(String kind) async {
    if (kind == _kind) return;
    await MangaSources.setEngineKind(kind);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _SettingsScaffold(
      title: '漫画引擎',
      children: [
        RadioGroup<String>(
          groupValue: _kind,
          onChanged: (value) {
            if (value != null) _select(value);
          },
          child: Column(
            children: [
              RadioListTile<String>(
                title: Text('MangaKit'),
                subtitle: Text(S.t('默认引擎 · 带限流保护、渐进加载与验证码自动重试')),
                value: 'mangakit',
              ),
              RadioListTile<String>(
                title: Text(S.t('旧引擎')),
                subtitle: Text(S.t('之前的 JS 引擎 · 每个源独立运行')),
                value: 'legacy',
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            S.t('切换后重新进入漫画区生效；源的设置、登录状态与 Cookie 两个引擎共用，不会丢失。'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

// ── 探索 ────────────────────────────────────────────────────────

class _ExploreSettingsPage extends StatefulWidget {
  const _ExploreSettingsPage();

  @override
  State<_ExploreSettingsPage> createState() => _ExploreSettingsPageState();
}

class _ExploreSettingsPageState extends State<_ExploreSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final allowSuggestive = GStorage.getSetting(
      SettingsKeys.mangaAllowSuggestive,
    );
    final railCount = GStorage.getSetting(SettingsKeys.mangaHistoryRailCount);
    return _SettingsScaffold(
      title: '探索',
      children: [
        _SwitchRow(
          title: '显示 Suggestive 内容',
          subtitle: S.t('关掉后，列表会过滤掉源标注为 Suggestive 及以上的作品'),
          value: allowSuggestive,
          onChanged: (value) {
            GStorage.putSetting(SettingsKeys.mangaAllowSuggestive, value);
            setState(() {});
          },
        ),
        // B384 (#26): user OCR/translation endpoint;
        // empty keeps on-device OCR.
        EndpointSectionTitle('漫画 OCR 翻译引擎（自填）'),
        EndpointField(
          label: S.t('OCR 端点地址'),
          settingKey: SettingsKeys.mangaOcrEndpoint,
          allowHttpKey: SettingsKeys.mangaOcrAllowHttp,
          hint: 'https://…/ocr',
        ),
        EndpointField(
          label: S.t('OCR 密钥（可选）'),
          settingKey: SettingsKeys.mangaOcrApiKey,
          secret: true,
        ),
        Text(S.t('填写后页面翻译改走该端点（POST 图片，返回文字块坐标）；留空使用本机识别。密钥只存本机。')),
        _SelectRow<int>(
          title: '首页历史显示数量',
          valueLabel: S.f('{} 本', [railCount]),
          options: [
            (6, S.f('{} 本', [6])),
            (10, S.f('{} 本', [10])),
            (20, S.f('{} 本', [20])),
          ],
          onSelected: (value) {
            GStorage.putSetting(SettingsKeys.mangaHistoryRailCount, value);
            setState(() {});
          },
        ),
      ],
    );
  }
}

// ── 阅读 ────────────────────────────────────────────────────────

class _ReadingSettingsPage extends StatefulWidget {
  const _ReadingSettingsPage();

  @override
  State<_ReadingSettingsPage> createState() => _ReadingSettingsPageState();
}

class _ReadingSettingsPageState extends State<_ReadingSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final mode = normalizeMangaReaderMode(
      GStorage.getSetting(SettingsKeys.mangaReaderMode),
    );
    final autoSeconds = GStorage.getSetting(SettingsKeys.mangaAutoPageSeconds);
    return _SettingsScaffold(
      title: '阅读',
      children: [
        // B359 (#41): eye-care mode (shared with novel reader).
        const EyeCareSettingsSection(),
        // B393 (#25): double-page fit mode.
        _SelectRow<String>(
          title: '双页适配方式',
          valueLabel: switch (MangaDoublePageMode.resolve(
            readSettingOrDefault(SettingsKeys.mangaDoublePageMode),
            legacyEnabled:
                readSettingOrDefault(SettingsKeys.mangaDoublePage),
          )) {
            MangaDoublePageMode.always => '始终双页',
            MangaDoublePageMode.auto => '自动（横屏/宽屏）',
            _ => '关闭双页',
          },
          options: const [
            (MangaDoublePageMode.off, '关闭双页'),
            (MangaDoublePageMode.auto, '自动（横屏/宽屏）'),
            (MangaDoublePageMode.always, '始终双页'),
          ],
          onSelected: (value) async {
            await GStorage.putSetting(
              SettingsKeys.mangaDoublePageMode,
              value,
            );
            // Keep the legacy boolean in step for any
            // older reader of it.
            await GStorage.putSetting(
              SettingsKeys.mangaDoublePage,
              value != MangaDoublePageMode.off,
            );
            if (mounted) setState(() {});
          },
        ),
        // B393 (#26): cloud bookmark via existing sync.
        _SwitchRow(
          title: '阅读进度云端书签',
          subtitle: '经现有 WebDAV 同步漫画进度，逐部取较新进度合并',
          value: readSettingOrDefault(
            SettingsKeys.mangaCloudBookmarkEnabled,
          ),
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.mangaCloudBookmarkEnabled,
              value,
            );
            if (mounted) setState(() {});
          },
        ),
        ListTile(
          title: Text(
            ZoneSyncService.lastSyncedAtMs('manga') > 0
                ? S.f('上次同步：{}', [
                    DateTime.fromMillisecondsSinceEpoch(
                      ZoneSyncService.lastSyncedAtMs('manga'),
                    ).toString().substring(0, 16),
                  ])
                : S.t('尚未同步过漫画进度'),
          ),
          subtitle: Text(S.t('关闭后进度不随同步上传下载，本机进度保留')),
        ),
        _SelectRow<String>(
          title: '阅读模式',
          valueLabel: MangaReaderModes.labels[mode] ?? mode,
          options: [
            for (final entry in MangaReaderModes.labels.entries)
              (entry.key, entry.value),
          ],
          onSelected: (value) {
            GStorage.putSetting(SettingsKeys.mangaReaderMode, value);
            setState(() {});
          },
        ),
        // B364 (#61): per-work direction memory management.
        _SwitchRow(
          title: '按作品记忆阅读方向',
          subtitle: '每部单独记横/竖/条漫与翻页方向，打开时自动套用',
          value: MangaReaderModeMemory.enabled,
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.mangaReaderModeMemoryEnabled,
              value,
            );
            if (mounted) setState(() {});
          },
        ),
        ListTile(
          title: Text(S.t('已记忆方向的作品')),
          subtitle: Text(
            S.f('共 {} 部', [MangaReaderModeMemory.entries().length]),
          ),
          trailing: TextButton(
            onPressed: MangaReaderModeMemory.entries().isEmpty
                ? null
                : () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text(S.t('清除全部方向记忆？')),
                        content: Text(S.t('之后所有作品都用上面的全局阅读模式。')),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: Text(S.t('取消')),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: Text(S.t('清除')),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true) return;
                    await MangaReaderModeMemory.clearAll();
                    if (mounted) setState(() {});
                  },
            child: Text(S.t('清除全部')),
          ),
        ),
        _SwitchRow(
          title: '点击翻页',
          subtitle: '点屏幕左 / 右侧翻页，中间呼出菜单',
          value: GStorage.getSetting(SettingsKeys.mangaTapToTurn),
          onChanged: (value) {
            GStorage.putSetting(SettingsKeys.mangaTapToTurn, value);
            setState(() {});
          },
        ),
        _SwitchRow(
          title: '反转点击翻页方向',
          value: GStorage.getSetting(SettingsKeys.mangaReverseTap),
          onChanged: (value) {
            GStorage.putSetting(SettingsKeys.mangaReverseTap, value);
            setState(() {});
          },
        ),
        _SwitchRow(
          title: '翻页动画',
          value: GStorage.getSetting(SettingsKeys.mangaPageAnimation),
          onChanged: (value) {
            GStorage.putSetting(SettingsKeys.mangaPageAnimation, value);
            setState(() {});
          },
        ),
        _SwitchRow(
          title: '显示页码',
          subtitle: '菜单隐藏时在右下角显示当前页码',
          value: GStorage.getSetting(SettingsKeys.mangaShowPageNumber),
          onChanged: (value) {
            GStorage.putSetting(SettingsKeys.mangaShowPageNumber, value);
            setState(() {});
          },
        ),
        _SwitchRow(
          title: '阅读时保持屏幕常亮',
          value: GStorage.getSetting(SettingsKeys.mangaKeepScreenOn),
          onChanged: (value) {
            GStorage.putSetting(SettingsKeys.mangaKeepScreenOn, value);
            setState(() {});
          },
        ),
        // Batch 279 (#8): auto-trim page borders.
        _SwitchRow(
          title: '自动裁边',
          subtitle: '自动切掉页面四周的纯色边',
          value: GStorage.getSetting(SettingsKeys.mangaAutoTrim),
          onChanged: (value) {
            GStorage.putSetting(SettingsKeys.mangaAutoTrim, value);
            setState(() {});
          },
        ),
        // Batch 234 （阅读滤镜 pack): filter choice lives
        // here while the pack is installed.
        if (MangaFeatures.isInstalled(MangaFeatures.readerFiltersId))
          _SelectRow<String>(
            title: '阅读滤镜',
            valueLabel: MangaReaderFilters.modes
                .firstWhere(
                  (m) =>
                      m.$1 ==
                      GStorage.getSetting(SettingsKeys.mangaReaderFilter),
                  orElse: () => MangaReaderFilters.modes.first,
                )
                .$2,
            options: MangaReaderFilters.modes,
            onSelected: (value) {
              GStorage.putSetting(SettingsKeys.mangaReaderFilter, value);
              setState(() {});
            },
          ),
        // B353 (#18): image enhancement filter. Honest
        // copy: a filter, not super-resolution.
        _SelectRow<String>(
          title: '图片增强',
          valueLabel: MangaImageEnhance.modes
              .firstWhere(
                (m) =>
                    m.$1 ==
                    MangaImageEnhance.normalizeMode(
                      GStorage.getSetting(SettingsKeys.mangaEnhanceMode),
                    ),
                orElse: () => MangaImageEnhance.modes.first,
              )
              .$2,
          options: MangaImageEnhance.modes,
          onSelected: (value) {
            GStorage.putSetting(SettingsKeys.mangaEnhanceMode, value);
            setState(() {});
          },
        ),
        if (MangaImageEnhance.normalizeMode(
          GStorage.getSetting(SettingsKeys.mangaEnhanceMode),
        ).isNotEmpty) ...[
          ListTile(
            title: Text(S.t('增强强度')),
            subtitle: Text(
              S.t('增强滤镜（对比/饱和/黑位），不是真超分，不生成新细节；每页多一层 GPU 滤镜，低端机可能掉帧'),
            ),
          ),
          Slider(
            value: MangaImageEnhance.normalizeStrength(
              GStorage.getSetting(SettingsKeys.mangaEnhanceStrength),
            ),
            min: 0,
            max: 1,
            divisions: 20,
            label:
                '${(MangaImageEnhance.normalizeStrength(GStorage.getSetting(SettingsKeys.mangaEnhanceStrength)) * 100).round()}%',
            onChanged: (value) {
              GStorage.putSetting(SettingsKeys.mangaEnhanceStrength, value);
              setState(() {});
            },
          ),
        ],
        // Batch 234 （自动滚动 pack): scroll speed; the
        // play/pause control itself is in the reader.
        if (MangaFeatures.isInstalled(MangaFeatures.autoScrollId)) ...[
          ListTile(
            title: Text(S.t('自动滚动速度')),
            subtitle: Text(
              S.f('{} 像素/秒（条漫模式）', [
                GStorage.getSetting(SettingsKeys.mangaAutoScrollSpeed),
              ]),
            ),
          ),
          Slider(
            value: GStorage.getSetting(
              SettingsKeys.mangaAutoScrollSpeed,
            ).toDouble(),
            min: 20,
            // Batch 252: top speed 200 -> 1500 px/s at
            // the user's request (fast strip skimming).
            max: 1500,
            divisions: 148,
            label: '${GStorage.getSetting(SettingsKeys.mangaAutoScrollSpeed)}',
            onChanged: (value) {
              GStorage.putSetting(
                SettingsKeys.mangaAutoScrollSpeed,
                value.round(),
              );
              setState(() {});
            },
          ),
        ],
        // Batch 252: reader chrome auto-hide delay,
        // shared with the novel reader (0.5–5 s).
        ListTile(
          title: Text(S.t('界面自动隐藏')),
          subtitle: Text(
            S.f('{} 秒无操作后隐藏（漫画 / 小说阅读器共用）', [
              readerChromeHideSeconds().toStringAsFixed(1),
            ]),
          ),
        ),
        Slider(
          value: readerChromeHideSeconds(),
          min: kReaderChromeHideMinSeconds,
          max: kReaderChromeHideMaxSeconds,
          divisions: 45,
          label: S.f('{} 秒', [readerChromeHideSeconds().toStringAsFixed(1)]),
          onChanged: (value) {
            GStorage.putSetting(SettingsKeys.readerChromeHideSeconds, value);
            setState(() {});
          },
        ),
        ListTile(
          title: Text(S.t('自动翻页间隔')),
          subtitle: Text(
            autoSeconds == 0
                ? S.t('关（仅分页模式可用）')
                : S.f('{} 秒一页（仅分页模式）', [autoSeconds]),
          ),
        ),
        Slider(
          value: autoSeconds.toDouble(),
          min: 0,
          max: 20,
          divisions: 20,
          label: autoSeconds == 0 ? S.t('关') : S.f('{} 秒', [autoSeconds]),
          onChanged: (value) {
            GStorage.putSetting(
              SettingsKeys.mangaAutoPageSeconds,
              value.round(),
            );
            setState(() {});
          },
        ),
      ],
    );
  }
}

// ── 外观 ────────────────────────────────────────────────────────

class _AppearanceSettingsPage extends StatefulWidget {
  const _AppearanceSettingsPage();

  @override
  State<_AppearanceSettingsPage> createState() =>
      _AppearanceSettingsPageState();
}

class _AppearanceSettingsPageState extends State<_AppearanceSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final columns = GStorage.getSetting(SettingsKeys.mangaGridColumns);
    return _SettingsScaffold(
      title: '外观',
      children: [
        _SelectRow<int>(
          title: '网格列数',
          valueLabel: S.f('{} 列', [columns]),
          options: [
            (2, S.f('{} 列', [2])),
            (3, S.f('{} 列', [3])),
            (4, S.f('{} 列', [4])),
          ],
          onSelected: (value) {
            GStorage.putSetting(SettingsKeys.mangaGridColumns, value);
            setState(() {});
          },
        ),
        ListTile(
          title: Text(S.t('说明')),
          subtitle: Text(S.t('列数作用于探索、收藏与分类结果的封面网格。')),
        ),
      ],
    );
  }
}

// ── 本地收藏（数据） ─────────────────────────────────────────────

class _DataSettingsPage extends StatefulWidget {
  const _DataSettingsPage();

  @override
  State<_DataSettingsPage> createState() => _DataSettingsPageState();
}

class _DataSettingsPageState extends State<_DataSettingsPage> {
  Future<void> _export() async {
    await Clipboard.setData(
      ClipboardData(text: MangaLibraryStore.exportLibrary()),
    );
    AnikumoDialog.showToast(message: S.t('书架已复制，去粘贴保存吧'));
  }

  Future<void> _import() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('导入书架')),
        content: TextField(
          controller: controller,
          maxLines: 6,
          decoration: InputDecoration(
            hintText: S.t('把导出的书架文本粘贴到这里'),
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(S.t('导入')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final result = await MangaLibraryStore.importLibrary(controller.text);
    AnikumoDialog.showToast(
      message: result == null
          ? S.t('导入失败：文本不是有效的书架导出')
          : S.f('已导入 {} 本收藏、{} 条进度', [result.favorites, result.progress]),
    );
  }

  Future<void> _confirmClear({
    required String title,
    required Future<void> Function() action,
    required String doneMessage,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t(title)),
        content: Text(S.t('这个操作不能撤销。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(S.t('清除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await action();
    AnikumoDialog.showToast(message: S.t(doneMessage));
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsScaffold(
      title: '本地收藏',
      children: [
        ListTile(
          leading: const Icon(AnikumoIcons.upload_outlined),
          title: Text(S.t('导出书架')),
          subtitle: Text(S.t('收藏与阅读进度导出为一段文本')),
          onTap: _export,
        ),
        ListTile(
          leading: const Icon(AnikumoIcons.download_outlined),
          title: Text(S.t('导入书架')),
          subtitle: Text(S.t('粘贴导出的文本合并进当前书架')),
          onTap: _import,
        ),
        ListTile(
          leading: const Icon(AnikumoIcons.history_rounded),
          title: Text(S.t('清除阅读历史')),
          onTap: () => _confirmClear(
            title: '清除全部阅读历史？',
            action: MangaLibraryStore.clearProgress,
            doneMessage: '阅读历史已清除',
          ),
        ),
        ListTile(
          leading: const Icon(AnikumoIcons.favorite_border_rounded),
          title: Text(S.t('清除全部收藏')),
          onTap: () => _confirmClear(
            title: '清除全部收藏？',
            action: MangaLibraryStore.clearFavorites,
            doneMessage: '收藏已清除',
          ),
        ),
      ],
    );
  }
}

// ── 网络 ────────────────────────────────────────────────────────

class _NetworkSettingsPage extends StatefulWidget {
  const _NetworkSettingsPage();

  @override
  State<_NetworkSettingsPage> createState() => _NetworkSettingsPageState();
}

class _NetworkSettingsPageState extends State<_NetworkSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final quality = GStorage.getSetting(SettingsKeys.mangaImageQuality);
    return _SettingsScaffold(
      title: '网络',
      children: [
        _SelectRow<String>(
          title: '章节图片质量',
          valueLabel: quality == 'saver' ? '省流' : '原图',
          options: const [('original', '原图'), ('saver', '省流')],
          onSelected: (value) {
            GStorage.putSetting(SettingsKeys.mangaImageQuality, value);
            setState(() {});
          },
        ),
        ListTile(
          leading: const Icon(AnikumoIcons.cleaning_services_outlined),
          title: Text(S.t('清除图片缓存')),
          subtitle: Text(S.t('封面与章节图片的本地缓存')),
          onTap: () async {
            await DefaultCacheManager().emptyCache();
            // Batch 51: the reader's dedicated page cache
            // is a separate store — clear it too.
            await mangaPageCacheManager.emptyCache();
            // Batch 102: and the covers' own gated store.
            await mangaCoverCacheManager.emptyCache();
            AnikumoDialog.showToast(message: S.t('图片缓存已清除'));
          },
        ),
      ],
    );
  }
}

// ── 关于 ────────────────────────────────────────────────────────

class _AboutSettingsPage extends StatelessWidget {
  const _AboutSettingsPage();

  @override
  Widget build(BuildContext context) {
    return _SettingsScaffold(
      title: '关于',
      children: [
        ListTile(title: Text(S.t('漫画源')), subtitle: Text(S.t('免费公共 API'))),
        ListTile(
          title: Text(S.t('界面与设置结构')),
          subtitle: Text(
            S.t(
              '参考开源项目（GPL-3.0）的四页签导航、首页卡片流与'
              '分类设置结构；本实现为独立编写，未使用其代码。',
            ),
          ),
        ),
        ListTile(
          title: Text(S.t('内容说明')),
          subtitle: Text(
            S.t(
              '章节来自各汉化组与上传者，版权归原作者与出版社所有；'
              '官方授权作品在源站多为外链，可能无法在应用内阅读。',
            ),
          ),
        ),
      ],
    );
  }
}
