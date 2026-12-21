import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Batch 313 (#26): LAN web remote.
///
/// Off by default and never persisted on: the user
/// starts it manually from the remote page, a pairing
/// code is minted per session, and stopping (or leaving
/// the page's stop action) closes the server. Only
/// same-LAN browsers can reach it; every command must
/// carry the pairing code. The player registers a
/// [WebRemoteControls] sink while a session is alive;
/// with no player open, commands answer honestly that
/// nothing is playing instead of pretending.
enum WebRemoteAction {
  play,
  pause,
  toggle,
  seekForward,
  seekBack,
  volumeUp,
  volumeDown,
  nextEpisode,
  previousEpisode,
  toggleDanmaku,
  status,
}

class WebRemoteCommand {
  final WebRemoteAction action;
  final int seconds;

  const WebRemoteCommand(this.action, {this.seconds = 10});
}

/// Parses one command request. Returns null for a bad
/// pairing code or unknown action — the server answers
/// 403/400 respectively via [parseRemoteRequest].
WebRemoteCommand? parseRemoteCommand(Map<String, String> query) {
  final action = switch (query['action']) {
    'play' => WebRemoteAction.play,
    'pause' => WebRemoteAction.pause,
    'toggle' => WebRemoteAction.toggle,
    'forward' => WebRemoteAction.seekForward,
    'back' => WebRemoteAction.seekBack,
    'volup' => WebRemoteAction.volumeUp,
    'voldown' => WebRemoteAction.volumeDown,
    'next' => WebRemoteAction.nextEpisode,
    'prev' => WebRemoteAction.previousEpisode,
    'danmaku' => WebRemoteAction.toggleDanmaku,
    'status' => WebRemoteAction.status,
    _ => null,
  };
  if (action == null) return null;
  final seconds = int.tryParse(query['seconds'] ?? '') ?? 10;
  return WebRemoteCommand(action, seconds: seconds.clamp(1, 300));
}

bool pairingCodeMatches(String? provided, String expected) {
  if (provided == null || provided.isEmpty || expected.isEmpty) {
    return false;
  }
  // Constant-ish compare; codes are short-lived LAN
  // tokens, this just avoids trivial timing leaks.
  var diff = provided.length ^ expected.length;
  final n = min(provided.length, expected.length);
  for (var i = 0; i < n; i++) {
    diff |= provided.codeUnitAt(i) ^ expected.codeUnitAt(i);
  }
  return diff == 0;
}

String mintPairingCode([Random? random]) {
  final rng = random ?? Random.secure();
  return List.generate(6, (_) => rng.nextInt(10)).join();
}

/// What the live player exposes to the remote.
abstract interface class WebRemoteControls {
  Future<void> run(WebRemoteCommand command);

  /// Title / playing / position for the remote page.
  Map<String, Object?> status();
}

abstract final class WebRemote {
  static HttpServer? _server;
  static String _pairingCode = '';
  static WebRemoteControls? _controls;

  static bool get running => _server != null;
  static String get pairingCode => _pairingCode;
  static int get port => _server?.port ?? 0;

  static void registerControls(WebRemoteControls? controls) {
    _controls = controls;
  }

  /// First non-loopback IPv4 address, for the QR/link.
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

  static Future<bool> start() async {
    if (_server != null) return true;
    try {
      _pairingCode = mintPairingCode();
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server!.listen(_handle, onError: (_) {});
      return true;
    } catch (_) {
      _server = null;
      return false;
    }
  }

  static Future<void> stop() async {
    final server = _server;
    _server = null;
    _pairingCode = '';
    await server?.close(force: true);
  }

  static Future<void> _handle(HttpRequest request) async {
    final uri = request.uri;
    try {
      if (uri.path == '/' || uri.path == '/index.html') {
        request.response
          ..headers.contentType = ContentType.html
          ..write(_remotePageHtml);
        await request.response.close();
        return;
      }
      if (uri.path == '/api/cmd') {
        final query = uri.queryParameters;
        if (!pairingCodeMatches(query['code'], _pairingCode)) {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write(jsonEncode({'ok': false, 'error': 'pairing'}));
          await request.response.close();
          return;
        }
        final command = parseRemoteCommand(query);
        if (command == null) {
          request.response.statusCode = HttpStatus.badRequest;
          request.response.write(jsonEncode({'ok': false, 'error': 'action'}));
          await request.response.close();
          return;
        }
        final controls = _controls;
        if (controls == null) {
          request.response.write(
            jsonEncode({'ok': false, 'error': 'no-player'}),
          );
          await request.response.close();
          return;
        }
        if (command.action != WebRemoteAction.status) {
          await controls.run(command);
        }
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': true, ...controls.status()}));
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

  static const String _remotePageHtml = '''
<!DOCTYPE html><html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Anikumo 遥控器</title>
<style>body{background:#0b0b10;color:#f2ead9;font-family:sans-serif;
text-align:center;padding:24px}button{background:#1c1c26;color:#f2ead9;
border:1px solid #dcbfa0;border-radius:14px;padding:16px 20px;margin:6px;
font-size:17px;min-width:96px}input{font-size:20px;padding:10px;width:150px;
text-align:center;border-radius:10px}#title{font-size:19px;margin:14px}
#msg{color:#b8ab90;min-height:22px}</style></head><body>
<h2>Anikumo 网页遥控器</h2>
<div><input id="code" inputmode="numeric" placeholder="配对码"></div>
<div id="title">—</div><div id="msg"></div>
<div><button onclick="cmd('back')">⏪ 10秒</button>
<button onclick="cmd('toggle')">⏯ 播放/暂停</button>
<button onclick="cmd('forward')">10秒 ⏩</button></div>
<div><button onclick="cmd('prev')">上一集</button>
<button onclick="cmd('next')">下一集</button></div>
<div><button onclick="cmd('voldown')">音量−</button>
<button onclick="cmd('volup')">音量＋</button>
<button onclick="cmd('danmaku')">弹幕开关</button></div>
<script>
const q=new URLSearchParams(location.search);
if(q.get('code'))document.getElementById('code').value=q.get('code');
async function cmd(a){
 const code=document.getElementById('code').value.trim();
 const r=await fetch('/api/cmd?action='+a+'&code='+encodeURIComponent(code));
 const j=await r.json().catch(()=>({}));
 document.getElementById('msg').textContent=
   j.ok?'已执行':(j.error==='pairing'?'配对码不对':
   j.error==='no-player'?'当前没有正在播放的内容':'执行失败');
 if(j.title)document.getElementById('title').textContent=j.title;
}
cmd('status');
</script></body></html>''';
}
