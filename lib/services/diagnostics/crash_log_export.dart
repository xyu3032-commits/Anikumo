/// Batch 297 (#10): crash/error log export.
///
/// The full log file can contain request URLs and
/// headers, so an export is built from ERROR/FATAL
/// lines (plus their indented stack frames) only, and
/// every line passes through [redactLogSecrets] first.
/// Pure functions — the page handles file IO.
library;

/// Redacts credential-looking values from one log line:
/// `token=...` / `"password": "..."` style pairs,
/// `Bearer ...` headers and URL userinfo
/// (`https://user:pass@host`). Ordinary text, ids and
/// stack frames pass through untouched.
/// B375 (#5): a log-safe description of a secret value —
/// pair count, length and a short FNV-1a fingerprint,
/// never the value itself. Enough to tell "same cookie
/// as last time" from "empty" in a bug report.
String describeSecretForLog(String value) {
  var hash = 0x811c9dc5;
  for (final unit in value.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
  }
  final pairs = value.isEmpty
      ? 0
      : value.split(';').where((p) => p.trim().isNotEmpty).length;
  return 'pairs=$pairs length=${value.length} '
      'fnv=${hash.toRadixString(16).padLeft(8, '0')}';
}

String redactLogSecrets(String line) {
  var out = line;
  // B375 (#5): cookie headers first. A cookie value is a
  // `;`-joined list, so the generic pair rule below
  // (value stops at `;`) would leak every pair after the
  // first, and the plural "cookies:" never matched at
  // all. Quoted values redact just the quoted span;
  // unquoted ones run to end of line.
  out = out.replaceAllMapped(
    RegExp(
      r'''(set-cookie|cookies?)("|')?\s*[:=]\s*("[^"]*"|'[^']*')''',
      caseSensitive: false,
    ),
    (m) => '${m[1]}${m[2] ?? ''}=***',
  );
  out = out.replaceAllMapped(
    RegExp(
      r'''(set-cookie|cookies?)("|')?\s*[:=]\s*\S.*$''',
      caseSensitive: false,
    ),
    (m) => '${m[1]}${m[2] ?? ''}=***',
  );
  // Well-known session cookie names appearing as bare
  // pairs (no Cookie: prefix), e.g. in a URL or a
  // Set-Cookie fragment quoted mid-line.
  out = out.replaceAllMapped(
    RegExp(
      r'\b(cf_clearance|__cf_bm|PHPSESSID|JSESSIONID|connect\.sid|'
      r'sessionid|session_id|auth_token|remember_token)=[^\s;,&]+',
      caseSensitive: false,
    ),
    (m) => '${m[1]}=***',
  );
  // key=value / key: value / "key":"value" pairs.
  out = out.replaceAllMapped(
    RegExp(
      r'''(access[_-]?token|refresh[_-]?token|id[_-]?token|token|password|passwd|secret|client[_-]?secret|api[_-]?key|x-api-key|private[_-]?key|credential|authorization|signature|x-amz-signature|x-amz-credential|session[_-]?id)("|')?\s*[:=]\s*(Bearer\s+[^\s,;}\]&]+|"([^"]*)"|'([^']*)'|([^\s,;}\]&]+))''',
      caseSensitive: false,
    ),
    (m) => '${m[1]}${m[2] ?? ''}=***',
  );
  // Bearer credentials anywhere in the line.
  out = out.replaceAllMapped(
    RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
    (_) => 'Bearer ***',
  );
  // URL userinfo: scheme://user:pass@host -> scheme://***@host
  out = out.replaceAllMapped(
    RegExp(r'([a-zA-Z][a-zA-Z0-9+.-]*://)[^/@\s]+@'),
    (m) => '${m[1]}***@',
  );
  return out;
}

final RegExp _crashLine = RegExp(
  r'^\d{2}:\d{2}:\d{2}\.\d{3}\s+(ERROR|FATAL)\b',
);

/// Extracts the crash/error portion of [logText]:
/// ERROR/FATAL lines and the indented stack frames
/// that follow them. Returns an empty list when the
/// log has no errors — the caller shows a "no crash
/// log yet" hint instead of exporting an empty file.
/// At most [maxEntries] entries (most recent kept).
List<String> extractCrashLogLines(String logText, {int maxEntries = 200}) {
  final entries = <List<String>>[];
  List<String>? current;
  for (final raw in logText.split('\n')) {
    final line = raw.trimRight();
    if (_crashLine.hasMatch(line)) {
      current = [redactLogSecrets(line)];
      entries.add(current);
    } else if (current != null &&
        (line.startsWith('  ') || line.startsWith('\t')) &&
        line.trim().isNotEmpty) {
      current.add(redactLogSecrets(line));
    } else {
      current = null;
    }
  }
  final kept = entries.length > maxEntries
      ? entries.sublist(entries.length - maxEntries)
      : entries;
  return [for (final entry in kept) ...entry];
}

/// Builds the export document: a small header (app,
/// build stamp, platform, time) plus the extracted
/// lines. Returns null when there is nothing to export.
String? buildCrashLogExport({
  required String logText,
  required String appVersion,
  required String buildStamp,
  required String platform,
  required DateTime generatedAt,
}) {
  final lines = extractCrashLogLines(logText);
  if (lines.isEmpty) return null;
  final buffer = StringBuffer()
    ..writeln('Anikumo crash log')
    ..writeln('app: $appVersion')
    ..writeln('build stamp: $buildStamp')
    ..writeln('platform: $platform')
    ..writeln('generated: ${generatedAt.toIso8601String()}')
    ..writeln('entries: ${lines.where(_crashLine.hasMatch).length}')
    ..writeln('---');
  for (final line in lines) {
    buffer.writeln(line);
  }
  return buffer.toString();
}
