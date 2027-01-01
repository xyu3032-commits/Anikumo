import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:anikumo/services/dlna/dlna_browse.dart';
import 'package:anikumo/services/dlna/dlna_content_directory.dart';
import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/logging/logger.dart';

/// B320 #2: read-only DLNA/UPnP media server on `dart:io` only (no
/// native plugin). Announces over SSDP and serves `/rootDesc.xml`,
/// `/ContentDirectory/scpd.xml`, `/ContentDirectory/control` (SOAP
/// Browse) and `/media/<id>` with HTTP Range. Only folders/files in
/// [DlnaAllowedRoots] are exposed.
class DlnaServer {
  DlnaServer({DlnaAllowedRoots Function()? rootsProvider})
    : _rootsProvider = rootsProvider ?? _defaultRoots;

  static final DlnaServer instance = DlnaServer();

  final DlnaAllowedRoots Function() _rootsProvider;

  HttpServer? _http;
  RawDatagramSocket? _ssdp;
  StreamSubscription<RawSocketEvent>? _ssdpSub;
  Timer? _announceTimer;
  DlnaAllowedRoots _roots = const DlnaAllowedRoots();
  String _host = '127.0.0.1';
  int _port = 0;
  bool _running = false;

  bool get isRunning => _running;
  int get port => _port;
  String get host => _host;

  /// LAN address shown in settings, e.g. `http://192.168.1.5:8099`.
  String get baseUrl => 'http://$_host:$_port';

  /// Exposes only the local video library (registered folders /
  /// imported files) and the app's existing download directory.
  static DlnaAllowedRoots _defaultRoots() {
    LocalVideoLibraryState state;
    try {
      state = LocalVideoLibraryStore().load();
    } catch (_) {
      state = const LocalVideoLibraryState();
    }
    String downloads = '';
    try {
      final dir = Directory(p.join(
        Platform.environment['HOME'] ?? '',
        'Anikumo',
        'downloads',
      ));
      if ((Platform.environment['HOME'] ?? '').isNotEmpty &&
          dir.existsSync()) {
        downloads = dir.path;
      }
    } catch (_) {}
    return DlnaAllowedRoots(
      folders: state.folders,
      importedFiles: state.importedPaths,
      downloadsDirectory: downloads,
    );
  }

  Future<bool> start({
    DlnaAllowedRoots? roots,
    int preferredPort = 8099,
  }) async {
    if (_running) return true;
    try {
      _roots = roots ?? _rootsProvider();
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
      return true;
    } catch (e) {
      AnikumoLogger().w('DLNA: start failed', error: e);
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
    try {
      await server?.close(force: true);
    } catch (_) {}
  }

  static Future<String> _resolveLanHost() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final addresses = [
        for (final iface in interfaces)
          for (final addr in iface.addresses) addr.address,
      ];
      return pickLanAddress(addresses);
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
        if (!isDlnaMsearch(message)) return;
        final response = buildSsdpSearchResponse(
          location: '$baseUrl/rootDesc.xml',
          st: ssdpSearchTarget(message),
        );
        try {
          socket.send(
            utf8.encode(response),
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
      // Port 1900 may already be owned; the HTTP service still runs.
      AnikumoLogger().w('DLNA: SSDP unavailable', error: e);
    }
  }

  void _announce() {
    final socket = _ssdp;
    if (socket == null) return;
    final message = buildSsdpNotifyMessage(location: '$baseUrl/rootDesc.xml');
    try {
      socket.send(
        utf8.encode(message),
        InternetAddress('239.255.255.250'),
        1900,
      );
    } catch (_) {}
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (path == '/rootDesc.xml') {
        return await _text(
          request,
          buildRootDeviceDescription(baseUrl: baseUrl),
          'text/xml; charset="utf-8"',
        );
      }
      if (path == '/ContentDirectory/scpd.xml') {
        return await _text(
          request,
          buildContentDirectoryScpd(),
          'text/xml; charset="utf-8"',
        );
      }
      if (path == '/ContentDirectory/control') {
        return await _handleSoap(request);
      }
      if (path.startsWith('/media/')) {
        return await _handleMedia(request, path.substring('/media/'.length));
      }
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (e) {
      AnikumoLogger().w('DLNA: request failed', error: e);
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _text(HttpRequest request, String body, String type) async {
    request.response.headers.set(HttpHeaders.contentTypeHeader, type);
    request.response.write(body);
    await request.response.close();
  }

  Future<void> _handleSoap(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final objectId = readSoapArgument(body, 'ObjectID') ?? kDlnaRootObjectId;
    final browseFlag =
        readSoapArgument(body, 'BrowseFlag') ?? 'BrowseDirectChildren';
    final startingIndex =
        int.tryParse(readSoapArgument(body, 'StartingIndex') ?? '') ?? 0;

    final entries = await _browseEntries(objectId, browseFlag);
    final total = entries.length;
    final start = startingIndex.clamp(0, total);
    final sliced = entries.skip(start).toList();
    final didl = buildDidlLite(sliced);
    final xml = buildBrowseResponse(
      didlXml: didl,
      totalMatches: total,
      returned: sliced.length,
      startingIndex: start,
    );
    request.response.headers
      ..set(HttpHeaders.contentTypeHeader, 'text/xml; charset="utf-8"')
      ..set('EXT', '')
      ..set('Content-Length', utf8.encode(xml).length.toString());
    request.response.write(xml);
    await request.response.close();
  }

  Future<List<DlnaDidlEntry>> _browseEntries(
    String objectId,
    String browseFlag,
  ) async {
    if (browseFlag.toLowerCase() == 'browsemetadata') {
      return _metadataEntry(objectId);
    }
    if (objectId == kDlnaRootObjectId) {
      return [
        DlnaDidlEntry(
          id: kDlnaLibraryObjectId,
          parentId: kDlnaRootObjectId,
          title: '本地视频',
          isContainer: true,
          childCount: _roots.folders.length + _roots.importedFiles.length,
        ),
        if (_roots.downloadsDirectory.isNotEmpty)
          DlnaDidlEntry(
            id: kDlnaDownloadsObjectId,
            parentId: kDlnaRootObjectId,
            title: '下载',
            isContainer: true,
          ),
      ];
    }
    if (objectId == kDlnaLibraryObjectId) {
      final dirs = <DlnaDirEntry>[
        for (final folder in _roots.folders)
          if (folder.isNotEmpty && Directory(folder).existsSync())
            DlnaDirEntry(
              path: folder,
              name: p.basename(folder),
              isDirectory: true,
            ),
        for (final file in _roots.importedFiles)
          if (File(file).existsSync())
            DlnaDirEntry(
              path: file,
              name: p.basename(file),
              isDirectory: false,
              size: _safeSize(file),
            ),
      ];
      return buildDlnaListingDidl(
        parentId: kDlnaLibraryObjectId,
        baseUrl: baseUrl,
        entries: dirs,
      );
    }
    if (objectId == kDlnaDownloadsObjectId) {
      if (!_roots.allowsDirectory(_roots.downloadsDirectory)) return const [];
      return _listFolder(_roots.downloadsDirectory, kDlnaDownloadsObjectId);
    }
    final folderPath = dlnaPathFromFolderId(objectId);
    if (folderPath != null) {
      if (!_roots.allowsDirectory(folderPath)) return const [];
      return _listFolder(folderPath, objectId);
    }
    return const [];
  }

  List<DlnaDidlEntry> _metadataEntry(String objectId) {
    if (objectId == kDlnaRootObjectId) {
      return const [
        DlnaDidlEntry(
          id: kDlnaRootObjectId,
          parentId: '-1',
          title: kDlnaFriendlyName,
          isContainer: true,
        ),
      ];
    }
    if (objectId == kDlnaLibraryObjectId) {
      return const [
        DlnaDidlEntry(
          id: kDlnaLibraryObjectId,
          parentId: kDlnaRootObjectId,
          title: '本地视频',
          isContainer: true,
        ),
      ];
    }
    if (objectId == kDlnaDownloadsObjectId) {
      return const [
        DlnaDidlEntry(
          id: kDlnaDownloadsObjectId,
          parentId: kDlnaRootObjectId,
          title: '下载',
          isContainer: true,
        ),
      ];
    }
    final folder = dlnaPathFromFolderId(objectId);
    if (folder != null && _roots.allowsDirectory(folder)) {
      return [
        DlnaDidlEntry(
          id: objectId,
          parentId: dlnaFolderObjectId(p.dirname(folder)),
          title: p.basename(folder),
          isContainer: true,
        ),
      ];
    }
    final file = dlnaPathFromFileId(objectId);
    if (file != null && _roots.allowsFile(file)) {
      return [
        DlnaDidlEntry(
          id: objectId,
          parentId: dlnaFolderObjectId(p.dirname(file)),
          title: p.basename(file),
          url: dlnaMediaUrl(baseUrl, file),
          mimeType: dlnaMimeTypeForPath(file),
          size: _safeSize(file),
        ),
      ];
    }
    return const [];
  }

  List<DlnaDidlEntry> _listFolder(String folderPath, String parentId) {
    final entries = <DlnaDirEntry>[];
    try {
      final dir = Directory(folderPath);
      if (!dir.existsSync()) return const [];
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is Directory) {
          entries.add(
            DlnaDirEntry(
              path: entity.path,
              name: p.basename(entity.path),
              isDirectory: true,
            ),
          );
        } else if (entity is File && isLocalVideoFile(entity.path)) {
          entries.add(
            DlnaDirEntry(
              path: entity.path,
              name: p.basename(entity.path),
              isDirectory: false,
              size: _safeSize(entity.path),
            ),
          );
        }
      }
    } catch (e) {
      AnikumoLogger().w('DLNA: folder list failed: $folderPath', error: e);
    }
    return buildDlnaListingDidl(
      parentId: parentId,
      baseUrl: baseUrl,
      entries: entries,
    );
  }

  static int _safeSize(String path) {
    try {
      return File(path).lengthSync();
    } catch (_) {
      return 0;
    }
  }

  Future<void> _handleMedia(HttpRequest request, String rawId) async {
    final id = Uri.decodeComponent(rawId);
    final path = dlnaPathFromFileId(id);
    if (path == null || !_roots.allowsFile(path)) {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }
    final file = File(path);
    if (!file.existsSync()) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final length = file.lengthSync();
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    final mime = dlnaMimeTypeForPath(path);
    request.response.headers
      ..set('Accept-Ranges', 'bytes')
      ..set('transferMode.dlna.org', 'Streaming')
      ..set('contentFeatures.dlna.org', 'DLNA.ORG_OP=01;DLNA.ORG_CI=0');
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring(6).split(',').first.trim();
      final dash = spec.indexOf('-');
      if (dash >= 0) {
        final startText = spec.substring(0, dash).trim();
        final endText = spec.substring(dash + 1).trim();
        var start = int.tryParse(startText) ?? 0;
        var end = int.tryParse(endText) ?? length - 1;
        if (startText.isEmpty && endText.isNotEmpty) {
          final suffix = int.tryParse(endText) ?? 0;
          start = (length - suffix).clamp(0, length - 1);
          end = length - 1;
        }
        start = start.clamp(0, length - 1);
        end = end.clamp(start, length - 1);
        final chunk = end - start + 1;
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers
          ..set(HttpHeaders.contentTypeHeader, mime)
          ..set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$length')
          ..set(HttpHeaders.contentLengthHeader, chunk.toString());
        await request.response.addStream(
          file.openRead(start, end + 1),
        );
        await request.response.close();
        return;
      }
    }
    request.response.headers
      ..set(HttpHeaders.contentTypeHeader, mime)
      ..set(HttpHeaders.contentLengthHeader, length.toString());
    await request.response.addStream(file.openRead());
    await request.response.close();
  }
}
