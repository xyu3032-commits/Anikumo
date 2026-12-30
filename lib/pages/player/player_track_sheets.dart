import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/player/online_subtitle_sheet.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/audio_eq.dart';
import 'package:anikumo/services/player/eq_presets.dart';
import 'package:anikumo/services/player/video_quality.dart';
import 'package:anikumo/services/player/subtitle_overlay.dart';
import 'package:anikumo/services/player/video_bookmarks.dart';
import 'package:anikumo/services/subtitle/custom_subtitle_source.dart';
import 'package:anikumo/services/subtitle/online_subtitle_service.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';
import 'package:anikumo/services/subtitle/dual_subtitle.dart';
import 'package:anikumo/services/subtitle/subtitle_offset_store.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_translation_service.dart';
import 'package:anikumo/services/subtitle/subtitle_translator.dart';
import 'package:anikumo/utils/format.dart';

/// Batch 273 (#8, #51): the subtitle sheet — primary
/// and secondary (dual) subtitle selection over the
/// player's embedded tracks plus external files.
///
/// The primary track goes through media_kit's
/// setSubtitleTrack (which also handles URI tracks via
/// sub-add). The secondary rides mpv's `secondary-sid`
/// property, which is how mpv renders two subtitle
/// streams at once.
Future<void> showSubtitleSheet(
  BuildContext context, {
  required PlayerController playerController,
}) async {
  final player = playerController.playback.mediaPlayer;
  if (player == null) {
    AnikumoDialog.showToast(message: S.t('暂未获取到播放器，请等视频显示后重试'));
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    // B378: immersive dark sheet (colours/theme only;
    // scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _SubtitleSheet(player: player, playerController: playerController),
    ),
  );
}

class _SubtitleSheet extends StatefulWidget {
  const _SubtitleSheet({required this.player, required this.playerController});

  final Player player;
  final PlayerController playerController;

  @override
  State<_SubtitleSheet> createState() => _SubtitleSheetState();
}

class _SubtitleSheetState extends State<_SubtitleSheet> {
  String? _secondaryId;
  bool _busy = false;

  // Batch 309 (#4): dual-subtitle placement + scale,
  // persisted and applied through mpv properties.
  late DualSubtitlePosition _dualPosition = dualSubtitlePositionFromStorage(
    _readDualPosition(),
  );
  late double _dualScale = _readDualScale();

  static String? _readDualPosition() {
    try {
      return GStorage.getSetting(SettingsKeys.dualSubtitlePosition);
    } catch (_) {
      return null;
    }
  }

  // Batch 329 (#22): subtitle offset remembered per work.
  String get _offsetWorkKey {
    try {
      return 'bangumi:${widget.playerController.bangumiId}';
    } catch (_) {
      return '';
    }
  }

  late double _subOffset = _offsetWorkKey.isEmpty
      ? 0
      : SubtitleOffsetStore.load(_offsetWorkKey);

  Future<void> _applySubOffset() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('sub-delay', _subOffset.toStringAsFixed(2));
    } catch (e) {
      AnikumoLogger().w('Subtitle: sub-delay unsupported', error: e);
    }
  }

  Future<void> _changeSubOffset(double delta) async {
    setState(() {
      _subOffset = SubtitleOffsetStore.normalize(_subOffset + delta);
    });
    await _applySubOffset();
    if (_offsetWorkKey.isNotEmpty) {
      await SubtitleOffsetStore.save(_offsetWorkKey, _subOffset);
    }
  }

  Future<void> _clearSubOffset() async {
    setState(() => _subOffset = 0);
    await _applySubOffset();
    if (_offsetWorkKey.isNotEmpty) {
      await SubtitleOffsetStore.clear(_offsetWorkKey);
    }
  }

  static double _readDualScale() {
    try {
      return clampDualSubtitleScale(
        GStorage.getSetting(SettingsKeys.dualSubtitleScale),
      );
    } catch (_) {
      return 1.0;
    }
  }

  Future<void> _applyDualStyle() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty(
        'secondary-sub-pos',
        '${_dualPosition.mpvPos}',
      );
      await platform.setProperty(
        'secondary-sub-scale',
        _dualScale.toStringAsFixed(2),
      );
    } catch (e) {
      // Older mpv without secondary-sub-pos: placement
      // stays at the top default; selection still works.
      AnikumoLogger().w('Subtitle: dual style unsupported', error: e);
    }
  }

  /// Batch 278: external subtitle files mounted during
  /// this sheet session, with the source language the
  /// detector called for each (null = unjudged). The
  /// machine-translation entry is offered per file.
  final List<({String path, String name})> _mountedExternal = [];
  final Map<String, String?> _externalLanguages = {};

  /// Batch 278: file-translation progress, shown inline
  /// while a run is active.
  bool _translating = false;
  int _translateDone = 0;
  int _translateTotal = 0;
  SubtitleTranslator? _ownedTranslator;

  Player get _player => widget.player;

  @override
  void initState() {
    super.initState();
    // Batch 329 (#22): re-apply this work's remembered
    // subtitle offset whenever the sheet opens.
    if (_subOffset != 0) unawaited(_applySubOffset());
  }

  @override
  void dispose() {
    final translator = _ownedTranslator;
    if (translator != null) {
      unawaited(translator.close());
    }
    super.dispose();
  }

  SubtitleTranslationService _translationService() {
    return SubtitleTranslationService(
      translator: _ownedTranslator ??= MlKitSubtitleTranslator(),
    );
  }

  String _trackLabel(SubtitleTrack track) {
    final title = track.title?.trim() ?? '';
    final language = track.language?.trim() ?? '';
    if (title.isNotEmpty && language.isNotEmpty && title != language) {
      return '$title ($language)';
    }
    if (title.isNotEmpty) return title;
    if (language.isNotEmpty) return language;
    return S.f('字幕轨 {}', [track.id]);
  }

  Future<void> _setPrimary(SubtitleTrack track) async {
    setState(() => _busy = true);
    try {
      await _player.setSubtitleTrack(track);
    } catch (e) {
      AnikumoLogger().w('Subtitle: set primary failed', error: e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _setSecondary(String? mpvId) async {
    // Batch 309 (#4): the same track twice is never
    // bilingual; refuse with a reason.
    if (mpvId != null && mpvId == _player.state.track.subtitle.id) {
      AnikumoDialog.showToast(message: S.t('副字幕不能与主字幕是同一轨'));
      return;
    }
    setState(() => _busy = true);
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('secondary-sid', mpvId ?? 'no');
      }
      _secondaryId = mpvId;
      if (mpvId != null) await _applyDualStyle();
    } catch (e) {
      AnikumoLogger().w('Subtitle: set secondary failed', error: e);
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Picks an external subtitle file and stages it in
  /// the temp dir (mpv needs a real path it can read
  /// for the whole session).
  Future<({String path, String name})?> _pickExternalSubtitle() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt', 'ass', 'ssa', 'vtt', 'sub'],
      withData: true,
    );
    final file = picked?.files.singleOrNull;
    final bytes = file?.bytes;
    if (file == null || bytes == null) return null;
    final dir = await getTemporaryDirectory();
    final target = File(
      p.join(
        dir.path,
        'anikumo_sub_${DateTime.now().millisecondsSinceEpoch}'
        '_${file.name}',
      ),
    );
    await target.writeAsBytes(bytes);
    return (path: target.path, name: file.name);
  }

  /// Batch 278: remembers a mounted external subtitle
  /// for the machine-translation entry and starts the
  /// source-language detection for it in the background.
  void _registerMountedExternal(String path, String name) {
    if (_mountedExternal.any((e) => e.path == path)) return;
    setState(() => _mountedExternal.add((path: path, name: name)));
    unawaited(_detectExternalLanguage(path));
  }

  Future<void> _detectExternalLanguage(String path) async {
    String? detected;
    try {
      final bytes = await File(path).readAsBytes();
      final content = decodeSubtitleBytes(bytes);
      final format = p.extension(path).replaceAll('.', '');
      final cues = parseSubtitleDocument(format, content);
      final sample = StringBuffer();
      for (final cue in cues) {
        sample.write(stripSubtitleMarkup(cue.text));
        sample.write('\n');
        if (sample.length > 6000) break;
      }
      detected = detectSubtitleLanguage(sample.toString());
    } catch (e) {
      AnikumoLogger().w('Subtitle: language detect failed', error: e);
      detected = null;
    }
    if (mounted) {
      setState(() => _externalLanguages[path] = detected);
    }
  }

  Future<void> _externalPrimary() async {
    final pickedFile = await _pickExternalSubtitle();
    if (pickedFile == null) return;
    await _setPrimary(SubtitleTrack.uri(pickedFile.path));
    widget.playerController.subtitleFilePath = pickedFile.path;
    _registerMountedExternal(pickedFile.path, pickedFile.name);
    if (mounted) {
      AnikumoDialog.showToast(message: S.t('已加载外挂字幕'));
    }
  }

  Future<void> _externalSecondary() async {
    final pickedFile = await _pickExternalSubtitle();
    if (pickedFile == null) return;
    await _mountFileAsSecondary(pickedFile.path);
    widget.playerController.subtitleFilePath ??= pickedFile.path;
    _registerMountedExternal(pickedFile.path, pickedFile.name);
  }

  /// Loads [path] as an unselected track and points
  /// mpv's secondary subtitle at it — the batch 273
  /// dual-display path, shared by the external-file
  /// entry and the machine-translation result.
  Future<void> _mountFileAsSecondary(String path) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    setState(() => _busy = true);
    try {
      // 'auto' loads the file without selecting it;
      // the new track then shows up in the track list
      // titled by file name.
      await platform.command(['sub-add', path, 'auto']);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final base = p.basename(path);
      SubtitleTrack? added;
      for (final track in _player.state.tracks.subtitle) {
        if (track.title == base) added = track;
      }
      if (added != null) {
        await platform.setProperty('secondary-sid', added.id);
        _secondaryId = added.id;
      } else {
        AnikumoDialog.showToast(message: S.t('外挂字幕加载失败'));
      }
    } catch (e) {
      AnikumoLogger().w('Subtitle: external secondary failed', error: e);
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Batch 278: translates one external subtitle file
  /// end to end and mounts the Chinese result as the
  /// secondary track. Progress paints inline; every
  /// failure lands as a toast.
  Future<void> _translateAndMount(File source) async {
    if (_translating) return;
    setState(() {
      _translating = true;
      _translateDone = 0;
      _translateTotal = 0;
    });
    try {
      final translated = await _translationService().translateFile(
        source,
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _translateDone = done;
              _translateTotal = total;
            });
          }
        },
      );
      await _mountFileAsSecondary(translated.path);
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('已挂载机翻字幕'));
      }
    } on SubtitleTranslationException catch (e) {
      AnikumoLogger().w('Subtitle: translation stopped', error: e);
      if (mounted) {
        AnikumoDialog.showToast(
          message: switch (e.failure) {
            SubtitleTranslationFailure.alreadyChinese => S.t('已经是中文字幕，无需机翻'),
            SubtitleTranslationFailure.emptyDocument => S.t('没有从文件里读到字幕'),
            SubtitleTranslationFailure.translatorFailed => S.t('机翻失败，请稍后重试'),
          },
        );
      }
    } catch (e) {
      AnikumoLogger().w('Subtitle: translation failed', error: e);
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('机翻失败，请稍后重试'));
      }
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  Future<void> _pickAndTranslate() async {
    final pickedFile = await _pickExternalSubtitle();
    if (pickedFile == null) return;
    await _translateAndMount(File(pickedFile.path));
  }

  /// Batch 278: opens the online subtitle search and
  /// mounts a downloaded file as the primary track.
  Future<void> _openOnlineSubtitles() async {
    final controller = widget.playerController;
    final path = await showOnlineSubtitleSheet(
      context,
      initialQuery: controller.bangumiName,
      episode: controller.currentEpisode,
    );
    if (path == null || !mounted) return;
    await _setPrimary(SubtitleTrack.uri(path));
    widget.playerController.subtitleFilePath = path;
    AnikumoDialog.showToast(message: S.t('已加载在线字幕'));
  }

  /// Batch 309 (#4): online subtitle mounted as the
  /// secondary track, so a local primary + online
  /// secondary (or the reverse) pair up bilingually.
  Future<void> _openOnlineSubtitlesSecondary() async {
    final controller = widget.playerController;
    final path = await showOnlineSubtitleSheet(
      context,
      initialQuery: controller.bangumiName,
      episode: controller.currentEpisode,
    );
    if (path == null || !mounted) return;
    await _mountFileAsSecondary(path);
    widget.playerController.subtitleFilePath ??= path;
    _registerMountedExternal(path, p.basename(path));
    AnikumoDialog.showToast(message: S.t('已加载在线字幕'));
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _player.state.tracks.subtitle;
    final current = _player.state.track.subtitle;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text(
              S.t('字幕'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              S.t('主字幕'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          RadioGroup<String>(
            groupValue: current.id,
            onChanged: (_) {},
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Radio<String>(value: 'no'),
                  title: Text(S.t('关闭')),
                  onTap: _busy ? null : () => _setPrimary(SubtitleTrack.no()),
                ),
                for (final track in tracks)
                  ListTile(
                    leading: Radio<String>(value: track.id),
                    title: Text(
                      _trackLabel(track),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: _busy ? null : () => _setPrimary(track),
                  ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(S.t('外挂字幕文件…')),
            onTap: _busy ? null : _externalPrimary,
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              S.t('副字幕（双字幕同显）'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          RadioGroup<String?>(
            groupValue: _secondaryId,
            onChanged: (_) {},
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Radio<String?>(value: null),
                  title: Text(S.t('关闭')),
                  onTap: _busy ? null : () => _setSecondary(null),
                ),
                for (final track in tracks)
                  ListTile(
                    leading: Radio<String?>(value: track.id),
                    title: Text(
                      _trackLabel(track),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: _busy ? null : () => _setSecondary(track.id),
                  ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(S.t('外挂字幕文件…')),
            onTap: _busy ? null : _externalSecondary,
          ),
          // Batch 309 (#4): placement + scale for the
          // secondary line, and the honest one-track note.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  S.t('副字幕位置'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                for (final position in DualSubtitlePosition.values)
                  ChoiceChip(
                    label: Text(switch (position) {
                      DualSubtitlePosition.top => S.t('顶部'),
                      DualSubtitlePosition.abovePrimary => S.t('主字幕上方'),
                      DualSubtitlePosition.bottom => S.t('底部'),
                    }),
                    selected: _dualPosition == position,
                    onSelected: (_) async {
                      setState(() => _dualPosition = position);
                      try {
                        await GStorage.putSetting(
                          SettingsKeys.dualSubtitlePosition,
                          position.storageValue,
                        );
                      } catch (_) {}
                      await _applyDualStyle();
                    },
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: Row(
              children: [
                Text(
                  S.t('副字幕字号'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                Expanded(
                  child: Slider(
                    value: _dualScale,
                    min: 0.6,
                    max: 1.6,
                    divisions: 10,
                    label: _dualScale.toStringAsFixed(1),
                    onChanged: (value) => setState(() => _dualScale = value),
                    onChangeEnd: (value) async {
                      try {
                        await GStorage.putSetting(
                          SettingsKeys.dualSubtitleScale,
                          clampDualSubtitleScale(value),
                        );
                      } catch (_) {}
                      await _applyDualStyle();
                    },
                  ),
                ),
              ],
            ),
          ),
          if (dualSubtitlePairing(
                primaryId: current.id,
                secondaryId: _secondaryId,
                trackCount: tracks.length,
                hasExternalFile: _mountedExternal.isNotEmpty,
              ) ==
              DualSubtitlePairing.onlyOneTrack)
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: Text(S.t('当前只有一轨字幕，无法双语对照')),
              subtitle: Text(S.t('加载外挂或在线字幕文件后，可与主字幕双行同显')),
            ),
          if (subtitleTranslationSupported) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                S.t('字幕机翻'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            if (_translating)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _translateTotal > 0
                          ? S.f('正在机翻字幕… {}/{}', [
                              _translateDone,
                              _translateTotal,
                            ])
                          : S.t('正在机翻字幕…'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: _translateTotal > 0
                          ? _translateDone / _translateTotal
                          : null,
                    ),
                  ],
                ),
              ),
            for (final mounted in _mountedExternal)
              if (_externalLanguages[mounted.path] != 'zh')
                ListTile(
                  leading: const Icon(Icons.translate_rounded),
                  title: Text(S.t('机翻这份字幕')),
                  subtitle: Text(
                    mounted.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: (_busy || _translating)
                      ? null
                      : () => _translateAndMount(File(mounted.path)),
                ),
            ListTile(
              leading: const Icon(Icons.translate_rounded),
              title: Text(S.t('选择字幕文件机翻…')),
              subtitle: Text(S.t('把外挂字幕整份译成中文，作为副字幕挂载')),
              onTap: (_busy || _translating) ? null : _pickAndTranslate,
            ),
            ValueListenableBuilder<bool>(
              valueListenable: widget.playerController.liveTranslateEnabled,
              builder: (context, liveEnabled, _) => SwitchListTile(
                secondary: const Icon(Icons.translate_rounded),
                title: Text(S.t('实时机翻浮层')),
                subtitle: Text(S.t('把当前字幕行实时译成中文，显示在画面下方')),
                value: liveEnabled,
                onChanged: (value) {
                  widget.playerController.liveTranslateEnabled.value = value;
                },
              ),
            ),
          ],
          // Batch 298 (#8): floating subtitle window
          // (Android system overlay). Enabling without
          // the draw-over-apps grant guides to the system
          // settings page instead of failing silently.
          if (SubtitleOverlay.supported) ...[
            const Divider(),
            ValueListenableBuilder<bool>(
              valueListenable: widget.playerController.subtitleOverlayEnabled,
              builder: (context, overlayEnabled, _) => SwitchListTile(
                secondary: const Icon(Icons.picture_in_picture_alt_rounded),
                title: Text(S.t('悬浮字幕窗')),
                subtitle: Text(S.t('把当前字幕显示在悬浮窗中，切到其他应用也能看；可拖动，双击关闭')),
                value: overlayEnabled,
                onChanged: (value) async {
                  if (!value) {
                    widget.playerController.subtitleOverlayEnabled.value =
                        false;
                    await SubtitleOverlay.setEnabledInSettings(false);
                    return;
                  }
                  final permission = await SubtitleOverlay.permission();
                  if (permission == SubtitleOverlayPermission.needsPermission) {
                    AnikumoDialog.showToast(
                      message: S.t('请先允许 Anikumo 显示在其他应用上层，再开启悬浮字幕窗'),
                    );
                    await SubtitleOverlay.requestPermission();
                    return;
                  }
                  widget.playerController.subtitleOverlayEnabled.value = true;
                  await SubtitleOverlay.setEnabledInSettings(true);
                },
              ),
            ),
          ],
          // Batch 329 (#22): per-work subtitle offset.
          const Divider(),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: Text(S.t('字幕偏移（按番记忆）')),
            subtitle: Text(
              _subOffset == 0
                  ? S.t('当前无偏移，调整后下次播放本番自动套用')
                  : S.f('当前偏移 {} 秒，下次播放本番自动套用', [
                      _subOffset.toStringAsFixed(2),
                    ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: [
                for (final delta in const [-0.5, -0.1, 0.1, 0.5])
                  OutlinedButton(
                    onPressed: () => _changeSubOffset(delta),
                    child: Text(
                      '${delta > 0 ? '+' : ''}${delta.toStringAsFixed(1)}s',
                    ),
                  ),
                TextButton(
                  onPressed: _subOffset == 0 ? null : _clearSubOffset,
                  child: Text(S.t('清除本番偏移')),
                ),
              ],
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              S.t('在线字幕'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          if (OnlineSubtitleService.hasKey || CustomSubtitleSource.hasSource)
            ListTile(
              leading: const Icon(Icons.cloud_download_outlined),
              title: Text(S.t('在线搜索字幕…')),
              onTap: _busy ? null : _openOnlineSubtitles,
            ),
          if (OnlineSubtitleService.hasKey || CustomSubtitleSource.hasSource)
            ListTile(
              leading: const Icon(Icons.cloud_download_outlined),
              title: Text(S.t('在线搜索字幕（作副字幕）…')),
              onTap: _busy ? null : _openOnlineSubtitlesSecondary,
            )
          else
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: Text(S.t('在线字幕需要服务密钥或自填字幕源')),
              subtitle: Text(
                S.t('在「设置 → 播放设置 → 字幕」中填写字幕服务密钥或自己的字幕源地址后，即可在线搜索字幕'),
              ),
            ),
        ],
      ),
    );
  }
}

/// Batch 273 (#52): the equalizer sheet — five gain
/// sliders applied live through the mpv `af` chain and
/// persisted for future players.
Future<void> showAudioEqSheet(
  BuildContext context, {
  required PlayerController playerController,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    // B378: immersive dark sheet (colours/theme only;
    // scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _AudioEqSheet(playerController: playerController),
    ),
  );
}

class _AudioEqSheet extends StatefulWidget {
  const _AudioEqSheet({required this.playerController});

  final PlayerController playerController;

  @override
  State<_AudioEqSheet> createState() => _AudioEqSheetState();
}

class _AudioEqSheetState extends State<_AudioEqSheet> {
  late AudioEqSettings _settings = AudioEqSettings.load();

  // Batch 299 (#23): voice enhancement rides the same
  // `af` chain; toggling applies live like the EQ.
  late bool _voiceEnhance = VoiceEnhance.load();

  Future<void> _applyChain() async {
    final player = widget.playerController.playback.mediaPlayer;
    final platform = player?.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty(
          'af',
          buildMpvAudioFilterChain(_settings, voiceEnhance: _voiceEnhance),
        );
      } catch (e) {
        AnikumoLogger().w('AudioEq: apply failed', error: e);
        // Batch 299: say so instead of silently keeping
        // a toggle that does nothing on this platform.
        AnikumoDialog.showToast(message: S.t('当前平台不支持音频滤镜'));
      }
    } else {
      AnikumoDialog.showToast(message: S.t('当前平台不支持音频滤镜'));
    }
  }

  Future<void> _apply(AudioEqSettings next) async {
    setState(() => _settings = next);
    await AudioEqSettings.save(next);
    await _applyChain();
  }

  Future<void> _applyVoiceEnhance(bool value) async {
    setState(() => _voiceEnhance = value);
    await VoiceEnhance.save(value);
    await _applyChain();
  }

  Future<String?> _promptText(String title, {String hint = ''}) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text(S.t('确定')),
          ),
        ],
      ),
    );
  }

  Future<void> _savePreset() async {
    final name = await _promptText(S.t('保存为预设'), hint: S.t('预设名称'));
    if (name == null || name.isEmpty) return;
    await EqPresetLibrary.upsert(EqPreset(name: name, gains: _settings.gains));
    if (mounted) setState(() {});
  }

  Future<void> _sharePreset() async {
    final code = EqPreset(
      name: S.t('我的预设'),
      gains: _settings.gains,
    ).encodeShareCode();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('分享预设')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(data: code, size: 200),
            const SizedBox(height: 12),
            SelectableText(code, style: const TextStyle(fontSize: 11)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            },
            child: Text(S.t('复制')),
          ),
        ],
      ),
    );
  }

  Future<void> _importPreset() async {
    final code = await _promptText(S.t('导入预设'), hint: 'anikumo-eq:...');
    if (code == null || code.isEmpty) return;
    final preset = EqPreset.decodeShareCode(code);
    if (preset == null) {
      AnikumoDialog.showToast(message: S.t('预设代码无效'));
      return;
    }
    await EqPresetLibrary.upsert(preset);
    await _apply(AudioEqSettings(enabled: true, gains: preset.gains));
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  S.t('音频均衡器'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                Switch(
                  value: _settings.enabled,
                  onChanged: (value) =>
                      _apply(_settings.copyWith(enabled: value)),
                ),
              ],
            ),
            // Batch 299 (#23): dialogue clarity toggle.
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(S.t('人声增强')),
              subtitle: Text(S.t('提升对白清晰度，均衡音量大小')),
              value: _voiceEnhance,
              onChanged: _applyVoiceEnhance,
            ),
            // Batch 312 (#16): preset library + sharing.
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final preset in [
                    ...EqPresetLibrary.builtins,
                    ...EqPresetLibrary.loadCustom(),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        label: Text(S.t(preset.name)),
                        onPressed: () => _apply(
                          AudioEqSettings(enabled: true, gains: preset.gains),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // Batch 346: three labelled buttons overflow
            // a 360dp sheet at 1.3x font scale; wrap them.
            Wrap(
              children: [
                TextButton(onPressed: _savePreset, child: Text(S.t('保存为预设'))),
                TextButton(onPressed: _sharePreset, child: Text(S.t('分享预设'))),
                TextButton(onPressed: _importPreset, child: Text(S.t('导入预设'))),
              ],
            ),
            for (var i = 0; i < AudioEqSettings.bandFrequencies.length; i++)
              Row(
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(
                      AudioEqSettings.bandFrequencies[i] >= 1000
                          ? '${AudioEqSettings.bandFrequencies[i] ~/ 1000}k Hz'
                          : '${AudioEqSettings.bandFrequencies[i]} Hz',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: _settings.gains[i],
                      min: -12,
                      max: 12,
                      divisions: 24,
                      label: '${_settings.gains[i].toStringAsFixed(0)} dB',
                      onChanged: _settings.enabled
                          ? (value) {
                              final gains = [..._settings.gains];
                              gains[i] = value;
                              _apply(_settings.copyWith(gains: gains));
                            }
                          : null,
                    ),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text(
                      '${_settings.gains[i].toStringAsFixed(1)} dB',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _apply(
                  AudioEqSettings(
                    enabled: _settings.enabled,
                    gains: const [0, 0, 0, 0, 0],
                  ),
                ),
                child: Text(S.t('重置')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Batch 299 (#22): the clarity sheet. Renditions come
/// from the player's video tracks first (HLS/DASH
/// variants mpv already knows; switching keeps the
/// playhead), else from parsing the HLS master playlist
/// (switching reopens the variant at the saved
/// position). A single-rendition line says so plainly.
/// The film zone plays through this same player page,
/// so both zones get the entry.
Future<void> showVideoQualitySheet(
  BuildContext context, {
  required PlayerController playerController,
}) async {
  final player = playerController.playback.mediaPlayer;
  if (player == null) {
    AnikumoDialog.showToast(message: S.t('暂未获取到播放器，请等视频显示后重试'));
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    // B378: immersive dark sheet (colours/theme only;
    // scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _VideoQualitySheet(
        player: player,
        playerController: playerController,
      ),
    ),
  );
}

class _VideoQualitySheet extends StatefulWidget {
  const _VideoQualitySheet({
    required this.player,
    required this.playerController,
  });

  final Player player;
  final PlayerController playerController;

  @override
  State<_VideoQualitySheet> createState() => _VideoQualitySheetState();
}

class _VideoQualitySheetState extends State<_VideoQualitySheet> {
  List<QualityOption>? _options;
  bool _busy = false;

  Player get _player => widget.player;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    final fromTracks = qualityOptionsFromTracks(_player.state.tracks.video);
    if (fromTracks.length > 1) {
      if (mounted) setState(() => _options = fromTracks);
      return;
    }
    // mpv exposed one rendition; the master playlist may
    // still list more (some lines hand mpv a variant
    // directly). Parse it before declaring single-tier.
    final url = widget.playerController.videoUrl;
    if (looksLikeHlsPlaylist(url)) {
      try {
        final content = await _fetchPlaylist(url);
        final variants = parseHlsMasterPlaylist(content, url);
        if (variants.length > 1) {
          if (mounted) setState(() => _options = variants);
          return;
        }
      } catch (e) {
        AnikumoLogger().w('Quality: playlist fetch failed', error: e);
      }
    }
    if (mounted) setState(() => _options = fromTracks);
  }

  Future<String> _fetchPlaylist(String url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(url));
      final referer = widget.playerController.referer;
      if (referer.isNotEmpty) {
        request.headers.set(HttpHeaders.refererHeader, referer);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}', uri: Uri.parse(url));
      }
      // A master playlist is small; cap the read so a
      // mislabelled media playlist cannot balloon memory.
      final buffer = StringBuffer();
      await for (final chunk in response.transform(
        const SystemEncoding().decoder,
      )) {
        buffer.write(chunk);
        if (buffer.length > 512 * 1024) break;
      }
      return buffer.toString();
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _select(QualityOption option) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final track = option.track;
      if (track != null) {
        // Track switch: mpv keeps the playhead.
        await _player.setVideoTrack(track);
      } else if (option.uri != null) {
        // Variant reopen at the saved position.
        final position = _player.state.position;
        final wasPlaying = _player.state.playing;
        final headers = <String, String>{
          if (widget.playerController.referer.isNotEmpty)
            'Referer': widget.playerController.referer,
        };
        await _player.open(
          Media(option.uri!, httpHeaders: headers),
          play: wasPlaying,
        );
        if (position > Duration.zero) {
          await _player.stream.duration
              .firstWhere((d) => d > Duration.zero)
              .timeout(
                const Duration(seconds: 20),
                onTimeout: () => Duration.zero,
              )
              .then((d) async {
                if (d > Duration.zero) await _player.seek(position);
              });
        }
        widget.playerController.videoUrl = option.uri!;
      }
      if (mounted) {
        AnikumoDialog.showToast(message: S.f('已切换到 {}', [option.label]));
        Navigator.of(context).pop();
      }
    } catch (e) {
      AnikumoLogger().w('Quality: switch failed', error: e);
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('清晰度切换失败'));
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = _options;
    final current = options == null
        ? null
        : currentQualityOption(
            options,
            currentTrackId: _player.state.track.video.id,
            currentUrl: widget.playerController.videoUrl,
          );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  S.t('清晰度'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (options == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (options.length <= 1)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.info_outline_rounded),
                    title: Text(S.t('当前线路仅一种清晰度')),
                    subtitle: options.isEmpty || options.first.label.isEmpty
                        ? null
                        : Text(options.first.label),
                  )
                else
                  RadioGroup<String>(
                    groupValue: current?.id,
                    onChanged: (id) {
                      if (_busy || id == null) return;
                      for (final option in options) {
                        if (option.id == id) {
                          _select(option);
                          break;
                        }
                      }
                    },
                    child: Column(
                      children: [
                        for (final option in options)
                          RadioListTile<String>(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              option.label.isEmpty
                                  ? S.t('未知清晰度')
                                  : option.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            value: option.id,
                            enabled: !_busy,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Batch 273 (#12): the timestamp-bookmark sheet for
/// the current episode — add at the playhead, tap to
/// seek, swipe the row's delete button to remove.
Future<void> showVideoBookmarksSheet(
  BuildContext context, {
  required PlayerController playerController,
  required String episodeKey,
  required String episodeLabel,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    // B378: immersive dark sheet (colours/theme only;
    // scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _VideoBookmarksSheet(
        playerController: playerController,
        episodeKey: episodeKey,
        episodeLabel: episodeLabel,
      ),
    ),
  );
}

class _VideoBookmarksSheet extends StatefulWidget {
  const _VideoBookmarksSheet({
    required this.playerController,
    required this.episodeKey,
    required this.episodeLabel,
  });

  final PlayerController playerController;
  final String episodeKey;
  final String episodeLabel;

  @override
  State<_VideoBookmarksSheet> createState() => _VideoBookmarksSheetState();
}

class _VideoBookmarksSheetState extends State<_VideoBookmarksSheet> {
  late List<VideoBookmark> _bookmarks = VideoBookmarks.forEpisode(
    widget.episodeKey,
  );
  final _noteController = TextEditingController();

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final position = widget.playerController.playback.currentPosition;
    final next = await VideoBookmarks.add(
      widget.episodeKey,
      VideoBookmark(
        seconds: position.inSeconds,
        note: _noteController.text.trim(),
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    _noteController.clear();
    if (mounted) setState(() => _bookmarks = next);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight:
                MediaQuery.sizeOf(context).height * 0.92 -
                        MediaQuery.viewInsetsOf(context).bottom <
                    80
                ? 80
                : MediaQuery.sizeOf(context).height * 0.92 -
                      MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  S.f('时间点书签 · {}', [widget.episodeLabel]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _noteController,
                        decoration: InputDecoration(
                          hintText: S.t('给当前位置加个备注（可空）'),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(onPressed: _add, child: Text(S.t('添加书签'))),
                  ],
                ),
                if (_bookmarks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      S.t('这一集还没有书签'),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                  )
                else
                  ListView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      for (final bookmark in _bookmarks)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.bookmark_outline),
                          title: Text(
                            durationToString(
                              Duration(seconds: bookmark.seconds),
                            ),
                          ),
                          subtitle: bookmark.note.isEmpty
                              ? null
                              : Text(bookmark.note),
                          trailing: IconButton(
                            tooltip: S.t('删除'),
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              final next = await VideoBookmarks.remove(
                                widget.episodeKey,
                                bookmark.seconds,
                              );
                              if (mounted) {
                                setState(() => _bookmarks = next);
                              }
                            },
                          ),
                          onTap: () {
                            widget.playerController.seek(
                              Duration(seconds: bookmark.seconds),
                            );
                            Navigator.of(context).pop();
                          },
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
