import 'dart:async';

import 'package:dlna_dart/dlna.dart';
import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/cast_dlna.dart';
import 'package:anikumo/utils/format.dart';
import '../../utils/error_message.dart';

/// Batch 309 (#1): DLNA casting with a real control
/// surface. The old dialog only pushed the URL and
/// hoped; this sheet auto-searches on open, says
/// plainly when nothing is found (with the usual
/// causes), and after a successful cast keeps
/// play/pause, seek, volume and stop on the phone.
/// Chromecast is not bundled — the sheet says DLNA
/// only instead of pretending.
Future<void> showCastSheet(
  BuildContext context, {
  required String videoUrl,
  required String title,
  Duration startPosition = Duration.zero,
  // B366 (#70): cast remote extras. Episode switching
  // resolves the new episode locally and returns its
  // castable URL (null = could not); danmaku stays on
  // the phone — renderers cannot draw it.
  int episodeCount = 0,
  int currentEpisode = 0,
  Future<String?> Function(int episode)? onSelectEpisode,
  bool? danmakuOn,
  void Function(bool value)? onToggleDanmaku,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    // B378: player sheets wear the immersive dark theme
    // (colours/theme only; scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _CastSheet(
        videoUrl: videoUrl,
        title: title,
        startPosition: startPosition,
        episodeCount: episodeCount,
        currentEpisode: currentEpisode,
        onSelectEpisode: onSelectEpisode,
        danmakuOn: danmakuOn,
        onToggleDanmaku: onToggleDanmaku,
      ),
    ),
  );
}

class _CastSheet extends StatefulWidget {
  const _CastSheet({
    required this.videoUrl,
    required this.title,
    required this.startPosition,
    required this.episodeCount,
    required this.currentEpisode,
    required this.onSelectEpisode,
    required this.danmakuOn,
    required this.onToggleDanmaku,
  });

  final String videoUrl;
  final String title;
  final Duration startPosition;
  final int episodeCount;
  final int currentEpisode;
  final Future<String?> Function(int episode)? onSelectEpisode;
  final bool? danmakuOn;
  final void Function(bool value)? onToggleDanmaku;

  @override
  State<_CastSheet> createState() => _CastSheetState();
}

class _CastSheetState extends State<_CastSheet> {
  final DLNAManager _searcher = DLNAManager();
  StreamSubscription<Map<String, DLNADevice>>? _subscription;
  List<DLNADevice> _devices = const [];
  bool _searching = true;
  bool _searchFailed = false;

  DLNADevice? _active;
  bool _playing = false;
  bool _busy = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _volume = 50;
  Timer? _poller;
  late int _episode = widget.currentEpisode;
  late bool _danmakuOn = widget.danmakuOn ?? false;

  @override
  void initState() {
    super.initState();
    _startSearch();
  }

  @override
  void dispose() {
    _poller?.cancel();
    _subscription?.cancel();
    _searcher.stop();
    super.dispose();
  }

  Future<void> _startSearch() async {
    setState(() {
      _searching = true;
      _searchFailed = false;
    });
    try {
      final dlna = await _searcher.start();
      await _subscription?.cancel();
      _subscription = dlna.devices.stream.listen((deviceList) {
        if (!mounted) return;
        setState(() {
          _devices = [
            for (final device in deviceList.values)
              if (hasAvTransport(
                device.info.serviceList.map((s) => (s as Map)['serviceId']),
              ))
                device,
          ];
        });
      });
      // Discovery is continuous; after a grace period
      // the empty state stops spinning and explains.
      Timer(const Duration(seconds: 6), () {
        if (mounted) setState(() => _searching = false);
      });
    } catch (e) {
      AnikumoLogger().e('Cast: discovery failed', error: e);
      if (mounted) {
        setState(() {
          _searching = false;
          _searchFailed = true;
        });
      }
    }
  }

  Future<void> _castTo(DLNADevice device) async {
    setState(() => _busy = true);
    try {
      AnikumoDialog.showToast(
        message: S.f('尝试投屏至 {}', [device.info.friendlyName]),
      );
      await device.setUrl(widget.videoUrl, title: widget.title);
      await device.play();
      if (widget.startPosition > const Duration(seconds: 5)) {
        // Best-effort resume; some renderers refuse Seek
        // before the stream is buffered.
        try {
          await device.seek(formatUpnpTime(widget.startPosition));
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _active = device;
        _playing = true;
        _position = widget.startPosition;
      });
      _startPolling(device);
      _refreshVolume(device);
    } catch (e) {
      AnikumoLogger().e('Cast: failed to cast to device', error: e);
      AnikumoDialog.showToast(
        message: S.f('DLNA 异常: {} \n尝试重新进入 DLNA 投屏或切换设备', [friendlyError(e)]),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _polling = false;

  void _startPolling(DLNADevice device) {
    _poller?.cancel();
    _poller = Timer.periodic(const Duration(seconds: 2), (_) async {
      // B348: a renderer slower than the 2 s tick stacked
      // overlapping position queries on a weak network.
      if (!mounted || _active != device || _polling) return;
      _polling = true;
      try {
        final info = parsePositionInfo(await device.position());
        if (!mounted) return;
        setState(() {
          if (info.position != null) _position = info.position!;
          if (info.duration != null) _duration = info.duration!;
        });
      } catch (_) {
        // Transient renderer hiccups keep the last readout.
      } finally {
        _polling = false;
      }
    });
  }

  Future<void> _refreshVolume(DLNADevice device) async {
    try {
      final volume = parseVolume(await device.getVolume());
      if (volume != null && mounted) {
        setState(() => _volume = volume.toDouble());
      }
    } catch (_) {}
  }

  Future<void> _togglePlay() async {
    final device = _active;
    if (device == null || _busy) return;
    setState(() => _busy = true);
    try {
      if (_playing) {
        await device.pause();
      } else {
        await device.play();
      }
      if (mounted) setState(() => _playing = !_playing);
    } catch (e) {
      AnikumoLogger().w('Cast: play/pause failed', error: e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _seekTo(double seconds) async {
    final device = _active;
    if (device == null) return;
    final target = Duration(seconds: seconds.round());
    setState(() => _position = target);
    try {
      await device.seek(formatUpnpTime(target));
    } catch (e) {
      AnikumoLogger().w('Cast: seek failed', error: e);
      AnikumoDialog.showToast(message: S.t('电视不支持拖动进度'));
    }
  }

  Future<void> _setVolume(double value) async {
    final device = _active;
    setState(() => _volume = value);
    if (device == null) return;
    try {
      await device.volume(value.round());
    } catch (e) {
      AnikumoLogger().w('Cast: volume failed', error: e);
    }
  }

  Future<void> _selectEpisode(int episode) async {
    final device = _active;
    final resolve = widget.onSelectEpisode;
    if (device == null || resolve == null || _busy) return;
    setState(() => _busy = true);
    try {
      final url = await resolve(episode);
      if (url == null || url.isEmpty) {
        AnikumoDialog.showToast(message: S.t('这一集无法投屏，已保持当前集'));
        return;
      }
      await device.setUrl(url, title: widget.title);
      await device.play();
      if (!mounted) return;
      setState(() {
        _episode = episode;
        _playing = true;
        _position = Duration.zero;
        _duration = Duration.zero;
      });
    } catch (e) {
      AnikumoLogger().w('Cast: episode switch failed', error: e);
      AnikumoDialog.showToast(message: S.t('切换集数失败，电视仍在播放当前集'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _seekBy(int deltaSeconds) async {
    final target = castSeekTarget(
      position: _position,
      duration: _duration,
      deltaSeconds: deltaSeconds,
    );
    await _seekTo(target.inSeconds.toDouble());
  }

  Future<void> _stop() async {
    final device = _active;
    _poller?.cancel();
    setState(() {
      _active = null;
      _playing = false;
    });
    if (device == null) return;
    try {
      await device.stop();
    } catch (e) {
      AnikumoLogger().w('Cast: stop failed', error: e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = _active;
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
                Row(
                  children: [
                    Text(S.t('远程投屏'), style: theme.textTheme.titleMedium),
                    const Spacer(),
                    if (active == null)
                      IconButton(
                        tooltip: S.t('重新搜索'),
                        onPressed: _startSearch,
                        icon: const Icon(AnikumoIcons.refresh_rounded),
                      ),
                  ],
                ),
                Text(
                  S.t('仅支持 DLNA 设备，电视与手机需在同一局域网'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
                const SizedBox(height: 8),
                if (active != null)
                  _controlView(context, active)
                else if (_devices.isEmpty)
                  _emptyView(context)
                else
                  ListView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      for (final device in _devices)
                        ListTile(
                          leading: const Icon(AnikumoIcons.cast_connected),
                          title: Text(
                            device.info.friendlyName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            _deviceTypeName(device.info.deviceType),
                          ),
                          trailing: _busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : null,
                          onTap: _busy ? null : () => _castTo(device),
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

  Widget _emptyView(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_searching) ...[
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Text(S.t('正在搜索电视…')),
              ] else
                Text(
                  _searchFailed ? S.t('搜索失败') : S.t('没有找到可投屏的电视'),
                  style: theme.textTheme.bodyLarge,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            S.t('请确认：电视已开机并开启 DLNA/投屏功能、与手机连同一 Wi-Fi、路由器未开启 AP 隔离'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          if (!_searching) ...[
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: _startSearch,
              child: Text(S.t('重新搜索')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _controlView(BuildContext context, DLNADevice device) {
    final theme = Theme.of(context);
    final total = _duration.inSeconds.toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(AnikumoIcons.cast_connected),
          title: Text(
            device.info.friendlyName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Row(
          children: [
            Text(durationToString(_position)),
            Expanded(
              child: Slider(
                value: total > 0
                    ? _position.inSeconds.clamp(0, total).toDouble()
                    : 0,
                max: total > 0 ? total : 1,
                onChanged: total > 0 ? _seekTo : null,
              ),
            ),
            Text(durationToString(_duration)),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filledTonal(
              tooltip: _playing ? S.t('暂停') : S.t('播放'),
              onPressed: _busy ? null : _togglePlay,
              icon: Icon(
                _playing
                    ? AnikumoIcons.pause_rounded
                    : AnikumoIcons.play_arrow_rounded,
              ),
            ),
            const SizedBox(width: 16),
            IconButton.filledTonal(
              tooltip: S.t('停止投屏'),
              onPressed: _stop,
              icon: const Icon(AnikumoIcons.stop_rounded),
            ),
          ],
        ),
        Row(
          children: [
            const Icon(AnikumoIcons.volume_up_rounded, size: 20),
            Expanded(
              child: Slider(value: _volume, max: 100, onChanged: _setVolume),
            ),
            SizedBox(
              width: 36,
              child: Text(
                '${_volume.round()}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
        // B366 (#70): remote extras — ±10s, episode
        // picker, phone-side danmaku switch.
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton(
              onPressed: () => _seekBy(-10),
              child: Text(S.t('快退 10 秒')),
            ),
            TextButton(
              onPressed: () => _seekBy(10),
              child: Text(S.t('快进 10 秒')),
            ),
          ],
        ),
        if (widget.onSelectEpisode != null && widget.episodeCount > 1) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: Text(S.t('选集'), style: theme.textTheme.titleSmall),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final ep in castEpisodeTargets(
                  episodeCount: widget.episodeCount,
                  currentEpisode: _episode,
                ))
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('$ep'),
                      selected: ep == _episode,
                      onSelected: _busy ? null : (_) => _selectEpisode(ep),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (widget.onToggleDanmaku != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(S.t('手机弹幕')),
            subtitle: Text(S.t('弹幕只显示在手机上，电视无法渲染弹幕')),
            value: _danmakuOn,
            onChanged: (value) {
              setState(() => _danmakuOn = value);
              widget.onToggleDanmaku?.call(value);
            },
          ),
      ],
    );
  }

  String _deviceTypeName(String deviceType) {
    final parts = deviceType.split(':');
    return parts.length > 3 ? parts[3] : deviceType;
  }
}
