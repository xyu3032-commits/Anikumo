import 'dart:convert';
import 'dart:io';

/// B366 (#71): DLNA media-server browsing client —
/// ContentDirectory Browse over SOAP, DIDL-Lite parsing,
/// and plain HTTP download of a chosen item. Discovery
/// rides dlna_dart (same as casting); everything
/// decidable without a server lives here for tests.

/// One entry from a ContentDirectory listing.
class DlnaMediaEntry {
  const DlnaMediaEntry({
    required this.id,
    required this.parentId,
    required this.title,
    required this.isContainer,
    this.url = '',
    this.mimeType = '',
    this.sizeBytes = 0,
    this.duration = '',
    this.childCount = 0,
  });

  final String id;
  final String parentId;
  final String title;
  final bool isContainer;

  /// Resource URL for items; empty for containers or
  /// items the server exposes without a resource.
  final String url;
  final String mimeType;
  final int sizeBytes;

  /// Server-reported duration text (H:MM:SS), if any.
  final String duration;
  final int childCount;

  bool get isPlayable =>
      !isContainer &&
      url.isNotEmpty &&
      (mimeType.startsWith('video/') ||
          mimeType.startsWith('audio/') ||
          mimeType.isEmpty);
}

/// True when a device description exposes
/// ContentDirectory (a media server we can browse).
/// Pure.
bool hasContentDirectory(Iterable<Object?> serviceIds) =>
    serviceIds.any((id) => '$id'.contains('ContentDirectory'));

String _xmlEscape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _xmlUnescape(String value) => value
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

/// SOAP envelope for ContentDirectory#Browse
/// (BrowseDirectChildren). Pure.
String buildBrowseRequest({
  required String objectId,
  int startingIndex = 0,
  int requestedCount = 200,
}) =>
    '<?xml version="1.0" encoding="utf-8"?>'
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
    's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
    '<s:Body><u:Browse '
    'xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">'
    '<ObjectID>${_xmlEscape(objectId)}</ObjectID>'
    '<BrowseFlag>BrowseDirectChildren</BrowseFlag>'
    '<Filter>*</Filter>'
    '<StartingIndex>$startingIndex</StartingIndex>'
    '<RequestedCount>$requestedCount</RequestedCount>'
    '<SortCriteria></SortCriteria>'
    '</u:Browse></s:Body></s:Envelope>';

String? _tagText(String xml, String name) {
  final match = RegExp(
    '<(?:\\w+:)?$name[^>]*>([\\s\\S]*?)</(?:\\w+:)?$name>',
  ).firstMatch(xml);
  return match?.group(1);
}

String _attr(String tag, String name) {
  final match = RegExp('$name="([^"]*)"').firstMatch(tag);
  return match == null ? '' : _xmlUnescape(match.group(1)!);
}

/// Parses a Browse SOAP response into entries. The DIDL
/// document rides escaped inside the Result tag; bad or empty
/// responses yield an empty list, never a throw. Pure.
List<DlnaMediaEntry> parseBrowseResponse(String soapXml) {
  final result = _tagText(soapXml, 'Result');
  if (result == null || result.trim().isEmpty) return const [];
  return parseDidlLite(_xmlUnescape(result));
}

/// Parses DIDL-Lite containers/items. Pure.
List<DlnaMediaEntry> parseDidlLite(String didl) {
  final entries = <DlnaMediaEntry>[];
  final element = RegExp(r'<(container|item)\b([^>]*)>([\s\S]*?)</\1>');
  for (final match in element.allMatches(didl)) {
    final isContainer = match.group(1) == 'container';
    final attrs = match.group(2)!;
    final body = match.group(3)!;
    final title = _xmlUnescape((_tagText(body, 'title') ?? '').trim());
    if (title.isEmpty) continue;
    var url = '';
    var mime = '';
    var size = 0;
    var duration = '';
    final res = RegExp(r'<res\b([^>]*)>([\s\S]*?)</res>').firstMatch(body);
    if (res != null) {
      url = _xmlUnescape(res.group(2)!.trim());
      final protocol = _attr(res.group(1)!, 'protocolInfo');
      final parts = protocol.split(':');
      if (parts.length >= 3) mime = parts[2];
      size = int.tryParse(_attr(res.group(1)!, 'size')) ?? 0;
      duration = _attr(res.group(1)!, 'duration');
    }
    entries.add(
      DlnaMediaEntry(
        id: _attr(attrs, 'id'),
        parentId: _attr(attrs, 'parentID'),
        title: title,
        isContainer: isContainer,
        url: url,
        mimeType: mime,
        sizeBytes: size,
        duration: duration,
        childCount: int.tryParse(_attr(attrs, 'childCount')) ?? 0,
      ),
    );
  }
  // Folders first, then name order — same shape as the
  // server-side listing TVs get from us.
  entries.sort((a, b) {
    if (a.isContainer != b.isContainer) return a.isContainer ? -1 : 1;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  });
  return entries;
}

/// Total matches reported by a Browse response; null
/// when the server did not say. Pure.
int? parseBrowseTotal(String soapXml) {
  final text = _tagText(soapXml, 'TotalMatches');
  return text == null ? null : int.tryParse(text.trim());
}

/// Safe local file name for a downloaded item: strips
/// path separators and control characters, keeps an
/// extension from the URL when the title lacks one.
/// Pure.
String dlnaDownloadFileName(String title, String url) {
  var name = title.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '_').trim();
  if (name.isEmpty) name = 'dlna-media';
  if (!name.contains('.')) {
    final path = Uri.tryParse(url)?.path ?? '';
    final dot = path.lastIndexOf('.');
    if (dot > path.lastIndexOf('/') && dot < path.length - 1) {
      final ext = path.substring(dot + 1);
      if (ext.length <= 5 && RegExp(r'^[A-Za-z0-9]+$').hasMatch(ext)) {
        name = '$name.$ext';
      }
    }
  }
  return name;
}

/// The browsing client bound to one server's
/// ContentDirectory control URL.
class DlnaMediaClient {
  DlnaMediaClient(this.controlUrl);

  final String controlUrl;

  Future<List<DlnaMediaEntry>> browse(String objectId) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .postUrl(Uri.parse(controlUrl))
          .timeout(const Duration(seconds: 10));
      request.headers.set(
        'SOAPAction',
        '"urn:schemas-upnp-org:service:ContentDirectory:1#Browse"',
      );
      request.headers.contentType = ContentType(
        'text',
        'xml',
        charset: 'utf-8',
      );
      request.write(buildBrowseRequest(objectId: objectId));
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != HttpStatus.ok) {
        throw DlnaBrowseException('http ${response.statusCode}');
      }
      return parseBrowseResponse(body);
    } finally {
      client.close(force: true);
    }
  }

  /// Streams [url] into [destination], reporting bytes
  /// received. Only http/https; a partial file is
  /// removed on failure so it never looks complete.
  static Future<int> download(
    String url,
    File destination, {
    void Function(int received)? onProgress,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const DlnaBrowseException('not http');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    var received = 0;
    try {
      final request = await client.getUrl(uri);
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw DlnaBrowseException('http ${response.statusCode}');
      }
      await destination.parent.create(recursive: true);
      final sink = destination.openWrite();
      try {
        await for (final chunk in response) {
          received += chunk.length;
          sink.add(chunk);
          onProgress?.call(received);
        }
      } finally {
        await sink.close();
      }
      return received;
    } catch (_) {
      try {
        if (await destination.exists()) await destination.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}

class DlnaBrowseException implements Exception {
  const DlnaBrowseException(this.stage);
  final String stage;

  @override
  String toString() => 'DlnaBrowseException($stage)';
}
