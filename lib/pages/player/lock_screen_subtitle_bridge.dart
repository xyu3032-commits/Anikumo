import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/player/lock_screen_subtitle.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 314 (#29): invisible bridge between the
/// player's subtitle stream and the lock-screen media
/// line. Paints nothing; while the setting is on it
/// forwards throttled cue text to the audio controller
/// (which republishes it as the media item's artist
/// line), and restores the episode label when the
/// setting flips off or the player page goes away.
class LockScreenSubtitleBridge extends StatefulWidget {
  const LockScreenSubtitleBridge({
    super.key,
    required this.playerController,
    required this.episodeLabel,
  });

  final PlayerController playerController;

  /// Human episode label shown when no cue is on screen.
  final String Function() episodeLabel;

  @override
  State<LockScreenSubtitleBridge> createState() =>
      _LockScreenSubtitleBridgeState();
}

class _LockScreenSubtitleBridgeState extends State<LockScreenSubtitleBridge> {
  final LockScreenSubtitleGate _gate = LockScreenSubtitleGate();
  StreamSubscription<List<String>>? _subscription;
  Timer? _pollTimer;

  bool get _enabled =>
      readSettingOrDefault(SettingsKeys.lockScreenSubtitleEnabled);

  @override
  void initState() {
    super.initState();
    // The setting can flip mid-session from the panel
    // menu; a slow poll picks it up without wiring a
    // settings listener through the whole player.
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _sync());
    _sync();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    unawaited(_subscription?.cancel() ?? Future<void>.value());
    widget.playerController.audioController.setLockScreenSubtitle(null);
    super.dispose();
  }

  void _sync() {
    if (!_enabled) {
      if (_subscription != null) {
        unawaited(_subscription!.cancel());
        _subscription = null;
        _gate.reset();
        widget.playerController.audioController.setLockScreenSubtitle(null);
      }
      return;
    }
    if (_subscription != null) return;
    final player = widget.playerController.playback.mediaPlayer;
    _offer(player?.state.subtitle ?? const []);
    _subscription = player?.stream.subtitle.listen(_offer);
  }

  void _offer(List<String> lines) {
    final text = _gate.offer(
      lines,
      fallback: widget.episodeLabel(),
      now: DateTime.now(),
    );
    if (text != null) {
      widget.playerController.audioController.setLockScreenSubtitle(text);
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
