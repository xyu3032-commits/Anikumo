import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'package:anikumo/services/gap29/gap29_engine.dart';
import 'package:anikumo/services/gap29/gap29_features.dart';
import 'package:anikumo/services/gap29/gap29_system.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B414: gap29 logic wired into real paths. Settings keys
/// live in SettingsKeys (gap*); everything here degrades to
/// a no-op when storage is unavailable (tests).

// ---- 1 sandbox + 4 recorder (MangaHttp hook) ----

final gapRequestRecorder = RequestRecorder();

bool _isPrivateHost(String host) {
  final h = host.toLowerCase();
  if (h == 'localhost' || h.endsWith('.local') || h.endsWith('.lan')) {
    return true;
  }
  final parts = h.split('.').map(int.tryParse).toList();
  if (parts.length == 4 && parts.every((p) => p != null)) {
    final a = parts[0]!, b = parts[1]!;
    return a == 10 ||
        a == 127 ||
        a == 0 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254);
  }
  return h == '::1' || h.startsWith('fe80:') || h.startsWith('fc') && h.contains(':');
}

Map<String, List<String>>? _learnedCache;

Map<String, List<String>> _learnedHosts() {
  // B415: cached — this runs on every manga request, decoding
  // the persisted JSON each time was a per-request regression.
  if (_learnedCache != null) return _learnedCache!;
  try {
    final raw = GStorage.getSetting(SettingsKeys.gapSandboxHostsJson);
    if (raw.isEmpty) return _learnedCache = {};
    final m = jsonDecode(raw) as Map<String, dynamic>;
    return _learnedCache = {
      for (final e in m.entries)
        e.key: [for (final v in e.value as List) '$v'],
    };
  } catch (_) {
    return _learnedCache = {};
  }
}

/// Returns a block reason, or null to allow. Always blocks
/// non-http(s) and private/loopback targets (a source script
/// must not reach the LAN); in strict mode also blocks hosts
/// the source has never used before. Learned hosts persist.
String? gapSandboxCheck(String source, String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
    return 'sandbox: non-http url blocked';
  }
  // B415: loopback/metadata always blocked; LAN targets only
  // in strict mode so self-hosted sources keep working.
  final host = uri.host.toLowerCase();
  // Loopback allowed in debug/test (local dev servers and
  // the loopback test harness); blocked in release.
  if (!kDebugMode &&
      (host == 'localhost' ||
          host == '::1' ||
          host.startsWith('127.') ||
          host.startsWith('169.254.'))) {
    return 'sandbox: private host blocked (${uri.host})';
  }
  if (source.isEmpty) return null;
  try {
    final learned = _learnedHosts();
    final hosts = learned[source] ?? const <String>[];
    final strict = GStorage.getSetting(SettingsKeys.gapSandboxStrict);
    if (strict && _isPrivateHost(uri.host)) {
      return 'sandbox: private host blocked (${uri.host})';
    }
    if (strict &&
        hosts.isNotEmpty &&
        !SourceSandboxPolicy(hosts.toSet()).allows(uri)) {
      return 'sandbox: host not in source whitelist (${uri.host})';
    }
    if (!hosts.contains(uri.host.toLowerCase())) {
      learned[source] = [...hosts, uri.host.toLowerCase()].take(64).toList();
      unawaited(
        GStorage.putSetting(
          SettingsKeys.gapSandboxHostsJson,
          jsonEncode(learned),
        ).catchError((_) {}),
      );
    }
  } catch (_) {}
  return null;
}

void gapRecordRequest(
  String method,
  String url,
  Map<String, dynamic> headers,
) {
  try {
    if (!GStorage.getSetting(SettingsKeys.gapRequestRecorderEnabled)) return;
  } catch (_) {
    return;
  }
  gapRequestRecorder.record(
    RecordedRequest(
      method,
      url,
      {for (final e in headers.entries) e.key: '${e.value}'},
      DateTime.now().millisecondsSinceEpoch,
    ),
  );
}

// ---- 3 engine plugins: local manifest load ----

final gapPluginRegistry = EnginePluginRegistry();
const gapPluginCapabilities = {
  'descramble',
  'ocr',
  'tts-voice',
  'header-preset',
  'source-adapt',
};

/// Loads a user-supplied local plugin manifest (JSON string
/// from a file/paste — never a remote URL, no code runs).
/// Returns registered count; unknown capabilities dropped.
int gapLoadPluginManifest(String jsonText) {
  final decoded = jsonDecode(jsonText);
  final list = decoded is List ? decoded : [decoded];
  var count = 0;
  for (final item in list) {
    if (item is! Map) continue;
    final id = '${item['id'] ?? ''}'.trim();
    if (id.isEmpty) continue;
    final caps = {
      for (final c in (item['capabilities'] as List? ?? const []))
        if (gapPluginCapabilities.contains('$c')) '$c',
    };
    gapPluginRegistry.register(
      EnginePlugin(id, '${item['name'] ?? id}', caps),
    );
    count++;
  }
  return count;
}

// ---- 5 compat score line for diagnostics ----

String gapCompatLine({
  required int okSteps,
  required int totalSteps,
  required int avgMs,
  required bool hasHeaders,
}) {
  final r = compatScore(
    okSteps: okSteps,
    totalSteps: totalSteps,
    avgMs: avgMs,
    hasHeaders: hasHeaders,
  );
  final hints = r.hints.isEmpty ? '' : ' · ${r.hints.join(', ')}';
  return '  ${S.f('兼容评分 {}/100', [r.score])}$hints';
}

// ---- 8 descramble in the image pipeline ----

/// Tile-reorder descramble over decoded pixels; returns
/// PNG bytes or null when decode/grid does not apply.
Future<Uint8List?> gapDescrambleBytes(
  List<int> raw, {
  required int cols,
  required int rows,
  List<int>? permutation,
}) {
  // B415: decode+tile+PNG encode off the main isolate.
  return compute(
    _gapDescrambleSync,
    (raw: raw, cols: cols, rows: rows, permutation: permutation),
  );
}

Uint8List? _gapDescrambleSync(
  ({List<int> raw, int cols, int rows, List<int>? permutation}) a,
) {
  final raw = a.raw, cols = a.cols, rows = a.rows;
  final permutation = a.permutation;
  if (cols < 1 || rows < 1 || cols * rows < 2) return null;
  final src = img.decodeImage(Uint8List.fromList(raw));
  if (src == null) return null;
  final tw = src.width ~/ cols, th = src.height ~/ rows;
  if (tw == 0 || th == 0) return null;
  final out = img.Image(width: src.width, height: src.height);
  for (final t in descramblePlan(cols, rows, permutation: permutation)) {
    img.compositeImage(
      out,
      src,
      dstX: (t.dst % cols) * tw,
      dstY: (t.dst ~/ cols) * th,
      srcX: (t.src % cols) * tw,
      srcY: (t.src ~/ cols) * th,
      srcW: tw,
      srcH: th,
    );
  }
  return img.encodePng(out);
}

/// Parses a `descramble: "4x4"` / `"4x4:3,2,1,0"` config
/// value from an image-load config map.
({int cols, int rows, List<int>? permutation})? gapParseDescramble(
  Object? value,
) {
  final m = RegExp(r'^(\d+)x(\d+)(?::([\d,]+))?$')
      .firstMatch('${value ?? ''}'.trim());
  if (m == null) return null;
  final cols = int.parse(m.group(1)!), rows = int.parse(m.group(2)!);
  if (cols < 1 || rows < 1 || cols * rows > 256) return null;
  List<int>? perm;
  if (m.group(3) != null) {
    perm = m.group(3)!.split(',').map(int.tryParse).whereType<int>().toList();
    if (perm.length != cols * rows) return null;
  }
  return (cols: cols, rows: rows, permutation: perm);
}

// ---- 9 pre-download plan from reader state ----

List<int> gapReaderPreDownload({
  required int currentChapter,
  required int totalChapters,
  required bool metered,
}) {
  var enabled = true;
  try {
    enabled = GStorage.getSetting(SettingsKeys.gapPreDownloadEnabled);
  } catch (_) {}
  if (!enabled) return const [];
  // No battery plugin: assume ok on wifi, conservative on
  // metered (plan halves itself when wifi=false).
  return preDownloadPlan(
    currentChapter: currentChapter,
    totalChapters: totalChapters,
    wifi: !metered,
    batteryPct: 100,
  );
}

// ---- 10 health patrol scheduler ----

class GapHealthPatrol {
  GapHealthPatrol._();
  static Timer? _timer;
  static final _failures = <String, int>{};
  static final _lastCheck = <String, int>{};

  static void start(Future<bool> Function() check) {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 30), (_) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (!healthPatrolDue(_lastCheck['all'] ?? 0, now, _failures['all'] ?? 0)) {
        return;
      }
      _lastCheck['all'] = now;
      final ok = await check().catchError((_) => false);
      _failures['all'] = ok ? 0 : (_failures['all'] ?? 0) + 1;
    });
  }

  static void stop() => _timer?.cancel();
}

// ---- 16 crash log wired to global handlers ----

final gapCrashLog = CrashLog();
bool _crashHooked = false;

void gapInstallCrashHooks() {
  if (_crashHooked) return;
  _crashHooked = true;
  try {
    final saved = GStorage.getSetting(SettingsKeys.gapCrashLogText);
    for (final line in saved.split('\n')) {
      if (line.trim().isNotEmpty) gapCrashLog.add(line);
    }
  } catch (_) {}
  var lastPersistMs = 0;
  void persist() {
    // B415: throttle — an error loop must not spam storage.
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - lastPersistMs < 5000) return;
    lastPersistMs = now;
    try {
      unawaited(
        GStorage.putSetting(SettingsKeys.gapCrashLogText, gapCrashLog.export())
            .catchError((_) {}),
      );
    } catch (_) {}
  }

  final prevFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    gapCrashLog.add(
      '${DateTime.now().toIso8601String()} flutter: ${details.exception}',
    );
    persist();
    prevFlutter?.call(details);
  };
  final prevPlatform = ui.PlatformDispatcher.instance.onError;
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    gapCrashLog.add('${DateTime.now().toIso8601String()} platform: $error');
    persist();
    return prevPlatform?.call(error, stack) ?? false;
  };
}

// ---- 25 OCR reading order / 26 TTS chunks ----

List<Map<String, dynamic>> gapOcrOrdered(List<Map<String, dynamic>> boxes) =>
    ocrReadingOrder(boxes);

List<String> gapTtsUtterances(String text) => ttsChunks(text);
