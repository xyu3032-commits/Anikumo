import 'package:anikumo/services/dlna/dlna_content_directory.dart';

/// B327 #17: pure DLNA MediaRenderer helpers — AVTransport SOAP
/// parsing, device description, SCPD and SSDP datagrams. No IO
/// here so the protocol shape is unit-testable;
/// [DlnaRendererServer] owns sockets and playback callbacks.

const String kDlnaRendererDeviceType =
    'urn:schemas-upnp-org:device:MediaRenderer:1';
const String kDlnaAvTransportServiceType =
    'urn:schemas-upnp-org:service:AVTransport:1';
const String kDlnaRenderingControlServiceType =
    'urn:schemas-upnp-org:service:RenderingControl:1';
const String kDlnaRendererUuid =
    'uuid:8b2c4f6e-6b1a-4a6e-9e21-anikumo-rndr-0001';

enum DlnaRendererAction {
  setUri,
  play,
  pause,
  stop,
  seek,
  getTransportInfo,
  getPositionInfo,
  getMediaInfo,
  // B351 (#10): RenderingControl volume/mute, really applied
  // to the receiver player instead of accepted-and-ignored.
  setVolume,
  getVolume,
  setMute,
  getMute,
  unknown,
}

class DlnaRendererCommand {
  const DlnaRendererCommand(
    this.action, {
    this.uri = '',
    this.title = '',
    this.seekTarget,
    this.volume,
    this.muted,
  });

  final DlnaRendererAction action;
  final String uri;
  final String title;
  final Duration? seekTarget;

  /// B351 (#10): desired volume 0–100 for setVolume.
  final int? volume;

  /// B351 (#10): desired mute state for setMute.
  final bool? muted;
}

/// B351 (#10): DLNA volume is an integer 0–100; senders
/// occasionally send out-of-range or fractional values.
int clampDlnaVolume(num value) => value.isNaN ? 0 : value.round().clamp(0, 100);

/// B351 (#10): parses one RenderingControl SOAP body
/// (SetVolume/GetVolume/SetMute/GetMute).
DlnaRendererCommand parseRenderingControlSoap(String body) {
  if (body.contains('SetVolume')) {
    final raw = readSoapArgument(body, 'DesiredVolume') ?? '';
    final parsed = num.tryParse(raw.trim());
    return DlnaRendererCommand(
      DlnaRendererAction.setVolume,
      volume: parsed == null ? null : clampDlnaVolume(parsed),
    );
  }
  if (body.contains('GetVolume')) {
    return const DlnaRendererCommand(DlnaRendererAction.getVolume);
  }
  if (body.contains('SetMute')) {
    final raw = (readSoapArgument(body, 'DesiredMute') ?? '')
        .trim()
        .toLowerCase();
    return DlnaRendererCommand(
      DlnaRendererAction.setMute,
      muted: raw == '1' || raw == 'true' || raw == 'yes',
    );
  }
  if (body.contains('GetMute')) {
    return const DlnaRendererCommand(DlnaRendererAction.getMute);
  }
  return const DlnaRendererCommand(DlnaRendererAction.unknown);
}

/// Parses one AVTransport SOAP body. Unknown actions map to
/// [DlnaRendererAction.unknown] so the server can answer a SOAP
/// fault instead of crashing.
DlnaRendererCommand parseAvTransportSoap(String body) {
  if (body.contains('SetAVTransportURI')) {
    final uri = _xmlUnescape(readSoapArgument(body, 'CurrentURI') ?? '');
    final meta = _xmlUnescape(
      readSoapArgument(body, 'CurrentURIMetaData') ?? '',
    );
    return DlnaRendererCommand(
      DlnaRendererAction.setUri,
      uri: uri.trim(),
      title: titleFromDidlMetadata(meta),
    );
  }
  if (body.contains('GetTransportInfo')) {
    return const DlnaRendererCommand(DlnaRendererAction.getTransportInfo);
  }
  if (body.contains('GetPositionInfo')) {
    return const DlnaRendererCommand(DlnaRendererAction.getPositionInfo);
  }
  if (body.contains('GetMediaInfo')) {
    return const DlnaRendererCommand(DlnaRendererAction.getMediaInfo);
  }
  if (RegExp(r'<[^>]*:?Seek[\s/>]').hasMatch(body)) {
    return DlnaRendererCommand(
      DlnaRendererAction.seek,
      seekTarget: parseDlnaTime(readSoapArgument(body, 'Target') ?? ''),
    );
  }
  if (RegExp(r'<[^>]*:?Play[\s/>]').hasMatch(body)) {
    return const DlnaRendererCommand(DlnaRendererAction.play);
  }
  if (RegExp(r'<[^>]*:?Pause[\s/>]').hasMatch(body)) {
    return const DlnaRendererCommand(DlnaRendererAction.pause);
  }
  if (RegExp(r'<[^>]*:?Stop[\s/>]').hasMatch(body)) {
    return const DlnaRendererCommand(DlnaRendererAction.stop);
  }
  return const DlnaRendererCommand(DlnaRendererAction.unknown);
}

/// Extracts `<dc:title>` from DIDL-Lite metadata (already
/// XML-unescaped once by the SOAP layer, so titles may still
/// carry entities — unescape again).
String titleFromDidlMetadata(String metadata) {
  final match = RegExp(
    r'<dc:title>([\s\S]*?)</dc:title>',
    caseSensitive: false,
  ).firstMatch(metadata);
  return _xmlUnescape(match?.group(1) ?? '').trim();
}

/// Parses DLNA `H:MM:SS(.mmm)` targets; null when malformed.
Duration? parseDlnaTime(String text) {
  final parts = text.trim().split(':');
  if (parts.length != 3) return null;
  final h = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final secParts = parts[2].split('.');
  final s = int.tryParse(secParts[0]);
  if (h == null || m == null || s == null) return null;
  var ms = 0;
  if (secParts.length > 1) {
    ms = int.tryParse(secParts[1].padRight(3, '0').substring(0, 3)) ?? 0;
  }
  return Duration(hours: h, minutes: m, seconds: s, milliseconds: ms);
}

String formatDlnaTime(Duration d) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.inHours}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

String _xmlUnescape(String input) => input
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

/// SOAP success envelope for an AVTransport action.
String buildAvTransportResponse(String action, [String inner = '']) {
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:${action}Response '
      'xmlns:u="$kDlnaAvTransportServiceType">$inner'
      '</u:${action}Response></s:Body></s:Envelope>';
}

String buildSoapFault(String description) {
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
      '<s:Body><s:Fault><faultcode>s:Client</faultcode>'
      '<faultstring>UPnPError</faultstring><detail>'
      '<UPnPError xmlns="urn:schemas-upnp-org:control-1-0">'
      '<errorCode>401</errorCode>'
      '<errorDescription>${dlnaEscapeXml(description)}</errorDescription>'
      '</UPnPError></detail></s:Fault></s:Body></s:Envelope>';
}

/// MediaRenderer device description served at /rendererDesc.xml.
String buildRendererDeviceDescription({required String baseUrl}) {
  String service(String type, String id, String path) =>
      '<service><serviceType>$type</serviceType>'
      '<serviceId>urn:upnp-org:serviceId:$id</serviceId>'
      '<SCPDURL>/$path/scpd.xml</SCPDURL>'
      '<controlURL>/$path/control</controlURL>'
      '<eventSubURL>/$path/event</eventSubURL></service>';
  return '<?xml version="1.0"?>'
      '<root xmlns="urn:schemas-upnp-org:device-1-0">'
      '<specVersion><major>1</major><minor>0</minor></specVersion>'
      '<URLBase>$baseUrl</URLBase>'
      '<device><deviceType>$kDlnaRendererDeviceType</deviceType>'
      '<friendlyName>$kDlnaFriendlyName</friendlyName>'
      '<manufacturer>Anikumo</manufacturer>'
      '<modelName>Anikumo Renderer</modelName>'
      '<UDN>$kDlnaRendererUuid</UDN>'
      '<serviceList>'
      '${service(kDlnaAvTransportServiceType, 'AVTransport', 'AVTransport')}'
      '${service(kDlnaRenderingControlServiceType, 'RenderingControl', 'RenderingControl')}'
      '</serviceList></device></root>';
}

/// Minimal AVTransport SCPD listing the actions we implement.
String buildAvTransportScpd() {
  String action(String name, List<String> args) {
    final argXml = args
        .map(
          (a) =>
              '<argument><name>$a</name><direction>in</direction>'
              '<relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable>'
              '</argument>',
        )
        .join();
    return '<action><name>$name</name>'
        '${args.isEmpty ? '' : '<argumentList>$argXml</argumentList>'}'
        '</action>';
  }

  return '<?xml version="1.0"?>'
      '<scpd xmlns="urn:schemas-upnp-org:service-1-0">'
      '<specVersion><major>1</major><minor>0</minor></specVersion>'
      '<actionList>'
      '${action('SetAVTransportURI', ['InstanceID', 'CurrentURI', 'CurrentURIMetaData'])}'
      '${action('Play', ['InstanceID', 'Speed'])}'
      '${action('Pause', ['InstanceID'])}'
      '${action('Stop', ['InstanceID'])}'
      '${action('Seek', ['InstanceID', 'Unit', 'Target'])}'
      '${action('GetTransportInfo', ['InstanceID'])}'
      '${action('GetPositionInfo', ['InstanceID'])}'
      '${action('GetMediaInfo', ['InstanceID'])}'
      '</actionList>'
      '<serviceStateTable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_InstanceID</name>'
      '<dataType>ui4</dataType></stateVariable>'
      '<stateVariable sendEvents="yes"><name>TransportState</name>'
      '<dataType>string</dataType></stateVariable>'
      '</serviceStateTable></scpd>';
}

/// B351 (#10): SOAP success envelope for a RenderingControl
/// action (its own service namespace, unlike AVTransport).
String buildRenderingControlResponse(String action, [String inner = '']) {
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:${action}Response '
      'xmlns:u="$kDlnaRenderingControlServiceType">$inner'
      '</u:${action}Response></s:Body></s:Envelope>';
}

/// B351 (#10): RenderingControl SCPD listing volume/mute.
String buildRenderingControlScpd() {
  String action(String name, List<String> args) {
    final argXml = args
        .map(
          (a) =>
              '<argument><name>$a</name><direction>in</direction>'
              '<relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable>'
              '</argument>',
        )
        .join();
    return '<action><name>$name</name>'
        '${args.isEmpty ? '' : '<argumentList>$argXml</argumentList>'}'
        '</action>';
  }

  return '<?xml version="1.0"?>'
      '<scpd xmlns="urn:schemas-upnp-org:service-1-0">'
      '<specVersion><major>1</major><minor>0</minor></specVersion>'
      '<actionList>'
      '${action('SetVolume', ['InstanceID', 'Channel', 'DesiredVolume'])}'
      '${action('GetVolume', ['InstanceID', 'Channel'])}'
      '${action('SetMute', ['InstanceID', 'Channel', 'DesiredMute'])}'
      '${action('GetMute', ['InstanceID', 'Channel'])}'
      '</actionList>'
      '<serviceStateTable>'
      '<stateVariable sendEvents="no"><name>A_ARG_TYPE_InstanceID</name>'
      '<dataType>ui4</dataType></stateVariable>'
      '<stateVariable sendEvents="yes"><name>Volume</name>'
      '<dataType>ui2</dataType></stateVariable>'
      '<stateVariable sendEvents="yes"><name>Mute</name>'
      '<dataType>boolean</dataType></stateVariable>'
      '</serviceStateTable></scpd>';
}

/// Whether an SSDP datagram is an M-SEARCH a renderer answers.
bool isRendererMsearch(String message) {
  if (!message.startsWith('M-SEARCH')) return false;
  final match = RegExp(
    r'ST:\s*([^\r\n]+)',
    caseSensitive: false,
  ).firstMatch(message);
  final st = match?.group(1)?.trim().toLowerCase();
  if (st == null || st.isEmpty) return false;
  return st == 'ssdp:all' ||
      st == 'upnp:rootdevice' ||
      st == kDlnaRendererDeviceType.toLowerCase() ||
      st == kDlnaAvTransportServiceType.toLowerCase() ||
      st == kDlnaRendererUuid.toLowerCase();
}

String buildRendererSsdpNotify({required String location}) {
  return 'NOTIFY * HTTP/1.1\r\n'
      'HOST: 239.255.255.250:1900\r\n'
      'CACHE-CONTROL: max-age=1800\r\n'
      'LOCATION: $location\r\n'
      'NT: $kDlnaRendererDeviceType\r\n'
      'NTS: ssdp:alive\r\n'
      'SERVER: $kDlnaServerHeader\r\n'
      'USN: $kDlnaRendererUuid::$kDlnaRendererDeviceType\r\n'
      '\r\n';
}

String buildRendererSearchResponse({
  required String location,
  required String st,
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
      'USN: $kDlnaRendererUuid::$st\r\n'
      '\r\n';
}
