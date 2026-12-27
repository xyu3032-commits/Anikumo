import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anikumo/services/social/watch_room.dart';
import 'package:anikumo/services/social/watch_room_transport.dart';

/// B350 (#6): optional internet relay for the watch room.
///
/// There is no bundled relay server and no embedded
/// credential: the user fills in their own relay base
/// address (self-hosted), and the relay only stores room
/// state. Protocol = the LAN host's endpoints, so any
/// tiny server implementing them works:
///
///   POST {base}/room/send?code=CODE     body: event JSON
///   GET  {base}/room/events?code=CODE&since=N
///        -> JSON list of events with seq > N
///
/// The relay assigns seq numbers; the room code stays the
/// only credential. Polling delay applies as on LAN.

/// Validates/normalizes a user-filled relay base address.
/// Only http/https with a host; trailing slash trimmed.
/// Returns null when unusable.
Uri? parseRelayBase(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(
    trimmed.contains('://') ? trimmed : 'https://$trimmed',
  );
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  return uri.replace(path: uri.path.replaceAll(RegExp(r'/+$'), ''));
}

/// Relay-backed room client; same poll/send shape as the
/// LAN guest so the page treats both uniformly. The room
/// creator uses this too (mint a code, send join, poll).
class WatchRoomRelayClient {
  WatchRoomRelayClient({required this.base, required this.code});

  final Uri base;
  final String code;
  final WatchRoomLog log = WatchRoomLog();

  Uri _uri(String path, [Map<String, String> query = const {}]) => base.replace(
    path: '${base.path}$path',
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
        throw const WatchRoomException('relay-poll');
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
        throw const WatchRoomException('relay-send');
      }
    } finally {
      client.close(force: true);
    }
  }
}
