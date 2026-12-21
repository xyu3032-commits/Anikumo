import 'package:path/path.dart' as p;

/// B320 #2: pure DLNA/UPnP helpers — DIDL-Lite XML, SOAP Browse
/// response, device description and SSDP datagrams. No IO here so
/// the XML shape is unit-testable; [DlnaServer] owns sockets.

const String kDlnaDeviceType =
    'urn:schemas-upnp-org:device:MediaServer:1';
const String kDlnaContentDirectoryServiceType =
    'urn:schemas-upnp-org:service:ContentDirectory:1';
const String kDlnaContentDirectoryServiceId =
    'urn:upnp-org:serviceId:ContentDirectory';
const String kDlnaFriendlyName = 'Anikumo';
const String kDlnaUuid = 'uuid:8b2c4f6e-6b1a-4a6e-9e21-anikumo-dlna-0001';
const String kDlnaServerHeader =
    'Linux/1.0 UPnP/1.0 Anikumo/1.4 DLNADOC/1.50';

/// One DIDL-Lite entry (container or video item).
class DlnaDidlEntry {
  const DlnaDidlEntry({
    required this.id,
    required this.parentId,
    required this.title,
    this.isContainer = false,
    this.childCount = 0,
    this.url = '',
    this.mimeType = '',
    this.size = 0,
  });

  final String id;
  final String parentId;
  final String title;
  final bool isContainer;
  final int childCount;
  final String url;
  final String mimeType;
  final int size;
}

String dlnaEscapeXml(String input) {
  return input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

/// MIME type for a media path; defaults to `video/mpeg` for unknown
/// video extensions so DLNA renderers still accept the resource.
String dlnaMimeTypeForPath(String path) {
  final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
  return switch (ext) {
    'mp4' || 'm4v' => 'video/mp4',
    'mkv' => 'video/x-matroska',
    'webm' => 'video/webm',
    'avi' => 'video/x-msvideo',
    'mov' => 'video/quicktime',
    'ts' || 'm2ts' => 'video/mp2t',
    'flv' => 'video/x-flv',
    'wmv' => 'video/x-ms-wmv',
    'mpg' || 'mpeg' => 'video/mpeg',
    '3gp' => 'video/3gpp',
    'ogv' => 'video/ogg',
    'rmvb' => 'application/vnd.rn-realmedia-vbr',
    _ => 'video/mpeg',
  };
}

/// Builds the `<DIDL-Lite>` document returned inside a Browse result.
String buildDidlLite(Iterable<DlnaDidlEntry> entries) {
  final buffer = StringBuffer()
    ..write('<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" ')
    ..write('xmlns:dc="http://purl.org/dc/elements/1.1/" ')
    ..write('xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">');
  for (final entry in entries) {
    final id = dlnaEscapeXml(entry.id);
    final parent = dlnaEscapeXml(entry.parentId);
    final title = dlnaEscapeXml(entry.title);
    if (entry.isContainer) {
      buffer
        ..write('<container id="$id" parentID="$parent" restricted="1" ')
        ..write('childCount="${entry.childCount}">')
        ..write('<dc:title>$title</dc:title>')
        ..write('<upnp:class>object.container.storageFolder</upnp:class>')
        ..write('</container>');
    } else {
      final protocolInfo = 'http-get:*:${entry.mimeType}:*';
      buffer
        ..write('<item id="$id" parentID="$parent" restricted="1">')
        ..write('<dc:title>$title</dc:title>')
        ..write('<upnp:class>object.item.videoItem</upnp:class>')
        ..write('<res protocolInfo="${dlnaEscapeXml(protocolInfo)}" ')
        ..write('size="${entry.size}">${dlnaEscapeXml(entry.url)}</res>')
        ..write('</item>');
    }
  }
  buffer.write('</DIDL-Lite>');
  return buffer.toString();
}

/// SOAP envelope for `ContentDirectory#Browse`.
String buildBrowseResponse({
  required String didlXml,
  required int totalMatches,
  required int returned,
  required int startingIndex,
}) {
  final escapedDidl = dlnaEscapeXml(didlXml);
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:BrowseResponse '
      'xmlns:u="$kDlnaContentDirectoryServiceType">'
      '<Result>$escapedDidl</Result>'
      '<NumberReturned>$returned</NumberReturned>'
      '<TotalMatches>$totalMatches</TotalMatches>'
      '<UpdateID>0</UpdateID>'
      '</u:BrowseResponse></s:Body></s:Envelope>';
}

/// `GET /rootDesc.xml` device description.
String buildRootDeviceDescription({
  required String baseUrl,
  String friendlyName = kDlnaFriendlyName,
  String uuid = kDlnaUuid,
}) {
  final base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<root xmlns="urn:schemas-upnp-org:device-1-0">'
      '<specVersion><major>1</major><minor>0</minor></specVersion>'
      '<URLBase>$base</URLBase>'
      '<device>'
      '<deviceType>$kDlnaDeviceType</deviceType>'
      '<friendlyName>${dlnaEscapeXml(friendlyName)}</friendlyName>'
      '<manufacturer>Anikumo</manufacturer>'
      '<manufacturerURL>https://anikumo.local/</manufacturerURL>'
      '<modelDescription>Anikumo DLNA Media Server</modelDescription>'
      '<modelName>Anikumo</modelName>'
      '<modelNumber>1.4</modelNumber>'
      '<UDN>$uuid</UDN>'
      '<serviceList><service>'
      '<serviceType>$kDlnaContentDirectoryServiceType</serviceType>'
      '<serviceId>$kDlnaContentDirectoryServiceId</serviceId>'
      '<SCPDURL>/ContentDirectory/scpd.xml</SCPDURL>'
      '<controlURL>/ContentDirectory/control</controlURL>'
      '<eventSubURL>/ContentDirectory/event</eventSubURL>'
      '</service></serviceList>'
      '</device></root>';
}

/// Minimal SCPD so strict control points accept the service.
String buildContentDirectoryScpd() {
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<scpd xmlns="urn:schemas-upnp-org:service-1-0">'
      '<specVersion><major>1</major><minor>0</minor></specVersion>'
      '<actionList><action><name>Browse</name>'
      '<argumentList>'
      '<argument><name>ObjectID</name><direction>in</direction>'
      '<relatedStateVariable>A_ARG_TYPE_ObjectID</relatedStateVariable>'
      '</argument>'
      '<argument><name>BrowseFlag</name><direction>in</direction>'
      '<relatedStateVariable>A_ARG_TYPE_BrowseFlag</relatedStateVariable>'
      '</argument>'
      '<argument><name>Filter</name><direction>in</direction>'
      '<relatedStateVariable>A_ARG_TYPE_Filter</relatedStateVariable>'
      '</argument>'
      '<argument><name>StartingIndex</name><direction>in</direction>'
      '<relatedStateVariable>A_ARG_TYPE_Index</relatedStateVariable>'
      '</argument>'
      '<argument><name>RequestedCount</name><direction>in</direction>'
      '<relatedStateVariable>A_ARG_TYPE_Count</relatedStateVariable>'
      '</argument>'
      '<argument><name>SortCriteria</name><direction>in</direction>'
      '<relatedStateVariable>A_ARG_TYPE_SortCriteria</relatedStateVariable>'
      '</argument>'
      '<argument><name>Result</name><direction>out</direction>'
      '<relatedStateVariable>A_ARG_TYPE_Result</relatedStateVariable>'
      '</argument>'
      '<argument><name>NumberReturned</name><direction>out</direction>'
      '<relatedStateVariable>A_ARG_TYPE_Count</relatedStateVariable>'
      '</argument>'
      '<argument><name>TotalMatches</name><direction>out</direction>'
      '<relatedStateVariable>A_ARG_TYPE_Count</relatedStateVariable>'
      '</argument>'
      '<argument><name>UpdateID</name><direction>out</direction>'
      '<relatedStateVariable>A_ARG_TYPE_UpdateID</relatedStateVariable>'
      '</argument>'
      '</argumentList></action></actionList>'
      '<serviceStateTable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_ObjectID</name>'
      '<dataType>string</dataType></stateVariable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_BrowseFlag</name>'
      '<dataType>string</dataType>'
      '<allowedValueList><allowedValue>BrowseMetadata</allowedValue>'
      '<allowedValue>BrowseDirectChildren</allowedValue>'
      '</allowedValueList></stateVariable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_Filter</name>'
      '<dataType>string</dataType></stateVariable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_Index</name>'
      '<dataType>ui4</dataType></stateVariable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_Count</name>'
      '<dataType>ui4</dataType></stateVariable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_SortCriteria</name>'
      '<dataType>string</dataType></stateVariable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_Result</name>'
      '<dataType>string</dataType></stateVariable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_UpdateID</name>'
      '<dataType>ui4</dataType></stateVariable>'
      '</serviceStateTable></scpd>';
}

/// Parses one SOAP argument such as `<ObjectID>0</ObjectID>`.
String? readSoapArgument(String body, String name) {
  final match = RegExp(
    '<$name>([\\s\\S]*?)</$name>',
    caseSensitive: false,
  ).firstMatch(body);
  return match?.group(1)?.trim();
}

/// Whether an SSDP datagram is an M-SEARCH this server should answer.
bool isDlnaMsearch(String message) {
  if (!message.startsWith('M-SEARCH')) return false;
  final upper = message.toUpperCase();
  if (!upper.contains('MAN: "SSDP:DISCOVER"') &&
      !upper.contains('MAN:"SSDP:DISCOVER"')) {
    // Some remotes omit the quotes/spacing; fall back to ST only.
    if (!upper.contains('SSDP:DISCOVER')) return false;
  }
  return _ssdpSearchTargetMatches(message);
}

bool _ssdpSearchTargetMatches(String message) {
  final match = RegExp(
    r'ST:\s*([^\r\n]+)',
    caseSensitive: false,
  ).firstMatch(message);
  final st = match?.group(1)?.trim().toLowerCase();
  if (st == null || st.isEmpty) return false;
  if (st == 'ssdp:all' || st == 'upnp:rootdevice') return true;
  if (st == kDlnaDeviceType.toLowerCase()) return true;
  if (st == kDlnaUuid.toLowerCase()) return true;
  if (st == '$kDlnaUuid::${kDlnaDeviceType.toLowerCase()}') return true;
  return false;
}

String ssdpSearchTarget(String message) {
  final match = RegExp(
    r'ST:\s*([^\r\n]+)',
    caseSensitive: false,
  ).firstMatch(message);
  return match?.group(1)?.trim() ?? 'upnp:rootdevice';
}

/// SSDP `NOTIFY` alive datagram.
String buildSsdpNotifyMessage({
  required String location,
  String uuid = kDlnaUuid,
}) {
  return 'NOTIFY * HTTP/1.1\r\n'
      'HOST: 239.255.255.250:1900\r\n'
      'CACHE-CONTROL: max-age=1800\r\n'
      'LOCATION: $location\r\n'
      'NT: $kDlnaDeviceType\r\n'
      'NTS: ssdp:alive\r\n'
      'SERVER: $kDlnaServerHeader\r\n'
      'USN: $uuid::$kDlnaDeviceType\r\n'
      '\r\n';
}

/// SSDP `M-SEARCH` unicast response.
String buildSsdpSearchResponse({
  required String location,
  required String st,
  String uuid = kDlnaUuid,
  DateTime? now,
}) {
  final date = (now ?? DateTime.now()).toUtc().toIso8601String();
  return 'HTTP/1.1 200 OK\r\n'
      'CACHE-CONTROL: max-age=1800\r\n'
      'DATE: $date\r\n'
      'EXT:\r\n'
      'LOCATION: $location\r\n'
      'SERVER: $kDlnaServerHeader\r\n'
      'ST: $st\r\n'
      'USN: $uuid::$st\r\n'
      '\r\n';
}

/// Picks the first non-loopback IPv4 address, falling back to loopback.
String pickLanAddress(Iterable<String> addresses) {
  for (final address in addresses) {
    if (address.isEmpty || address == '127.0.0.1' || address == '0.0.0.0') {
      continue;
    }
    return address;
  }
  return '127.0.0.1';
}

/// True only when [candidate] stays inside [root] (path traversal guard).
bool isPathInsideRoot(String root, String candidate) {
  final normalizedRoot = p.normalize(p.absolute(root));
  final normalizedCandidate = p.normalize(p.absolute(candidate));
  return p.equals(normalizedRoot, normalizedCandidate) ||
      p.isWithin(normalizedRoot, normalizedCandidate);
}
