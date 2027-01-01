import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:anikumo/services/build_info.dart';
import 'package:anikumo/services/mcp/mcp_tools.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B420: local MCP (Model Context Protocol) server so an
/// external AI / Codex on the same LAN can operate the
/// app's manga sources: search, add source/plugin, adapt
/// headers, diagnose, configure.
///
/// Security contract:
/// - DEFAULT OFF; only runs while the settings switch is on.
/// - Bearer token required on every request (generated
///   locally, shown only in settings, regenerable).
/// - Private/loopback clients only — a public remote IP
///   is rejected even with a valid token, so a forwarded
///   port does not expose control.
/// - Request bodies capped; no request logging to disk
///   (storage stays low, tokens never logged).
class AnikumoMcpServer {
  AnikumoMcpServer._();

  static HttpServer? _server;
  static int _generation = 0;
  static Future<bool>? _starting;
  static final ValueNotifier<bool> running = ValueNotifier<bool>(false);
  static String lastError = '';
  static int _inFlight = 0;

  static bool get isRunning => _server != null;
  static int get port => GStorage.getSetting(SettingsKeys.mcpPort);
  static String get token => GStorage.getSetting(SettingsKeys.mcpToken);

  static String generateToken() {
    final rnd = Random.secure();
    return List.generate(
      32,
      (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static Future<String> ensureToken() async {
    if (token.isEmpty) {
      await GStorage.putSetting(SettingsKeys.mcpToken, generateToken());
    }
    return token;
  }

  static Future<String> regenerateToken() async {
    await GStorage.putSetting(SettingsKeys.mcpToken, generateToken());
    return token;
  }

  /// LAN addresses the settings page shows for connecting.
  static Future<List<String>> lanAddresses() async {
    final out = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (isPrivateIp(addr.address)) out.add(addr.address);
        }
      }
    } catch (_) {}
    return out;
  }

  static bool isPrivateIp(String ip) {
    var addr = ip.trim().toLowerCase();
    // Strip IPv6 zone id (fe80::1%wlan0).
    final zone = addr.indexOf('%');
    if (zone >= 0) addr = addr.substring(0, zone);
    // IPv4-mapped IPv6 (::ffff:192.168.1.2) judges by the v4 part.
    if (addr.startsWith('::ffff:')) addr = addr.substring(7);
    final parts = addr.split('.').map(int.tryParse).toList();
    if (parts.length == 4 && parts.every((p) => p != null)) {
      final a = parts[0]!, b = parts[1]!;
      if (parts.any((p) => p! < 0 || p > 255)) return false;
      return a == 10 ||
          a == 127 ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && b == 168) ||
          (a == 169 && b == 254) ||
          // CGNAT 100.64/10: Tailscale and some ISP LANs.
          (a == 100 && b >= 64 && b <= 127);
    }
    if (addr == '::1') return true;
    // Link-local fe80::/10 and unique-local fc00::/7, judged
    // on the first hextet so a public address that merely
    // starts with those letters cannot slip through.
    final first = int.tryParse(addr.split(':').first, radix: 16);
    if (first == null) return false;
    return (first & 0xffc0) == 0xfe80 || (first & 0xfe00) == 0xfc00;
  }

  /// B421: hostnames/IP literals an MCP add_source URL must
  /// never fetch (SSRF into the LAN / cloud metadata).
  /// Public hostnames pass; resolution-time rebinding is
  /// out of scope for a LAN tool with a token.
  static bool isBlockedFetchHost(String host) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty || h == 'localhost' || h.endsWith('.local')) {
      return true;
    }
    final parts = h.split('.').map(int.tryParse).toList();
    if (parts.length == 4 && parts.every((p) => p != null)) {
      return isPrivateIp(h) || parts[0] == 0;
    }
    if (h.contains(':')) return isPrivateIp(h) || h == '::';
    return false;
  }

  static bool tokenMatches(String? presented, String expected) {
    if (presented == null || expected.isEmpty) return false;
    if (presented.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < presented.length; i++) {
      diff |= presented.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }

  static Future<bool> start() {
    if (_server != null) return Future.value(true);
    // B424: concurrent starts share one bind; a stop()
    // during bind bumps the generation so the late bind
    // closes itself instead of listening while "off".
    return _starting ??= _start(++_generation).whenComplete(() {
      _starting = null;
    });
  }

  static Future<bool> _start(int generation) async {
    await ensureToken();
    try {
      final server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: false,
      );
      if (generation != _generation) {
        await server.close(force: true);
        return false;
      }
      _server = server;
      lastError = '';
      running.value = true;
      unawaited(_serve(server));
      return true;
    } catch (e) {
      lastError = '$e';
      running.value = false;
      return false;
    }
  }

  static Future<void> stop() async {
    _generation++;
    final server = _server;
    _server = null;
    running.value = false;
    await server?.close(force: true);
  }

  /// Startup restore: only when the user left it on.
  static Future<void> restoreOnStartup() async {
    try {
      if (GStorage.getSetting(SettingsKeys.mcpEnabled)) {
        await start();
      }
    } catch (_) {}
  }

  static Future<void> _serve(HttpServer server) async {
    await for (final request in server) {
      unawaited(_handle(request));
    }
  }

  static Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      // B421: browsers always send Origin on POST; MCP
      // clients do not. Rejecting it kills DNS-rebinding /
      // CSRF from a web page on the LAN outright.
      if (request.headers.value('origin') != null) {
        response.statusCode = HttpStatus.forbidden;
        response.write('{"error":"browser origin rejected"}');
        return;
      }
      final remote = request.connectionInfo?.remoteAddress.address ?? '';
      if (!isPrivateIp(remote)) {
        response.statusCode = HttpStatus.forbidden;
        response.write('{"error":"lan only"}');
        return;
      }
      final auth = request.headers.value('authorization') ?? '';
      final presented = auth.toLowerCase().startsWith('bearer ')
          ? auth.substring(7).trim()
          : request.headers.value('x-mcp-token');
      if (!tokenMatches(presented, token)) {
        response.statusCode = HttpStatus.unauthorized;
        response.write('{"error":"unauthorized"}');
        return;
      }
      final path = request.uri.path;
      if (path != '/mcp' && path != '/') {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (request.method == 'GET') {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({
          'name': 'anikumo',
          'version': kAnikumoBuildStamp,
          'transport': 'streamable-http (POST JSON-RPC to /mcp)',
          'tools': AnikumoMcpTools.toolNames,
        }));
        return;
      }
      if (request.method != 'POST') {
        response.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      // B421: request.take(n) caps CHUNKS, not bytes — the
      // old 1MB cap never actually capped. Count bytes.
      if (request.contentLength > 1024 * 1024) {
        response.statusCode = HttpStatus.requestEntityTooLarge;
        return;
      }
      final chunks = <int>[];
      await for (final chunk in request.timeout(
        const Duration(seconds: 15),
      )) {
        chunks.addAll(chunk);
        if (chunks.length > 1024 * 1024) {
          response.statusCode = HttpStatus.requestEntityTooLarge;
          return;
        }
      }
      final body = utf8.decode(chunks);
      final decoded = jsonDecode(body);
      response.headers.contentType = ContentType.json;
      if (decoded is List) {
        if (decoded.isEmpty || decoded.length > 20) {
          response.statusCode = HttpStatus.badRequest;
          response.write('{"error":"batch must hold 1-20 messages"}');
          return;
        }
        final replies = <Object?>[];
        for (final entry in decoded) {
          final reply = await handleRpc(entry);
          if (reply != null) replies.add(reply);
        }
        response.write(jsonEncode(replies));
      } else {
        final reply = await handleRpc(decoded);
        if (reply == null) {
          response.statusCode = HttpStatus.accepted;
        } else {
          response.write(jsonEncode(reply));
        }
      }
    } catch (e) {
      try {
        response.statusCode = HttpStatus.badRequest;
        response.write(jsonEncode({'error': '$e'}));
      } catch (_) {}
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  /// One JSON-RPC message -> reply (null for notifications).
  /// Exposed for tests; the HTTP layer adds auth/LAN checks.
  static Future<Map<String, dynamic>?> handleRpc(Object? message) async {
    if (message is! Map) {
      return _error(null, -32600, 'invalid request');
    }
    final id = message['id'];
    final method = '${message['method'] ?? ''}';
    final params = message['params'] is Map
        ? (message['params'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    if (id == null) return null; // notification
    try {
      switch (method) {
        case 'initialize':
          const supported = {'2024-11-05', '2025-03-26', '2025-06-18'};
          final asked = '${params['protocolVersion'] ?? ''}';
          return _result(id, {
            'protocolVersion':
                supported.contains(asked) ? asked : '2025-03-26',
            'capabilities': {'tools': {}},
            'serverInfo': {'name': 'anikumo', 'version': kAnikumoBuildStamp},
          });
        case 'ping':
          return _result(id, {});
        case 'tools/list':
          return _result(id, {
            'tools': [
              for (final name in AnikumoMcpTools.toolNames)
                {
                  'name': name,
                  'description': _toolDescriptions[name] ?? name,
                  'inputSchema': _toolSchemas[name] ??
                      {'type': 'object', 'properties': {}},
                },
            ],
          });
        case 'tools/call':
          final name = '${params['name'] ?? ''}';
          final args = params['arguments'] is Map
              ? (params['arguments'] as Map).cast<String, dynamic>()
              : <String, dynamic>{};
          if (_inFlight >= 4) {
            return _error(id, -32000, 'too many concurrent tool calls');
          }
          _inFlight++;
          try {
            final value = await AnikumoMcpTools.call(name, args)
                .timeout(const Duration(seconds: 120));
            return _result(id, {
              'content': [
                {'type': 'text', 'text': jsonEncode(value)},
              ],
              'structuredContent': value,
              'isError': false,
            });
          } catch (e) {
            return _result(id, {
              'content': [
                {'type': 'text', 'text': '$e'},
              ],
              'isError': true,
            });
          } finally {
            _inFlight--;
          }
        default:
          return _error(id, -32601, 'method not found: $method');
      }
    } catch (e) {
      return _error(id, -32603, '$e');
    }
  }

  static Map<String, dynamic> _result(Object? id, Object? result) => {
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      };

  static Map<String, dynamic> _error(Object? id, int code, String msg) => {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': code, 'message': msg},
      };

  static const _toolDescriptions = {
    'list_sources': 'List installed manga sources (enabled/active/pinned)',
    'search_manga': 'Search manga by keyword in one or all enabled sources',
    'list_categories': 'List categories/tags of a source',
    'add_source': 'Install a manga source from URL or pasted code',
    'add_plugin': 'Register a plugin capability manifest (no code runs)',
    'remove_source': 'Remove an installed source (never local manga)',
    'set_source_enabled': 'Enable/disable a source plugin-style',
    'update_sources': 'Check source updates; apply:true installs them',
    'diagnose_source': 'Run popular/chapters/pages diagnosis on a source',
    'get_headers': 'List custom header NAMES for a source (values hidden)',
    'set_headers': 'Set custom request headers for a source',
    'adapt_headers': 'Auto-probe working request headers for a source',
    'configure_source': 'Set active/pinned/enabled for a source',
  };

  static Map<String, dynamic> _schema(
    Map<String, String> props, [
    List<String> required = const [],
  ]) =>
      {
        'type': 'object',
        'properties': {
          for (final e in props.entries) e.key: {'type': e.value},
        },
        if (required.isNotEmpty) 'required': required,
      };

  static final _toolSchemas = <String, Map<String, dynamic>>{
    'search_manga': _schema(
      {'keyword': 'string', 'sourceId': 'string', 'page': 'integer'},
      ['keyword'],
    ),
    'list_categories': _schema({'sourceId': 'string'}, ['sourceId']),
    'add_source': _schema({'url': 'string', 'code': 'string'}),
    'add_plugin': _schema({'manifest': 'object'}, ['manifest']),
    'remove_source': _schema({'sourceId': 'string'}, ['sourceId']),
    'set_source_enabled': _schema(
      {'sourceId': 'string', 'enabled': 'boolean'},
      ['sourceId', 'enabled'],
    ),
    'update_sources': _schema({'apply': 'boolean'}),
    'diagnose_source': _schema({'sourceId': 'string'}, ['sourceId']),
    'get_headers': _schema({'sourceId': 'string'}, ['sourceId']),
    'set_headers': _schema(
      {'sourceId': 'string', 'headers': 'object'},
      ['sourceId', 'headers'],
    ),
    'adapt_headers': _schema({'sourceId': 'string'}, ['sourceId']),
    'configure_source': _schema({
      'sourceId': 'string',
      'active': 'boolean',
      'pinned': 'boolean',
      'enabled': 'boolean',
    }, ['sourceId']),
  };
}
