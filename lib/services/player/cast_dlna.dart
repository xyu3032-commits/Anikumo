/// Batch 309 (#1): pure DLNA cast helpers — SSDP
/// response parsing, AVTransport filtering, UPnP time
/// formatting/parsing and the honest castability verdict.
/// The device search/control itself rides dlna_dart in
/// remote.dart; everything decidable without a TV lives
/// here so it is unit-testable.

/// One parsed SSDP discovery response.
library;

class SsdpResponse {
  const SsdpResponse({
    required this.location,
    required this.usn,
    required this.searchTarget,
  });

  /// Device description XML URL.
  final String location;

  /// Unique service name.
  final String usn;

  /// ST header (search target).
  final String searchTarget;
}

/// Parses an SSDP `HTTP/1.1 200 OK` response (or a
/// NOTIFY announcement) into its LOCATION / USN / ST
/// headers. Returns null when LOCATION is missing —
/// such a response cannot lead to a device. Pure.
SsdpResponse? parseSsdpResponse(String message) {
  String? location;
  var usn = '';
  var st = '';
  for (final rawLine in message.split(RegExp(r'\r?\n'))) {
    final colon = rawLine.indexOf(':');
    if (colon <= 0) continue;
    final name = rawLine.substring(0, colon).trim().toUpperCase();
    final value = rawLine.substring(colon + 1).trim();
    switch (name) {
      case 'LOCATION':
        location = value;
      case 'USN':
        usn = value;
      case 'ST':
      case 'NT':
        st = value;
    }
  }
  if (location == null || location.isEmpty) return null;
  return SsdpResponse(location: location, usn: usn, searchTarget: st);
}

/// True when a device description's service ids include
/// AVTransport — the only service that can receive and
/// play a pushed URL. Pure.
bool hasAvTransport(Iterable<Object?> serviceIds) =>
    serviceIds.any((id) => '$id'.contains('AVTransport'));

/// True when the device also exposes RenderingControl
/// (volume/mute). Pure.
bool hasRenderingControl(Iterable<Object?> serviceIds) =>
    serviceIds.any((id) => '$id'.contains('RenderingControl'));

/// UPnP `H:MM:SS` clock for a position. Pure.
String formatUpnpTime(Duration duration) {
  final total = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return '$hours:${two(minutes)}:${two(seconds)}';
}

/// Parses an UPnP clock (`H:MM:SS`, optionally with a
/// fractional part); null on garbage. Pure.
Duration? parseUpnpTime(String? raw) {
  if (raw == null) return null;
  final parts = raw.trim().split(':');
  if (parts.length != 3) return null;
  final hours = int.tryParse(parts[0]);
  final minutes = int.tryParse(parts[1]);
  final seconds = double.tryParse(parts[2]);
  if (hours == null || minutes == null || seconds == null) return null;
  return Duration(
    hours: hours,
    minutes: minutes,
    milliseconds: (seconds * 1000).round(),
  );
}

/// Extracts (position, duration) from a GetPositionInfo
/// SOAP response; either side is null when the renderer
/// did not report it (live streams often omit duration).
/// Pure.
({Duration? position, Duration? duration}) parsePositionInfo(String xml) {
  String? tag(String name) {
    final match = RegExp('<$name>([^<]*)</$name>').firstMatch(xml);
    return match?.group(1)?.trim();
  }

  return (
    position: parseUpnpTime(tag('RelTime')),
    duration: parseUpnpTime(tag('TrackDuration')),
  );
}

/// Current volume (0–100) from a GetVolume SOAP
/// response; null when unreported. Pure.
int? parseVolume(String xml) {
  final match = RegExp(r'<CurrentVolume>(\d+)</CurrentVolume>').firstMatch(xml);
  if (match == null) return null;
  return int.tryParse(match.group(1)!)?.clamp(0, 100).toInt();
}

/// Why a stream cannot be cast, or null when it can.
/// Renderers fetch the URL themselves: they cannot read
/// this device's files, send the rule's Referer, or
/// present auth headers — saying so beats a fake cast
/// that spins forever on the TV. Pure.
enum CastBlocker { localFile, privateStream, needsReferer, notHttp }

CastBlocker? castBlocker({
  required String videoUrl,
  required bool isLocalPlayback,
  required bool isPrivateStream,
  required String referer,
}) {
  if (isPrivateStream) return CastBlocker.privateStream;
  if (isLocalPlayback) return CastBlocker.localFile;
  final uri = Uri.tryParse(videoUrl);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return CastBlocker.notHttp;
  }
  if (referer.isNotEmpty) return CastBlocker.needsReferer;
  return null;
}

/// B366 (#70): episode targets offered on the cast
/// remote — a window around the current episode so a
/// long series does not flood the sheet. Pure.
List<int> castEpisodeTargets({
  required int episodeCount,
  required int currentEpisode,
  int radius = 6,
}) {
  if (episodeCount <= 0) return const [];
  final current = currentEpisode.clamp(1, episodeCount);
  final start = (current - radius).clamp(1, episodeCount);
  final end = (current + radius).clamp(1, episodeCount);
  return [for (var ep = start; ep <= end; ep++) ep];
}

/// B366 (#70): relative seek target for the remote's
/// ±10s buttons, clamped into the reported duration
/// (unknown duration = no upper clamp). Pure.
Duration castSeekTarget({
  required Duration position,
  required Duration duration,
  required int deltaSeconds,
}) {
  var target = position.inSeconds + deltaSeconds;
  if (target < 0) target = 0;
  if (duration.inSeconds > 0 && target > duration.inSeconds) {
    target = duration.inSeconds;
  }
  return Duration(seconds: target);
}
