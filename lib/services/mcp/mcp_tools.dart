import 'dart:convert';

import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/services/gap29/gap29_wiring.dart';
import 'package:anikumo/services/manga/js/js_manga_source.dart';
import 'package:anikumo/services/manga/local_manga_source.dart';
import 'package:anikumo/services/manga/manga_diagnostic_classify.dart';
import 'package:anikumo/services/manga/manga_header_probe.dart';
import 'package:anikumo/services/manga/manga_source.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';
import 'package:anikumo/services/manga/manga_source_updates.dart';
import 'package:anikumo/services/manga/manga_sources.dart';
import 'package:anikumo/services/mcp/mcp_server.dart';

/// B420: MCP tool implementations — external AI / Codex
/// control over manga sources. Every tool is a thin,
/// validated wrapper over the same registries the UI
/// uses; no tool can delete local imported manga, read
/// stored cookies/keys, or install from a credentialed
/// URL. Header VALUES are never returned (names only),
/// mirroring the diagnostics redaction rule.
class AnikumoMcpTools {
  AnikumoMcpTools._();

  static const toolNames = [
    'list_sources',
    'search_manga',
    'list_categories',
    'add_source',
    'add_plugin',
    'remove_source',
    'set_source_enabled',
    'update_sources',
    'diagnose_source',
    'get_headers',
    'set_headers',
    'adapt_headers',
    'configure_source',
  ];

  static Map<String, dynamic> _item(MangaItem m) => {
        'id': m.id,
        'title': m.title,
        'author': m.author,
        'status': m.status,
        'year': m.year,
        'tags': m.tags,
        'coverUrl': m.coverUrl,
        'source': m.source,
      };

  static String? _redactOrigin(String? origin) {
    if (origin == null) return null;
    final uri = Uri.tryParse(origin);
    if (uri == null || uri.userInfo.isEmpty) return origin;
    return uri.replace(userInfo: '').toString();
  }

  static MangaSource _requireSource(Map<String, dynamic> args) {
    final id = '${args['sourceId'] ?? ''}'.trim();
    final source = MangaSources.byId(id) ??
        MangaSources.allIncludingDisabled()
            .where((s) => s.id == id)
            .firstOrNull;
    if (source == null) throw ArgumentError('unknown sourceId: $id');
    return source;
  }

  static Future<Object?> call(
    String name,
    Map<String, dynamic> args,
  ) async {
    switch (name) {
      case 'list_sources':
        final activeId = MangaSources.activeOrNull()?.id;
        return {
          'sources': [
            for (final s in MangaSources.allIncludingDisabled())
              {
                'id': s.id,
                'name': s.name,
                'enabled': !MangaSources.isDisabled(s.id),
                'active': s.id == activeId,
                'pinned': MangaSources.isPinned(s.id),
                'local': s.id == LocalMangaSource.sourceId,
                if (s is JsBackedMangaSource) 'version': s.version,
                if (s is JsBackedMangaSource)
                  'origin': _redactOrigin(MangaSources.originOfKey(s.jsKey)),
              },
          ],
        };
      case 'search_manga':
        final keyword = '${args['keyword'] ?? ''}'.trim();
        if (keyword.isEmpty || keyword.length > 200) {
          throw ArgumentError('keyword required (max 200 chars)');
        }
        final page = ((args['page'] as num?)?.toInt() ?? 1).clamp(1, 1000);
        final sources = args['sourceId'] == null
            ? MangaSources.all()
            : [_requireSource(args)];
        final results = <String, dynamic>{};
        for (final s in sources.take(12)) {
          try {
            final items = await s
                .search(keyword, page: page)
                .timeout(const Duration(seconds: 25));
            results[s.id] = [for (final m in items.take(30)) _item(m)];
          } catch (e) {
            results[s.id] = {'error': '$e'};
          }
        }
        return {'keyword': keyword, 'page': page, 'results': results};
      case 'list_categories':
        final s = _requireSource(args);
        final tags = await s.tags().timeout(const Duration(seconds: 25));
        return {
          'sourceId': s.id,
          'categories': [
            for (final t in tags)
              {'id': t.id, 'name': t.name, 'group': t.groupLabel},
          ],
        };
      case 'add_source':
        final url = '${args['url'] ?? ''}'.trim();
        var code = '${args['code'] ?? ''}';
        String? origin;
        if (code.trim().isEmpty && url.isNotEmpty) {
          final uri = Uri.tryParse(url);
          if (uri == null ||
              (uri.scheme != 'http' && uri.scheme != 'https') ||
              uri.userInfo.isNotEmpty ||
              AnikumoMcpServer.isBlockedFetchHost(uri.host)) {
            throw ArgumentError(
              'url must be public http(s) without credentials',
            );
          }
          code = await dioMangaTextFetch(url) ?? '';
          origin = url;
          if (code.trim().isEmpty) {
            throw StateError('download failed or empty');
          }
        }
        if (code.trim().isEmpty) {
          throw ArgumentError('url or code required');
        }
        if (code.length > 2 * 1024 * 1024) {
          throw ArgumentError('source code too large (max 2MB)');
        }
        final legado = await MangaSources.importLegadoPackIfAny(code);
        if (legado != null) {
          return {'added': legado.added, 'mangaSources': legado.mangaCount};
        }
        final meta = await MangaSources.installCustomJs(
          code,
          origin: origin,
        );
        return {'key': meta.key, 'name': meta.name, 'version': meta.version};
      case 'add_plugin':
        final manifest = args['manifest'];
        if (manifest is! Map && manifest is! String) {
          throw ArgumentError('manifest object required');
        }
        final text = manifest is String ? manifest : jsonEncode(manifest);
        return {'registered': gapLoadPluginManifest(text)};
      case 'remove_source':
        final s = _requireSource(args);
        if (s.id == LocalMangaSource.sourceId) {
          throw ArgumentError('local library cannot be removed');
        }
        return {'removed': await MangaSources.removeInstalledBatch({s.id})};
      case 'set_source_enabled':
        final s = _requireSource(args);
        if (s.id == LocalMangaSource.sourceId) {
          throw ArgumentError('local library cannot be disabled');
        }
        final enabled = args['enabled'] == true;
        await MangaSources.setDisabled(s.id, !enabled);
        return {
          'sourceId': s.id,
          'enabled': !MangaSources.isDisabled(s.id),
        };
      case 'update_sources':
        final updates = await MangaSourceUpdates.check();
        if (args['apply'] == true && updates.isNotEmpty) {
          final r = await MangaSourceUpdates.apply(updates);
          return {
            'available': updates.length,
            'updated': r.updated,
            'failed': r.failed,
          };
        }
        return {
          'available': [
            for (final u in updates)
              {
                'name': u.name,
                'installed': u.installedVersion,
                'latest': u.latestVersion,
              },
          ],
        };
      case 'diagnose_source':
        return _diagnose(_requireSource(args));
      case 'get_headers':
        final id = _requireSource(args).id;
        return {
          'sourceId': id,
          // Names only: values may carry cookies/tokens.
          'headerNames': MangaSourceHeaders.forSource(id).keys.toList(),
        };
      case 'set_headers':
        final id = _requireSource(args).id;
        final raw = args['headers'];
        if (raw is! Map) throw ArgumentError('headers object required');
        await MangaSourceHeaders.save(id, {
          for (final e in raw.entries) '${e.key}': '${e.value}',
        });
        return {
          'sourceId': id,
          'headerNames': MangaSourceHeaders.forSource(id).keys.toList(),
        };
      case 'adapt_headers':
        final s = _requireSource(args);
        final items = await s
            .popular(limit: 5)
            .timeout(const Duration(seconds: 25));
        final targets = [
          for (final m in items)
            if (m.coverUrl.startsWith('http')) m.coverUrl,
        ];
        final result = await MangaHeaderProbe.probe(
          sourceId: s.id,
          targetUrls: targets,
          sourceRoot: s is JsBackedMangaSource ? s.declaredUrl : null,
        );
        return {
          'ok': result.ok,
          'tried': result.tried,
          'error': result.error,
          'headerNames': result.headers.keys.toList(),
        };
      case 'configure_source':
        final s = _requireSource(args);
        if (args['active'] == true) await MangaSources.setActive(s.id);
        if (args['pinned'] is bool &&
            MangaSources.isPinned(s.id) != args['pinned']) {
          await MangaSources.togglePin(s.id);
        }
        if (args['enabled'] is bool &&
            s.id != LocalMangaSource.sourceId) {
          await MangaSources.setDisabled(s.id, args['enabled'] != true);
        }
        return {
          'sourceId': s.id,
          'active': MangaSources.activeOrNull()?.id == s.id,
          'pinned': MangaSources.isPinned(s.id),
          'enabled': !MangaSources.isDisabled(s.id),
        };
      default:
        throw ArgumentError('unknown tool: $name');
    }
  }

  static Future<Map<String, dynamic>> _diagnose(MangaSource s) async {
    final steps = <Map<String, dynamic>>[];
    Future<void> step(String label, Future<int> Function() run) async {
      final sw = Stopwatch()..start();
      try {
        final count = await run().timeout(const Duration(seconds: 25));
        steps.add({'step': label, 'ok': true, 'count': count, 'ms': sw.elapsedMilliseconds});
      } catch (e) {
        final finding = classifyMangaDiagnostic(errorText: '$e');
        steps.add({
          'step': label,
          'ok': false,
          'error': '$e',
          'category': finding.category.name,
          'ms': sw.elapsedMilliseconds,
        });
      }
    }

    List<MangaItem> popular = const [];
    await step('popular', () async {
      popular = await s.popular(limit: 20);
      return popular.length;
    });
    if (popular.isNotEmpty) {
      List<MangaChapter> chapters = const [];
      await step('chapters', () async {
        chapters = await s.chapters(popular.first);
        return chapters.length;
      });
      if (chapters.isNotEmpty) {
        await step('pages', () async {
          final pages = await s.pages(popular.first, chapters.first);
          return pages.length;
        });
      }
    }
    return {'sourceId': s.id, 'name': s.name, 'steps': steps};
  }
}
