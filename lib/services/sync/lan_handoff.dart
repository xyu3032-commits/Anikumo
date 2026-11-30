import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/pages/video/video_playback_args.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/sync/lan_transfer.dart';

/// Batch 289 (#7): cross-device playback handoff over
/// the LAN.
///
/// Same shape as the batch-284 LAN backup transfer:
/// the sending device serves a tiny JSON payload from
/// a throwaway [HttpServer] behind a one-time token;
/// the receiving device scans the QR code (or types
/// the address), fetches the payload, asks the user to
/// confirm, and only then resolves playback through
/// the normal HistoryPlaybackService path with the
/// payload's episode + position as the explicit start
/// point. There is deliberately no always-on listener:
/// the receiver pulls on demand, exactly like the
/// backup receive flow, so nothing new idles in the
/// background.
///
/// Safety rails mirror the backup transfer: one-time
/// token (the server closes after one fetch), a
/// five-minute lifetime, a wrong token gets a 403,
/// and only the one handoff path is served.
const String kLanHandoffPath = '/anikumo-handoff';
const Duration kLanHandoffLifetime = Duration(minutes: 5);
const String kLanHandoffKind = 'anikumo-handoff';
const int kLanHandoffVersion = 1;

/// One playback stopping point, addressed to another
/// device: which work, which episode, how far in.
class LanHandoffPayload {
  const LanHandoffPayload({
    required this.bangumiId,
    required this.name,
    required this.nameCn,
    required this.image,
    required this.adapterName,
    required this.lastSrc,
    required this.entryKind,
    required this.episodePageUrl,
    required this.episode,
    required this.episodeName,
    required this.positionSeconds,
  });

  final int bangumiId;
  final String name;
  final String nameCn;
  final String image;

  /// The sender's playback source (plugin) name and
  /// the source-side work address; the receiver needs
  /// the same source installed to resolve the stream.
  final String adapterName;
  final String lastSrc;
  final String entryKind;
  final String episodePageUrl;

  final int episode;
  final String episodeName;
  final int positionSeconds;

  String get title => nameCn.isNotEmpty ? nameCn : name;

  Map<String, Object?> toJson() => {
        'kind': kLanHandoffKind,
        'v': kLanHandoffVersion,
        'bangumiId': bangumiId,
        'name': name,
        'nameCn': nameCn,
        'image': image,
        'adapterName': adapterName,
        'lastSrc': lastSrc,
        'entryKind': entryKind,
        'episodePageUrl': episodePageUrl,
        'episode': episode,
        'episodeName': episodeName,
        'positionSeconds': positionSeconds,
      };
}

String encodeLanHandoff(LanHandoffPayload payload) =>
    jsonEncode(payload.toJson());

/// Parses a fetched payload body. Returns null for
/// anything that is not a well-formed handoff: wrong
/// kind/version, missing or non-positive work/episode
/// ids. A negative position is clamped to 0 rather
/// than rejected — the sender's clock is not worth
/// failing the whole handoff over.
LanHandoffPayload? decodeLanHandoff(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    if (decoded['kind'] != kLanHandoffKind) return null;
    if (decoded['v'] != kLanHandoffVersion) return null;
    final bangumiId = decoded['bangumiId'];
    final episode = decoded['episode'];
    final position = decoded['positionSeconds'];
    if (bangumiId is! int || bangumiId <= 0) return null;
    if (episode is! int || episode <= 0) return null;
    if (position is! int) return null;
    String text(String key) {
      final value = decoded[key];
      return value is String ? value : '';
    }

    return LanHandoffPayload(
      bangumiId: bangumiId,
      name: text('name'),
      nameCn: text('nameCn'),
      image: text('image'),
      adapterName: text('adapterName'),
      lastSrc: text('lastSrc'),
      entryKind: HistoryEntryKind.normalize(text('entryKind')),
      episodePageUrl: text('episodePageUrl'),
      episode: episode,
      episodeName: text('episodeName'),
      positionSeconds: position < 0 ? 0 : position,
    );
  } catch (_) {
    return null;
  }
}

/// The payload for a history record: its last watched
/// episode and that episode's stored position.
LanHandoffPayload lanHandoffFromHistory(History history) {
  final episode = history.lastWatchEpisode;
  final progress = history.progresses[episode]?.progress;
  return LanHandoffPayload(
    bangumiId: history.bangumiItem.id,
    name: history.bangumiItem.name,
    nameCn: history.bangumiItem.nameCn,
    image: history.bangumiItem.images['large'] ?? '',
    adapterName: history.adapterName,
    lastSrc: history.lastSrc,
    entryKind: HistoryEntryKind.normalize(history.entryKind),
    episodePageUrl: history.episodePageUrl,
    episode: episode,
    episodeName: history.lastWatchEpisodeName,
    positionSeconds: progress?.inSeconds ?? 0,
  );
}

/// A minimal in-memory [History] built from a payload,
/// for receivers that have no local record of the
/// work: HistoryPlaybackService only needs the work
/// identity, the adapter name and the source address
/// to resolve the stream; the episode/position are
/// applied separately from the payload itself.
History buildHandoffHistory(LanHandoffPayload payload) {
  final item = BangumiItem(
    id: payload.bangumiId,
    type: 2,
    name: payload.name,
    nameCn: payload.nameCn,
    summary: '',
    airDate: '',
    airWeekday: 0,
    rank: 0,
    images: payload.image.isEmpty ? {} : {'large': payload.image},
    tags: const [],
    alias: const [],
    ratingScore: 0,
    votes: 0,
    votesCount: const [],
    info: '',
  );
  final history = History(
    item,
    payload.episode,
    payload.adapterName,
    DateTime.now(),
    payload.lastSrc,
    payload.episodeName,
    entryKind: payload.entryKind,
    episodePageUrl: payload.episodePageUrl,
  );
  history.progresses = {
    payload.episode: Progress(
      payload.episode,
      0,
      payload.positionSeconds * 1000,
    ),
  };
  return history;
}

/// Which history the receiver resolves playback
/// from: a local record of the same work wins (its
/// catalogue data is complete and its source is known
/// to work on this device — a same-adapter record
/// wins over a different-adapter one); only when the
/// work is unknown locally is the payload's own
/// record materialized. Pure — unit-tested.
History resolveHandoffHistory(
  LanHandoffPayload payload,
  Iterable<History> localHistories,
) {
  History? byId;
  for (final history in localHistories) {
    if (history.bangumiItem.id != payload.bangumiId) continue;
    if (history.adapterName == payload.adapterName) return history;
    byId ??= history;
  }
  return byId ?? buildHandoffHistory(payload);
}

/// Applies the payload's episode + position to
/// resolved online playback args as the explicit
/// start point (the video page honors an explicit
/// pick over history resume, offset included).
/// Offline args pass through untouched — the offline
/// resolver already pins its own episode. Pure.
VideoPlaybackArgs applyHandoffStart(
  VideoPlaybackArgs args,
  LanHandoffPayload payload,
) {
  if (args is! OnlineVideoPlaybackArgs) return args;
  return OnlineVideoPlaybackArgs(
    bangumiItem: args.bangumiItem,
    plugin: args.plugin,
    title: args.title,
    src: args.src,
    roads: args.roads,
    initialEpisode: payload.episode,
    initialRoad: args.initialRoad,
    initialOffsetSeconds: payload.positionSeconds,
    externalPlayback: args.externalPlayback,
    onProgress: args.onProgress,
    externalSourceSwitcher: args.externalSourceSwitcher,
    externalReviews: args.externalReviews,
  );
}

/// Where a receiver can fetch one handoff payload.
class LanHandoffEndpoint {
  const LanHandoffEndpoint({
    required this.host,
    required this.port,
    required this.token,
  });

  final String host;
  final int port;
  final String token;

  Uri get uri => Uri(
        scheme: 'http',
        host: host,
        port: port,
        path: kLanHandoffPath,
        queryParameters: {'token': token},
      );

  /// The QR-code payload: the fetch URL itself.
  String get payload => uri.toString();
}

/// Parses a scanned/pasted handoff payload back into
/// an endpoint, or null when [raw] is not one of ours.
LanHandoffEndpoint? parseLanHandoffEndpoint(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.scheme != 'http') return null;
  if (uri.path != kLanHandoffPath) return null;
  if (uri.host.isEmpty || uri.port <= 0) return null;
  final token = uri.queryParameters['token'];
  if (token == null || token.isEmpty) return null;
  return LanHandoffEndpoint(host: uri.host, port: uri.port, token: token);
}

/// Parses the manual receive form: [addressText] may
/// be the full payload URL, or a bare `host[:port]`
/// combined with a separately typed [tokenText].
/// Mirrors the backup transfer's parser.
LanHandoffEndpoint? parseLanHandoffAddressInput(
  String addressText,
  String tokenText,
) {
  final fromPayload = parseLanHandoffEndpoint(addressText);
  if (fromPayload != null) return fromPayload;
  final token = tokenText.trim();
  if (token.isEmpty) return null;
  var hostPort = addressText.trim();
  if (hostPort.isEmpty) return null;
  if (hostPort.contains('://')) {
    final uri = Uri.tryParse(hostPort);
    if (uri == null || uri.host.isEmpty || uri.port <= 0) return null;
    return LanHandoffEndpoint(host: uri.host, port: uri.port, token: token);
  }
  final colon = hostPort.lastIndexOf(':');
  var host = hostPort;
  var port = 0;
  if (colon > 0) {
    host = hostPort.substring(0, colon);
    port = int.tryParse(hostPort.substring(colon + 1)) ?? 0;
  }
  if (host.isEmpty || port <= 0) return null;
  return LanHandoffEndpoint(host: host, port: port, token: token);
}

/// The one-shot sending server. Create with [start],
/// show [endpoint] to the user, and [close] when done
/// — it also closes itself after one fetch or when
/// [lifetime] runs out.
class LanHandoffServer {
  LanHandoffServer._(this._server, this.token, this.endpoint, this._body);

  final HttpServer _server;
  final String token;
  final LanHandoffEndpoint endpoint;
  final Uint8List _body;
  Timer? _timer;
  bool _closed = false;

  bool get isClosed => _closed;

  static Future<LanHandoffServer> start({
    required LanHandoffPayload payload,
    Duration lifetime = kLanHandoffLifetime,
    InternetAddress? address,
    String? token,
  }) async {
    final effectiveToken = token ?? generateLanToken();
    final server = await HttpServer.bind(
      address ?? InternetAddress.anyIPv4,
      0,
    );
    final boundToAny = address == null ||
        address.address == InternetAddress.anyIPv4.address ||
        address.address == InternetAddress.anyIPv6.address;
    final String host;
    if (!boundToAny) {
      host = address.address;
    } else {
      String? picked;
      try {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        );
        picked = pickLanIpv4([
          for (final iface in interfaces)
            for (final addr in iface.addresses) addr.address,
        ]);
      } catch (_) {
        picked = null;
      }
      host = picked ?? InternetAddress.loopbackIPv4.address;
    }
    final endpoint = LanHandoffEndpoint(
      host: host,
      port: server.port,
      token: effectiveToken,
    );
    final transfer = LanHandoffServer._(
      server,
      effectiveToken,
      endpoint,
      Uint8List.fromList(utf8.encode(encodeLanHandoff(payload))),
    );
    transfer._timer = Timer(lifetime, () {
      AnikumoLogger().i('LanHandoff: lifetime expired, closing');
      unawaited(transfer.close());
    });
    server.listen((request) {
      unawaited(transfer._handle(request));
    });
    return transfer;
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (request.method != 'GET' || request.uri.path != kLanHandoffPath) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      if (!isValidLanToken(request.uri.queryParameters['token'], token)) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      request.response.headers.contentType =
          ContentType.json;
      request.response.add(_body);
      await request.response.close();
      // One-time: the token dies with this fetch.
      unawaited(close());
    } catch (e) {
      AnikumoLogger().w('LanHandoff: request failed', error: e);
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _timer = null;
    try {
      await _server.close(force: true);
    } catch (_) {}
  }
}

abstract final class LanHandoffClient {
  /// Fetches and decodes the payload behind
  /// [endpoint]; throws [LanTransferException] on any
  /// transport or format failure.
  static Future<LanHandoffPayload> fetch(
    LanHandoffEndpoint endpoint, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(endpoint.uri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw LanTransferException('HTTP ${response.statusCode}');
      }
      final body = await response.transform(utf8.decoder).join();
      final payload = decodeLanHandoff(body);
      if (payload == null) {
        throw const LanTransferException('not a handoff payload');
      }
      return payload;
    } on LanTransferException {
      rethrow;
    } catch (e) {
      throw LanTransferException('$e');
    } finally {
      client.close(force: true);
    }
  }
}
