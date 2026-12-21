import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anikumo/services/social/watch_room.dart';

/// Batch 335 (#34): LAN transport for the watch room —
/// the host's throwaway HTTP server and the guest's
/// polling client. See watch_room.dart for the model
/// and the disclosed polling-delay downgrade.

/// The host side: a throwaway LAN HTTP server guarded by
/// the room code. Stopping closes it; nothing idles.
class WatchRoomHost {
  HttpServer? _server;
  String _code = '';
  int _nextSeq = 1;
  final WatchRoomLog log = WatchRoomLog();

  /// Called with every accepted event (host UI + apply).
  void Function(WatchRoomEvent event)? onEvent;

  bool get running => _server != null;
  String get code => _code;
  int get port => _server?.port ?? 0;

  Future<bool> start() async {
    if (_server != null) return true;
    try {
      _code = mintRoomCode();
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server!.listen(_handle);
      return true;
    } catch (_) {
      _server = null;
      return false;
    }
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _code = '';
  }

  /// Stamps and stores a locally-created event.
  WatchRoomEvent publish(WatchRoomEvent event) {
    final stamped = event.withSeq(_nextSeq++);
    log.ingest([stamped]);
    onEvent?.call(stamped);
    return stamped;
  }

  bool _authorized(HttpRequest request) =>
      normalizeRoomCode(request.uri.queryParameters['code'] ?? '') == _code &&
      _code.isNotEmpty;

  Future<void> _handle(HttpRequest request) async {
    try {
      if (!_authorized(request)) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      if (request.method == 'GET' && request.uri.path == '/room/events') {
        final since =
            int.tryParse(request.uri.queryParameters['since'] ?? '') ?? 0;
        final body = encodeWatchRoomEvents([
          for (final event in log.events)
            if (event.seq > since) event,
        ]);
        request.response.headers.contentType = ContentType.json;
        request.response.write(body);
        await request.response.close();
        return;
      }
      if (request.method == 'POST' && request.uri.path == '/room/send') {
        final bytes = await request.fold<List<int>>(
          <int>[],
          (all, chunk) => all..addAll(chunk),
        );
        if (bytes.length > 65536) {
          request.response.statusCode = HttpStatus.requestEntityTooLarge;
          await request.response.close();
          return;
        }
        final event = WatchRoomEvent.fromJson(jsonDecode(utf8.decode(bytes)));
        if (event == null) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        final stamped = publish(event);
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(stamped.toJson()));
        await request.response.close();
        return;
      }
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  /// First non-loopback IPv4 address, for the guest.
  static Future<String?> lanAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) return addr.address;
        }
      }
    } catch (_) {}
    return null;
  }
}

/// The guest side: poll for events, post chat/commands.
class WatchRoomClient {
  WatchRoomClient({required this.host, required this.port, required this.code});

  final String host;
  final int port;
  final String code;
  final WatchRoomLog log = WatchRoomLog();

  Uri _uri(String path, [Map<String, String> query = const {}]) => Uri(
    scheme: 'http',
    host: host,
    port: port,
    path: path,
    queryParameters: {'code': code, ...query},
  );

  Future<List<WatchRoomEvent>> poll() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(_uri('/room/events', {'since': '${log.lastSeq}'}))
          .timeout(const Duration(seconds: 8));
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw const WatchRoomException('poll');
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      return log.ingest(decodeWatchRoomEvents(body));
    } finally {
      client.close(force: true);
    }
  }

  Future<void> send(WatchRoomEvent event) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .postUrl(_uri('/room/send'))
          .timeout(const Duration(seconds: 8));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(event.toJson()));
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      await response.drain<void>().timeout(const Duration(seconds: 8));
      if (response.statusCode != HttpStatus.ok) {
        throw const WatchRoomException('send');
      }
    } finally {
      client.close(force: true);
    }
  }
}

class WatchRoomException implements Exception {
  const WatchRoomException(this.stage);
  final String stage;

  @override
  String toString() => 'WatchRoomException($stage)';
}
