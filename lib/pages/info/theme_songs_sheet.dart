import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/services/anime/ost_playlist.dart';
import 'package:anikumo/services/anime/theme_songs.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 311 (#10): 主题曲 sheet from the detail page.
/// Lists OP/ED from the subject infobox; recognition needs
/// the user's own token (no free keyless service exists),
/// otherwise the honest lane is external search.
class ThemeSongsSheet extends StatefulWidget {
  const ThemeSongsSheet({super.key, required this.bangumiItem});

  final BangumiItem bangumiItem;

  static void show(BuildContext context, {required BangumiItem bangumiItem}) {
    showAdaptiveBottomSheet<void>(
      context: context,
      maxHeightFactor: 0.85,
      builder: (_) => ThemeSongsSheet(bangumiItem: bangumiItem),
    );
  }

  @override
  State<ThemeSongsSheet> createState() => _ThemeSongsSheetState();
}

class _ThemeSongsSheetState extends State<ThemeSongsSheet> {
  List<ThemeSong>? _songs;
  MusicRecognition? _recognized;
  bool _recognizing = false;
  String _recognizeNote = '';
  late final TextEditingController _tokenController;

  String get _workTitle => widget.bangumiItem.nameCn.isNotEmpty
      ? widget.bangumiItem.nameCn
      : widget.bangumiItem.name;

  @override
  void initState() {
    super.initState();
    _tokenController = TextEditingController(
      text: readSettingOrDefault(SettingsKeys.musicRecognizeToken),
    );
    ThemeSongService.fetch(widget.bangumiItem.id).then((songs) {
      if (mounted) setState(() => _songs = songs);
    });
  }

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _recognize() async {
    final token = _tokenController.text.trim();
    await GStorage.putSetting(SettingsKeys.musicRecognizeToken, token);
    if (token.isEmpty) {
      setState(() => _recognizeNote = S.t('未填写识曲令牌，已降级为外部搜索'));
      return;
    }
    final picked = await FilePicker.platform.pickFiles(type: FileType.audio);
    final path = picked?.files.single.path;
    if (path == null || !mounted) return;
    setState(() {
      _recognizing = true;
      _recognizeNote = '';
      _recognized = null;
    });
    final result = await ThemeSongService.recognizeFile(path);
    if (!mounted) return;
    setState(() {
      _recognizing = false;
      _recognized = result;
      if (result == null) {
        _recognizeNote = S.t('没有识别出这段音频，可换一段更清晰的片段重试');
      }
    });
  }

  OstTrack _trackOf(ThemeSong song) => OstTrack.fromThemeSong(
        song,
        subjectId: widget.bangumiItem.id,
        workTitle: _workTitle,
      );

  /// Batch 315 (#33): one theme song with collect toggle.
  /// No bundled audio source exists, so playback is the
  /// external-search lane unless the collected track
  /// carries a user-pasted direct URL (playlist below).
  Widget _songTile(ThemeData theme, ThemeSong song) {
    final track = _trackOf(song);
    final collected = OstPlaylistStore.contains(track);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(AnikumoIcons.music_note_rounded),
      title: Text(song.title),
      subtitle: Text(
        [song.kind, if (song.artist.isNotEmpty) song.artist].join(' · '),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: collected ? S.t('移出歌单') : S.t('加入歌单'),
            icon: Icon(
              collected
                  ? AnikumoIcons.favorite_rounded
                  : AnikumoIcons.favorite_border_rounded,
              color: collected ? ImmersivePalette.accent : null,
            ),
            onPressed: () async {
              if (collected) {
                await OstPlaylistStore.remove(track);
              } else {
                await OstPlaylistStore.add(track);
              }
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            tooltip: S.t('外部搜索'),
            icon: const Icon(AnikumoIcons.open_in_new_rounded),
            onPressed: () => launchUrl(
              themeSongSearchUri(song, workTitle: _workTitle),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _playlistSection(ThemeData theme) {
    final tracks = OstPlaylistStore.load();
    if (tracks.isEmpty) {
      return [
        Text(
          S.t('歌单还是空的，点上方歌曲的爱心加入。没有直链的歌曲只能外部打开；给歌曲贴上音频直链后可在应用内播放。'),
          style: theme.textTheme.bodySmall,
        ),
      ];
    }
    return [
      for (final track in tracks)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: IconButton(
            tooltip: track.playableInApp ? S.t('应用内播放') : S.t('外部打开'),
            icon: Icon(
              OstAudioPlayer.playingKey == track.key
                  ? AnikumoIcons.pause_rounded
                  : AnikumoIcons.play_arrow_rounded,
            ),
            onPressed: () async {
              if (OstAudioPlayer.playingKey == track.key) {
                await OstAudioPlayer.stop();
              } else if (track.playableInApp) {
                await OstAudioPlayer.play(track);
              } else {
                await launchUrl(
                  Uri.https('www.google.com', '/search', {
                    'q': track.searchQuery,
                  }),
                  mode: LaunchMode.externalApplication,
                );
              }
              if (mounted) setState(() {});
            },
          ),
          title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            [
              track.workTitle,
              track.kind,
              if (track.artist.isNotEmpty) track.artist,
              track.playableInApp ? S.t('可应用内播放') : S.t('外部打开'),
            ].where((s) => s.isNotEmpty).join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: S.t('贴音频直链'),
                icon: const Icon(AnikumoIcons.add_link_rounded),
                onPressed: () => _editTrackUrl(track),
              ),
              IconButton(
                tooltip: S.t('移出歌单'),
                icon: const Icon(AnikumoIcons.close_rounded),
                onPressed: () async {
                  if (OstAudioPlayer.playingKey == track.key) {
                    await OstAudioPlayer.stop();
                  }
                  await OstPlaylistStore.remove(track);
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        ),
    ];
  }

  Future<void> _editTrackUrl(OstTrack track) async {
    final controller = TextEditingController(text: track.url);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('贴音频直链')),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: 'https://…',
            helperText: S.t('贴上可直接播放的音频地址后，这首歌可在应用内播放；清空则回到外部打开。'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (saved == true) {
      await OstPlaylistStore.setUrl(track, controller.text);
      if (mounted) setState(() {});
    }
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Builder(
        builder: (context) {
          final songs = _songs;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  S.t('主题曲'),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                if (songs == null)
                  const Center(child: CircularProgressIndicator())
                else if (songs.isEmpty)
                  Text(S.t('条目资料里没有登记主题曲'), style: theme.textTheme.bodyMedium)
                else
                  for (final song in songs) _songTile(theme, song),
                const Divider(height: 32),
                Text(
                  S.t('我的 OST 歌单'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                ..._playlistSection(theme),
                const Divider(height: 32),
                Text(
                  S.t('识曲'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  S.t(
                    '没有免费免令牌的识曲服务。填写你自己的识曲令牌后，'
                    '选择一段音频文件即可识别；令牌只存在本机。'
                    '不填则使用上方外部搜索。',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tokenController,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: S.t('识曲令牌（自填）'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _recognizing ? null : _recognize,
                  icon: _recognizing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(AnikumoIcons.music_note_rounded),
                  label: Text(S.t('选择音频识别')),
                ),
                if (_recognized != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    [
                      _recognized!.title,
                      if (_recognized!.artist.isNotEmpty) _recognized!.artist,
                      if (_recognized!.album.isNotEmpty) _recognized!.album,
                    ].join(' · '),
                    style: theme.textTheme.titleSmall,
                  ),
                ],
                if (_recognizeNote.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_recognizeNote, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
