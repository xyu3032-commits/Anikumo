import 'dart:io';

import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/player/scene_gif.dart';
import 'package:anikumo/services/player/scene_moments.dart';

/// B361 (#50): 名场面收藏夹 — scene bookmarks saved from
/// the screenshot sheet. A moment is a screenshot plus a
/// timestamp (no real clip/GIF cutting on this platform,
/// and the page says so); delete is per-item confirmed.
class SceneMomentsPage extends StatefulWidget {
  const SceneMomentsPage({super.key});

  @override
  State<SceneMomentsPage> createState() => _SceneMomentsPageState();
}

class _SceneMomentsPageState extends State<SceneMomentsPage> {
  List<SceneMoment> _moments = const [];

  @override
  void initState() {
    super.initState();
    _moments = SceneMomentStore.load();
  }

  Future<void> _delete(SceneMoment moment) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('删除这个名场面？')),
        content: Text('${moment.title} ${moment.episode}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await SceneMomentStore.remove(moment.id);
    // B369 (#9): GIF moments own a file; remove it too.
    await SceneGif.deleteIfOurs(moment.gifPath);
    if (mounted) setState(() => _moments = SceneMomentStore.load());
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('名场面收藏夹'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(S.t('名场面收藏夹'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            S.t('GIF 名场面直接显示动图；截图名场面以截图加时间点保存，截图在截图相册里。'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          const SizedBox(height: 16),
          if (_moments.isEmpty)
            Text(
              S.t('还没有名场面，播放时截图后点「收藏名场面」。'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            )
          else
            for (final moment in _moments)
              Card(
                child: ListTile(
                  // B369 (#9): GIF moments show the animation.
                  leading: moment.gifPath.isNotEmpty &&
                          File(moment.gifPath).existsSync()
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.file(
                            File(moment.gifPath),
                            width: 72,
                            height: 48,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                const Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const Icon(Icons.bookmark_rounded),
                  title: Text(
                    moment.title.isEmpty ? S.t('未命名作品') : moment.title,
                  ),
                  subtitle: Text(
                    '${moment.episode} · ${SceneMomentCodec.formatPosition(moment.positionSeconds)}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded),
                    tooltip: S.t('删除'),
                    onPressed: () => _delete(moment),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
