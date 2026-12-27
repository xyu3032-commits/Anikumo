import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:anikumo/services/dlna/dlna_renderer.dart';
import 'package:anikumo/services/dlna/dlna_renderer_server.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// B327 #17: cast-receiver playback page. Pushed automatically
/// when a sender sets a URI while the receiver switch is on;
/// Play/Pause/Stop/Seek commands drive the embedded player and
/// playback state is reported back for Get*Info replies.
class DlnaReceiverPage extends StatefulWidget {
  const DlnaReceiverPage({super.key});

  @override
  State<DlnaReceiverPage> createState() => _DlnaReceiverPageState();
}

class _DlnaReceiverPageState extends State<DlnaReceiverPage> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  StreamSubscription<DlnaRendererCommand>? _sub;
  final List<StreamSubscription<dynamic>> _stateSubs = [];
  String _title = '';
  bool _hasMedia = false;
  // B351 (#10): volume before mute, restored on unmute.
  double _preMuteVolume = 100;

  @override
  void initState() {
    super.initState();
    final server = DlnaRendererServer.instance;
    _title = server.currentTitle;
    _sub = server.commands.listen(_onCommand);
    _stateSubs.add(
      _player.stream.position.listen(
        (p) => server.reportState(position: p),
      ),
    );
    _stateSubs.add(
      _player.stream.duration.listen(
        (d) => server.reportState(duration: d),
      ),
    );
    _stateSubs.add(
      _player.stream.playing.listen(
        (playing) => server.reportState(
          state: playing ? 'PLAYING' : 'PAUSED_PLAYBACK',
        ),
      ),
    );
    // B351 (#10): real player volume feeds GetVolume replies.
    _stateSubs.add(
      _player.stream.volume.listen(
        (v) => server.reportState(
          volume: clampDlnaVolume(v),
          muted: v <= 0,
        ),
      ),
    );
    if (server.currentUri.isNotEmpty) {
      _open(server.currentUri, autoplay: false);
    }
  }

  Future<void> _open(String uri, {required bool autoplay}) async {
    try {
      await _player.open(Media(uri), play: autoplay);
      if (mounted) setState(() => _hasMedia = true);
    } catch (_) {
      DlnaRendererServer.instance.reportState(state: 'STOPPED');
    }
  }

  void _onCommand(DlnaRendererCommand command) {
    switch (command.action) {
      case DlnaRendererAction.setUri:
        if (mounted) setState(() => _title = command.title);
        _open(command.uri, autoplay: false);
      case DlnaRendererAction.play:
        _player.play();
      case DlnaRendererAction.pause:
        _player.pause();
      case DlnaRendererAction.stop:
        _player.pause();
        _player.seek(Duration.zero);
      case DlnaRendererAction.seek:
        final target = command.seekTarget;
        if (target != null) _player.seek(target);
      // B351 (#10): sender volume/mute really drive the
      // receiver player (media_kit volume is 0–100).
      case DlnaRendererAction.setVolume:
        final target = command.volume;
        if (target != null) {
          if (target > 0) _preMuteVolume = target.toDouble();
          _player.setVolume(target.toDouble());
        }
      case DlnaRendererAction.setMute:
        if (command.muted ?? false) {
          final current = _player.state.volume;
          if (current > 0) _preMuteVolume = current;
          _player.setVolume(0);
        } else {
          _player.setVolume(_preMuteVolume > 0 ? _preMuteVolume : 100);
        }
      default:
        break;
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    for (final sub in _stateSubs) {
      sub.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          _title.isEmpty ? S.t('投屏接收') : _title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Center(
        child: _hasMedia
            ? AspectRatio(
                aspectRatio: 16 / 9,
                child: Video(controller: _controller),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cast_connected,
                    size: 64,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      S.t('等待投屏…在同一局域网的设备上选择 Anikumo 即可推送'),
                      style: const TextStyle(color: Colors.white70),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
      ),
      bottomNavigationBar: SafeArea(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: S.t('播放'),
              icon: const Icon(Icons.play_arrow, color: Colors.white),
              onPressed: () => _player.play(),
            ),
            IconButton(
              tooltip: S.t('暂停'),
              icon: const Icon(Icons.pause, color: Colors.white),
              onPressed: () => _player.pause(),
            ),
            IconButton(
              tooltip: S.t('停止'),
              icon: const Icon(Icons.stop, color: Colors.white),
              onPressed: () {
                _player.pause();
                _player.seek(Duration.zero);
              },
            ),
          ],
        ),
      ),
    );
  }
}
