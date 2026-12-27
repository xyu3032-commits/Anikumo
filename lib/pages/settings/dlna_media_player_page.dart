import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B366 (#71): minimal player for a DLNA media-server
/// item — the server URL streams straight into media_kit,
/// same shape as the cast-receiver page.
class DlnaMediaPlayerPage extends StatefulWidget {
  const DlnaMediaPlayerPage({
    super.key,
    required this.url,
    required this.title,
  });

  final String url;
  final String title;

  @override
  State<DlnaMediaPlayerPage> createState() => _DlnaMediaPlayerPageState();
}

class _DlnaMediaPlayerPageState extends State<DlnaMediaPlayerPage> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      await _player.open(Media(widget.url));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: ImmersivePalette.ink,
          title: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: _failed
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    S.t('播放失败：服务器可能不支持该格式，或已离线'),
                    style: const TextStyle(color: ImmersivePalette.muted),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : Center(
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Video(controller: _controller),
                ),
              ),
      ),
    );
  }
}
