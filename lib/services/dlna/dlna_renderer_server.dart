import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:anikumo/services/dlna/dlna_content_directory.dart';
import 'package:anikumo/services/dlna/dlna_renderer.dart';
import 'package:anikumo/services/logging/logger.dart';

/// B327 #17: DLNA MediaRenderer (cast receiver) on `dart:io`
/// only, mirroring the B320 media server structure. Announces
/// over SSDP, serves `/rendererDesc.xml`, AVTransport SCPD and
/// SOAP control (SetAVTransportURI / Play / Pause / Stop / Seek /
/// Get*Info). Playback itself lives in the receiver page, which
/// listens to [commands] and reports state back through
/// [reportState]. Default off; started from settings.
class DlnaRendererServer {
  DlnaRendererServer._();

  static final DlnaRendererServer instance = DlnaRendererServer._();

  final StreamController<DlnaRendererCommand> _commands =
      StreamController<DlnaRendererCommand>.broadcast();

  /// Commands pushed by senders (phone/TV cast apps).
  Stream<DlnaRendererCommand> get commands => _commands.stream;

  /// Bumped whenever running state or the current title changes,
  /// so the settings tile can refresh its status line.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  HttpServer? _http;
  RawDatagramSocket? _ssdp;
  StreamSubscription<RawSocketEvent>? _ssdpSub;
  Timer? _announceTimer;
  String _host = '127.0.0.1';
  int _port = 0;
  bool _running = false;

  String currentUri = '';
  String currentTitle = '';
  String transportState = 'NO_MEDIA_PRESENT';
  Duration position = Duration.zero;
  Duration duration = Duration.zero;

  /// B351 (#10): last known receiver volume 0–100 and mute
  /// state, for GetVolume/GetMute replies. The receiver
  /// page reports real player volume back through
  /// [reportState]; senders set it via RenderingControl.
  int volume = 100;
  bool muted = false;

  bool get isRunning => _running;
  int get port => _port;
  String get baseUrl => 'http://$_host:$_port';

  /// Called by the receiver page as playback progresses.
  void reportState({
    String? state,
    Duration? position,
    Duration? duration,
    int? volume,
    bool? muted,
  }) {
    if (state != null) transportState = state;
    if (position != null) this.position = position;
    if (duration != null) this.duration = duration;
    if (volume != null) this.volume = clampDlnaVolume(volume);
    if (muted != null) this.muted = muted;
  }

  Future<bool> start({int preferredPort = 8098}) async {
    if (_running) return true;
    try {
      _host = await _resolveLanHost();
      HttpServer server;
      try {
        server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
      } catch (_) {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      _http = server;
      _port = server.port;
      _running = true;
      server.listen((request) {
        unawaited(_handle(request));
      }, onError: (_) {});
      await _startSsdp();
      revision.value++;
      return true;
    } catch (e) {
      AnikumoLogger().w('DLNA renderer: start failed', error: e);
      await stop();
      return false;
    }
  }

  Future<void> stop() async {
    _running = false;
    _announceTimer?.cancel();
    _announceTimer = null;
    await _ssdpSub?.cancel();
    _ssdpSub = null;
    _ssdp?.close();
    _ssdp = null;
    final server = _http;
    _http = null;
    _port = 0;
    transportState = 'NO_MEDIA_PRESENT';
    try {
      await server?.close(force: true);
    } catch (_) {}
    revision.value++;
  }

  static Future<String> _resolveLanHost() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      return pickLanAddress([
        for (final iface in interfaces)
          for (final addr in iface.addresses) addr.address,
      ]);
    } catch (_) {
      return '127.0.0.1';
    }
  }

  Future<void> _startSsdp() async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        1900,
        reuseAddress: true,
      );
      socket.broadcastEnabled = true;
      socket.multicastHops = 4;
      try {
        socket.joinMulticast(InternetAddress('239.255.255.250'));
      } catch (_) {}
      _ssdp = socket;
      _ssdpSub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        final message = utf8.decode(datagram.data, allowMalformed: true);
        if (!isRendererMsearch(message)) return;
        final st = ssdpSearchTarget(message);
        try {
          socket.send(
            utf8.encode(buildRendererSearchResponse(
              location: '$baseUrl/rendererDesc.xml',
              st: st == 'ssdp:all' ? kDlnaRendererDeviceType : st,
            )),
            datagram.address,
            datagram.port,
          );
        } catch (_) {}
      }, onError: (_) {});
      _announce();
      _announceTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _announce(),
      );
    } catch (e) {
      // Port 1900 may be owned by the media server; HTTP still runs
      // and senders that already know the address can push.
      AnikumoLogger().w('DLNA renderer: SSDP unavailable', error: e);
    }
  }

  void _announce() {
    final socket = _ssdp;
    if (socket == null) return;
    try {
      socket.send(
        utf8.encode(
          buildRendererSsdpNotify(location: '$baseUrl/rendererDesc.xml'),
        ),
        InternetAddress('239.255.255.250'),
        1900,
      );
    } catch (_) {}
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (path == '/rendererDesc.xml') {
        return await _text(
          request,
          buildRendererDeviceDescription(baseUrl: baseUrl),
        );
      }
      if (path == '/AVTransport/scpd.xml') {
        return await _text(request, buildAvTransportScpd());
      }
      if (path == '/RenderingControl/scpd.xml') {
        return await _text(request, buildRenderingControlScpd());
      }
      if (path == '/AVTransport/control') {
        return await _handleSoap(request);
      }
      if (path == '/RenderingControl/control') {
        return await _handleRenderingControl(request);
      }
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (e) {
      AnikumoLogger().w('DLNA renderer: request failed', error: e);
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _text(HttpRequest request, String body) async {
    request.response.headers
        .set(HttpHeaders.contentTypeHeader, 'text/xml; charset="utf-8"');
    request.response.write(body);
    await request.response.close();
  }

  Future<void> _handleSoap(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final command = parseAvTransportSoap(body);
    switch (command.action) {
      case DlnaRendererAction.setUri:
        if (command.uri.isEmpty) {
          request.response.statusCode = 500;
          return await _text(request, buildSoapFault('empty URI'));
        }
        currentUri = command.uri;
        currentTitle = command.title;
        transportState = 'STOPPED';
        _commands.add(command);
        revision.value++;
        return await _text(request, buildAvTransportResponse('SetAVTransportURI'));
      case DlnaRendererAction.play:
        transportState = 'PLAYING';
        _commands.add(command);
        return await _text(request, buildAvTransportResponse('Play'));
      case DlnaRendererAction.pause:
        transportState = 'PAUSED_PLAYBACK';
        _commands.add(command);
        return await _text(request, buildAvTransportResponse('Pause'));
      case DlnaRendererAction.stop:
        transportState = 'STOPPED';
        _commands.add(command);
        return await _text(request, buildAvTransportResponse('Stop'));
      case DlnaRendererAction.seek:
        _commands.add(command);
        return await _text(request, buildAvTransportResponse('Seek'));
      case DlnaRendererAction.getTransportInfo:
        return await _text(
          request,
          buildAvTransportResponse(
            'GetTransportInfo',
            '<CurrentTransportState>$transportState</CurrentTransportState>'
                '<CurrentTransportStatus>OK</CurrentTransportStatus>'
                '<CurrentSpeed>1</CurrentSpeed>',
          ),
        );
      case DlnaRendererAction.getPositionInfo:
        return await _text(
          request,
          buildAvTransportResponse(
            'GetPositionInfo',
            '<Track>1</Track>'
                '<TrackDuration>${formatDlnaTime(duration)}</TrackDuration>'
                '<TrackURI>${dlnaEscapeXml(currentUri)}</TrackURI>'
                '<RelTime>${formatDlnaTime(position)}</RelTime>'
                '<AbsTime>${formatDlnaTime(position)}</AbsTime>',
          ),
        );
      case DlnaRendererAction.getMediaInfo:
        return await _text(
          request,
          buildAvTransportResponse(
            'GetMediaInfo',
            '<NrTracks>1</NrTracks>'
                '<MediaDuration>${formatDlnaTime(duration)}</MediaDuration>'
                '<CurrentURI>${dlnaEscapeXml(currentUri)}</CurrentURI>',
          ),
        );
      case DlnaRendererAction.unknown:
      case DlnaRendererAction.setVolume:
      case DlnaRendererAction.getVolume:
      case DlnaRendererAction.setMute:
      case DlnaRendererAction.getMute:
        request.response.statusCode = 500;
        return await _text(request, buildSoapFault('unknown action'));
    }
  }

  /// B351 (#10): RenderingControl volume/mute — stored for
  /// Get* replies and dispatched to the receiver page,
  /// which applies them to the real player.
  Future<void> _handleRenderingControl(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final command = parseRenderingControlSoap(body);
    switch (command.action) {
      case DlnaRendererAction.setVolume:
        final target = command.volume;
        if (target == null) {
          request.response.statusCode = 500;
          return await _text(request, buildSoapFault('bad volume'));
        }
        volume = target;
        if (target > 0) muted = false;
        _commands.add(command);
        return await _text(request, buildRenderingControlResponse('SetVolume'));
      case DlnaRendererAction.getVolume:
        return await _text(
          request,
          buildRenderingControlResponse(
            'GetVolume',
            '<CurrentVolume>$volume</CurrentVolume>',
          ),
        );
      case DlnaRendererAction.setMute:
        muted = command.muted ?? false;
        _commands.add(command);
        return await _text(request, buildRenderingControlResponse('SetMute'));
      case DlnaRendererAction.getMute:
        return await _text(
          request,
          buildRenderingControlResponse(
            'GetMute',
            '<CurrentMute>${muted ? 1 : 0}</CurrentMute>',
          ),
        );
      default:
        request.response.statusCode = 500;
        return await _text(request, buildSoapFault('unknown action'));
    }
  }
}
