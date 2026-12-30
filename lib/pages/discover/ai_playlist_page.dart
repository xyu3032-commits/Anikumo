import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/pages/discover/ai_playlist_widgets.dart';
import 'package:anikumo/pages/discover/playlist_poster_card.dart';
import 'package:anikumo/pages/liuguang/film_widgets.dart' show openFilmDetail;
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/ai/ai_playlist.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B336 (#35): AI 片单生成器 — theme/mood/time in,
/// real-source cards out (unfound titles dropped, never
/// faked); save on-device, export as text.
class AiPlaylistPage extends StatefulWidget {
  const AiPlaylistPage({super.key});

  @override
  State<AiPlaylistPage> createState() => _AiPlaylistPageState();
}

class _AiPlaylistPageState extends State<AiPlaylistPage> {
  final _themeController = TextEditingController();
  String _mood = '';
  String _duration = '';
  bool _busy = false;
  int _waitSeconds = 0;
  Timer? _waitTimer;
  CancelToken? _cancelToken;
  AiPlaylist? _current;
  String? _notice;
  List<AiPlaylist> _saved = const [];

  @override
  void initState() {
    super.initState();
    _saved = AiPlaylistService.loadSaved();
  }

  @override
  void dispose() {
    _waitTimer?.cancel();
    _themeController.dispose();
    super.dispose();
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _generate() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _waitSeconds = 0;
      _notice = null;
    });
    _cancelToken = CancelToken();
    _waitTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _waitSeconds++);
    });
    try {
      final result = await AiPlaylistService.generate(
        theme: _themeController.text,
        mood: _mood,
        durationLabel: _duration,
        cancelToken: _cancelToken,
      );
      if (!mounted) return;
      setState(() {
        _current = result.playlist;
        _notice = result.notice;
      });
      if (result.playlist.cards.isEmpty) {
        _toast(S.t('真实数据源里没找到匹配的作品，换个说法试试'));
      }
    } on AiAssistantException catch (e) {
      if (!mounted) return;
      _toast(switch (e.kind) {
        AiAssistantErrorKind.cancelled => S.t('已取消生成'),
        AiAssistantErrorKind.quota => S.t(
          e.quotaMessageKey ?? kAiQuotaMessageKey,
        ),
        AiAssistantErrorKind.notConfigured => S.t('AI 助手还没配置好，去设置里填自己的 key'),
        AiAssistantErrorKind.timeout => S.t('AI 响应超时，请重试'),
        AiAssistantErrorKind.http => S.f('AI 服务返回错误（{}），请稍后再试', [e.detail]),
        _ => S.t('连不上 AI 服务，请检查网络后重试'),
      });
    } catch (_) {
      _toast(S.t('连不上 AI 服务，请检查网络后重试'));
    } finally {
      _waitTimer?.cancel();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveCurrent() async {
    final current = _current;
    if (current == null || current.cards.isEmpty) return;
    final all = await AiPlaylistService.saveOne(current);
    if (!mounted) return;
    setState(() => _saved = all);
    _toast(S.t('片单已保存到本机'));
  }

  Future<void> _export(AiPlaylist playlist) async {
    await Clipboard.setData(ClipboardData(text: playlistExportText(playlist)));
    _toast(S.t('片单已复制，可粘贴分享'));
  }

  Future<void> _deleteSaved(AiPlaylist playlist) async {
    final all = await AiPlaylistService.deleteOne(playlist.id);
    if (!mounted) return;
    setState(() => _saved = all);
  }

  Future<void> _openCard(AiCard card) async {
    switch (card.zone) {
      case AiZone.anime:
        if (card.bangumiItem != null) {
          context.pushNamed('/info/', arguments: card.bangumiItem);
        } else {
          context.pushNamed(
            '/search/',
            arguments: Uri(
              path: '/search/',
              queryParameters: {'query': card.title},
            ).toString(),
          );
        }
      case AiZone.manga:
        if (card.mangaItem != null) {
          context.pushNamed('/manga/detail', arguments: card.mangaItem);
        } else {
          context.pushNamed('/manga/search', arguments: card.title);
        }
      case AiZone.novel:
        if (card.novelItem != null) {
          context.pushNamed('/novel/detail', arguments: card.novelItem);
        } else {
          context.pushNamed('/novel/search', arguments: card.title);
        }
      case AiZone.film:
        if (card.filmItem == null && card.tmdbWork == null) {
          context.pushNamed('/film/search', arguments: card.title);
          return;
        }
        final item = await AiAssistantService.resolveFilmCard(card);
        if (!mounted) return;
        if (item != null) {
          openFilmDetail(context, item);
        } else {
          context.pushNamed('/film/search', arguments: card.title);
        }
    }
  }

  Widget _chips(
    List<String> options,
    String selected,
    ValueChanged<String> onPick,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final option in options)
          ChoiceChip(
            label: Text(S.t(option)),
            selected: selected == option,
            onSelected: (_) =>
                setState(() => onPick(selected == option ? '' : option)),
          ),
      ],
    );
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('AI 片单生成器'), builder: _buildGuarded);

  Widget _buildGuarded(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(S.t('AI 片单生成器'))),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(S.t('说主题、心情和能看多久，AI 按真实数据源生成片单；查不到的作品不会硬编。')),
              const SizedBox(height: 12),
              TextField(
                controller: _themeController,
                decoration: InputDecoration(
                  labelText: S.t('主题（可选）'),
                  hintText: S.t('例如：太空歌剧 / 校园日常 / 悬疑推理'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Text(S.t('心情'), style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              _chips(kPlaylistMoods, _mood, (v) => _mood = v),
              const SizedBox(height: 12),
              Text(S.t('时长'), style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              _chips(kPlaylistDurations, _duration, (v) => _duration = v),
              const SizedBox(height: 16),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _generate,
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: Text(
                      _busy
                          ? S.f('AI 生成中…已等待 {} 秒', [_waitSeconds])
                          : S.t('生成片单'),
                    ),
                  ),
                  if (_busy)
                    TextButton(
                      onPressed: () => _cancelToken?.cancel(),
                      child: Text(S.t('取消')),
                    ),
                ],
              ),
              if (_notice != null) ...[
                const SizedBox(height: 8),
                Text(S.t(_notice!)),
              ],
              if (_current != null) ...[
                const Divider(height: 32),
                PlaylistSection(
                  playlist: _current!,
                  onOpenCard: _openCard,
                  onExport: () => _export(_current!),
                  onPoster: () =>
                      showPlaylistPoster(context, playlist: _current!),
                  onSave: _saveCurrent,
                ),
              ],
              if (_saved.isNotEmpty) ...[
                const Divider(height: 32),
                Text(
                  S.t('已保存的片单'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final playlist in _saved)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(playlist.name),
                    subtitle: Text(S.f('共 {} 部', [playlist.cards.length])),
                    children: [
                      PlaylistSection(
                        playlist: playlist,
                        onOpenCard: _openCard,
                        onExport: () => _export(playlist),
                        onPoster: () =>
                            showPlaylistPoster(context, playlist: playlist),
                        onDelete: () => _deleteSaved(playlist),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
