import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:liuguang_download/liuguang_download.dart' as film_download;

import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/offline_mode_banner.dart';
import 'package:anikumo/modules/download/download_module.dart'
    as anime_download;
import 'package:anikumo/repositories/download_repository.dart';
import 'package:anikumo/services/download/offline_mode.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/film_downloads.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/pages/manga/manga_downloads_page.dart';
import 'package:anikumo/services/novel/novel_downloads.dart';

/// B363 (#58): the offline library — everything already
/// downloaded across the four zones, grouped by zone.
/// Rows jump to each zone's own download page, where
/// playback/reading actually happens.
class OfflineLibraryPage extends StatefulWidget {
  const OfflineLibraryPage({super.key});

  @override
  State<OfflineLibraryPage> createState() => _OfflineLibraryPageState();
}

class _OfflineLibraryPageState extends State<OfflineLibraryPage> {
  bool _loading = true;
  List<(String, String, String)> _anime = const [];
  List<(String, String)> _manga = const [];
  List<(String, String)> _novel = const [];
  List<(String, String)> _film = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final anime = <(String, String, String)>[];
    try {
      for (final record in inject<IDownloadRepository>().getAllRecords()) {
        final done = record.episodes.values
            .where((e) => e.status == anime_download.DownloadStatus.completed)
            .length;
        if (done > 0) {
          anime.add((record.bangumiName, '$done', '/settings/download/'));
        }
      }
    } catch (_) {}
    var manga = <(String, String)>[];
    try {
      final counts = <String, int>{};
      for (final e in await MangaDownloadStore.loadIndex()) {
        counts[e.mangaTitle] = (counts[e.mangaTitle] ?? 0) + 1;
      }
      manga = [for (final e in counts.entries) (e.key, '${e.value}')];
    } catch (_) {}
    var novel = <(String, String)>[];
    try {
      final counts = <String, int>{};
      for (final e in await NovelDownloadStore.loadIndex()) {
        counts[e.bookTitle] = (counts[e.bookTitle] ?? 0) + 1;
      }
      novel = [for (final e in counts.entries) (e.key, '${e.value}')];
    } catch (_) {}
    var film = <(String, String)>[];
    try {
      final manager = await VideoEngineService.instance.downloads();
      final counts = <String, int>{};
      for (final task in manager.tasks) {
        if (task.status != film_download.DownloadStatus.completed) {
          continue;
        }
        final ref = decodeFilmDownloadId(task.id);
        final title = ref?.title ?? task.id;
        counts[title] = (counts[title] ?? 0) + 1;
      }
      film = [for (final e in counts.entries) (e.key, '${e.value}')];
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _anime = anime;
      _manga = manga;
      _novel = novel;
      _film = film;
      _loading = false;
    });
  }

  Widget _section(
    BuildContext context,
    String title,
    List<(String, String)> rows,
    VoidCallback onTap,
    String unitKey,
  ) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        for (final (name, count) in rows)
          ListTile(
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(S.f(unitKey, [count])),
            trailing: const Icon(AnikumoIcons.chevron_right_rounded),
            onTap: onTap,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final empty =
        _anime.isEmpty && _manga.isEmpty && _novel.isEmpty && _film.isEmpty;
    return SettingsDetailScaffold(
      title: Text(S.t('离线库')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                const OfflineModeBanner(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          S.t('离线模式'),
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: OfflineMode.revision,
                        builder: (context, _, _) => Switch(
                          value: OfflineMode.enabled,
                          onChanged: (v) async {
                            await OfflineMode.setEnabled(v);
                            if (mounted) setState(() {});
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(
                    S.t('开启后各区收藏列表只显示已下载内容；这里汇总本机已下载的全部内容。'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (empty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(S.t('还没有已下载内容'), textAlign: TextAlign.center),
                  ),
                _section(
                  context,
                  S.t('动漫'),
                  [for (final (n, c, _) in _anime) (n, c)],
                  () => context.pushNamed('/settings/download/'),
                  '已下载 {} 集',
                ),
                _section(
                  context,
                  S.t('漫画'),
                  _manga,
                  () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const MangaDownloadsPage(),
                    ),
                  ),
                  '已下载 {} 话',
                ),
                _section(
                  context,
                  S.t('小说'),
                  _novel,
                  () => context.pushNamed('/novel/downloads'),
                  '已下载 {} 章',
                ),
                _section(
                  context,
                  S.t('影视'),
                  _film,
                  () => context.pushNamed('/film/downloads'),
                  '已下载 {} 集',
                ),
              ],
            ),
    );
  }
}
