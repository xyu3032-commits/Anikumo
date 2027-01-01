import 'dart:convert';

import 'package:anikumo/services/wanshu/wanshu_engine.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/services/manga/js/venera_engine.dart';
import 'package:anikumo/services/manga/manga_source.dart';
import 'package:anikumo/services/manga/manga_adapt_utils.dart'
    show mangaIndexKeyedList;
import 'package:anikumo/services/manga/manga_source_shape.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';

/// Batch 199: the surface every JS-backed manga source
/// exposes, whichever engine runs it — the engine is
/// user-switchable （漫画设置 → 漫画引擎， default MangaKit),
/// and the settings panel, the image pipeline and the source
/// list program against this shared face instead of an
/// engine's concrete class. Both engines persist source
/// data, settings and cookies to the same store, so
/// switching engines loses nothing.
abstract class JsBackedMangaSource extends MangaSource {
  String get jsKey;
  String get displayName;
  String get version;
  String get fileName;

  /// The source's own code, for registry change detection.
  String get code;

  /// The source's declared site url, when it states one.
  String? get declaredUrl;

  Future<List<MangaSettingDef>> settingsSchema();
  Map<String, dynamic> settingValues();
  Future<void> writeSetting(String key, Object? value);
  Future<void> invokeSettingCallback(String key);

  Future<List<int>?> transformImageBytes({
    required String mode,
    required String originalUrl,
    String id = '',
    String ep = '',
    required List<int> raw,
  });

  Future<List<int>?> modifyImageBytes({
    required String code,
    required List<int> raw,
  });

  Future<Map<String, dynamic>?> loadFailedConfig({
    required String originalUrl,
    String id = '',
    String ep = '',
  });
}

/// A downloaded Venera JS source running on the QuickJS
/// runtime — the original Venera mechanism: the .js file from
/// the community index is downloaded, installed, and executed,
/// instead of being re-expressed as a declarative definition.
class JsMangaSource extends JsBackedMangaSource {
  JsMangaSource({
    required this.jsKey,
    required this.displayName,
    required this.version,
    required this.fileName,
    required String code,
  }) : engine = VeneraEngine(sourceKey: jsKey, code: code);

  /// The key in the Venera configs index (e.g. 'copy_manga').
  final String jsKey;
  final String displayName;
  final String version;
  final String fileName;
  final VeneraEngine engine;

  /// B417: see MangaKitMangaSource._exploreSeenIds.
  final Set<String> _exploreSeenIds = {};

  @override
  String get code => engine.code;

  @override
  String get id => 'js:$jsKey';

  @override
  String get name => displayName;

  @override
  String get description => 'JS 源 · v$version';

  @override
  bool get supportsTags => true;

  @override
  Future<List<MangaItem>> search(
    String keyword, {
    int limit = 30,
    int page = 1,
  }) async {
    final result = await engine.call('search', {
      'keyword': keyword,
      'page': page,
    });
    return _withThumbnailConfigs(mapJsComicList(result, sourceId: id));
  }

  @override
  Future<List<MangaItem>> popular({int limit = 20, int page = 1}) async {
    final result = await engine.call('explore', {'page': page});
    final items = mapJsComicList(result, sourceId: id);
    if (page == 1) {
      _exploreSeenIds
        ..clear()
        ..addAll(items.map((e) => e.id));
    } else if (items.isEmpty ||
        items.every((e) => _exploreSeenIds.contains(e.id))) {
      // B417: explore ignored the page; wildcard/blank
      // search is the paginating catalogue surface.
      for (final keyword in const ['*', '']) {
        try {
          final fallback = await search(keyword, limit: limit, page: page);
          if (fallback.isNotEmpty &&
              !fallback.every((e) => _exploreSeenIds.contains(e.id))) {
            _exploreSeenIds.addAll(fallback.map((e) => e.id));
            return fallback;
          }
        } catch (_) {}
      }
      return _withThumbnailConfigs(items);
    } else {
      _exploreSeenIds.addAll(items.map((e) => e.id));
    }
    if (items.isNotEmpty || page > 1) {
      return _withThumbnailConfigs(items);
    }
    // Sources without an explore section: fall back to a
    // blank-keyword search, which several sources treat as
    // their browse feed.
    try {
      return await search('', limit: limit, page: page);
    } catch (_) {
      // B398: same as the MangaKit host — empty explore
      // plus a failing blank search must not collapse
      // into "success, 0 items"; surface the failure.
      if (items.isEmpty) rethrow;
      return items;
    }
  }

  @override
  Future<List<MangaItem>> updated({int limit = 20, int page = 1}) =>
      popular(limit: limit, page: page);

  @override
  Future<List<MangaTag>> tags() async {
    try {
      final result = await engine.call('categories', const {});
      return mapJsCategories(result);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<MangaItem>> byTag(
    String tagId, {
    String? tagName,
    int limit = 30,
    int page = 1,
    String itemType = 'category',
  }) async {
    final name = (tagName == null || tagName.isEmpty) ? tagId : tagName;
    if (itemType == 'search') {
      return search(name, limit: limit, page: page);
    }
    final result = await engine.call('categoryComics', {
      'category': name,
      'param': tagId,
      'page': page,
    });
    return _withThumbnailConfigs(mapJsComicList(result, sourceId: id));
  }

  @override
  Future<List<MangaChapter>> chapters(MangaItem manga) async {
    final result = await engine.call('loadInfo', {'id': manga.id});
    // Batch 40: a non-Map reply means the bridge returned
    // garbage — that is a failure, not "this comic has no
    // chapters". Throw so the detail page shows its error
    // state with retry instead of a dead-end empty text.
    if (result is! Map) {
      throw StateError('$displayName 返回了无法识别的详情数据');
    }
    final chapters = mapJsChapters(
      unwrapJsDetails(result.cast<String, dynamic>()),
    );
    if (chapters.isNotEmpty) return chapters;
    // Batch 41: single-volume sources (nhentai, hitomi)
    // return a ComicDetails with NO chapters field at all —
    // in Venera the comic itself is the one episode and
    // loadEp ignores the ep id. Synthesize that episode or
    // the detail page dead-ends at 章节（0) with 开始阅读
    // disabled even though the source can serve every page.
    return [
      MangaChapter(
        id: manga.id,
        volume: null,
        chapter: null,
        title: '正文',
        language: '',
        pages: 0,
        publishedAt: null,
      ),
    ];
  }

  // ---- Batch 191: in-app source settings ---------------
  // The source's declared settings (schema from the
  // runtime, values in the persisted KV) rendered and
  // edited by the app's own UI — no trip to the source's
  // website.

  /// The declared settings schema, in declaration order.
  Future<List<MangaSettingDef>> settingsSchema() async {
    final result = await engine.call('settingsSchema', const {});
    if (result is! Map) return const [];
    return [
      for (final entry in result.entries)
        if (entry.value is Map)
          MangaSettingDef.fromJson(
            entry.key.toString(),
            (entry.value as Map).cast<String, dynamic>(),
          ),
    ];
  }

  /// Current setting values (schema defaults seeded at
  /// registration, user edits on top).
  Map<String, dynamic> settingValues() {
    try {
      final kv = jsonDecode(VeneraEngine.kvJsonFor(jsKey));
      if (kv is Map && kv['settings'] is Map) {
        return (kv['settings'] as Map).cast<String, dynamic>();
      }
    } catch (_) {}
    return const {};
  }

  /// Writes one setting value to the persisted KV and
  /// re-registers the source so the runtime picks it up.
  Future<void> writeSetting(String key, Object? value) async {
    Map<String, dynamic> kv;
    try {
      final decoded = jsonDecode(VeneraEngine.kvJsonFor(jsKey));
      kv = decoded is Map
          ? decoded.cast<String, dynamic>()
          : <String, dynamic>{};
    } catch (_) {
      kv = <String, dynamic>{};
    }
    final settings = kv['settings'] is Map
        ? (kv['settings'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    settings[key] = value;
    kv['settings'] = settings;
    kv['data'] = kv['data'] is Map ? kv['data'] : <String, dynamic>{};
    VeneraEngine.persistKv(jsKey, jsonEncode(kv));
    await engine.refreshRegistration();
  }

  /// Runs a callback-type setting inside the runtime.
  Future<void> invokeSettingCallback(String key) async {
    await engine.call('settingCallback', {'settingKey': key});
  }

  /// The source's own declared site URL, when its class
  /// declares one (`url = "..."`), for the info panel.
  String? _declaredUrlCache;
  bool _declaredUrlResolved = false;
  String? get declaredUrl {
    // B409 perf: derivation regex-scans the whole source
    // script; it was re-run on every access.
    if (!_declaredUrlResolved) {
      _declaredUrlResolved = true;
      _declaredUrlCache = deriveMangaSiteUrl(engine.code);
    }
    return _declaredUrlCache;
  }

  @override
  Future<MangaCommentsPage?> loadComments(
    MangaItem manga, {
    String? subId,
    int page = 1,
    String? replyTo,
  }) async {
    // B347: failures throw (the page shows error + retry);
    // null means only "this source has no comments" — the
    // old catch-all conflated a network failure with that.
    final result = await engine.call('loadComments', {
      'id': manga.id,
      'subId': subId ?? manga.id,
      'page': page,
      'replyTo': replyTo,
    });
    if (result is! Map) return null;
    final raw = result['comments'];
    if (raw is! List) return null;
    return MangaCommentsPage(
      comments: [
        for (final entry in raw)
          if (entry is Map) MangaComment.fromMap(entry.cast<String, dynamic>()),
      ],
      maxPage: result['maxPage'] is num
          ? (result['maxPage'] as num).toInt()
          : 1,
    );
  }

  @override
  Future<void> sendComment(
    MangaItem manga, {
    String? subId,
    required String content,
    String? replyTo,
  }) async {
    await engine.call('sendComment', {
      'id': manga.id,
      'subId': subId ?? manga.id,
      'content': content,
      'replyTo': replyTo,
    });
  }

  @override
  Future<List<MangaPage>> pages(MangaItem manga, MangaChapter chapter) async {
    final result = await engine.call('loadEp', {
      'id': manga.id,
      'ep': chapter.id,
    });
    if (result is! Map) {
      throw StateError('$displayName 返回了无法识别的章节数据');
    }
    final pages = mapJsPages(result.cast<String, dynamic>());
    return _withImageConfigs(pages, manga, chapter);
  }

  @override
  Future<MangaItem?> details(MangaItem manga) async {
    final result = await engine.call('loadInfo', {'id': manga.id});
    if (result is! Map) return null;
    final item = mapJsDetails(
      unwrapJsDetails(result.cast<String, dynamic>()),
      manga,
    );
    final configured = await _withThumbnailConfigs([item]);
    return configured.first;
  }

  /// Batch 88: run the source's `comic.onImageLoad` hook over
  /// a chapter's pages (one batched engine call; the hook may
  /// be async and may do its own requests). Best-effort: any
  /// failure keeps the pages exactly as loadEp mapped them.
  Future<List<MangaPage>> _withImageConfigs(
    List<MangaPage> pages,
    MangaItem manga,
    MangaChapter chapter,
  ) async {
    if (pages.isEmpty) return pages;
    try {
      final configs = await engine.call('imageConfigs', {
        'urls': [for (final page in pages) page.url],
        'id': manga.id,
        'ep': chapter.id,
      });
      return applyImageConfigs(pages, configs);
    } catch (_) {
      return pages;
    }
  }

  /// Batch 102: run the registered `onResponse` byte
  /// transform (see the dispatcher's transform registry) over
  /// [raw] — the bytes downloaded from the config's url.
  /// [mode] is 'image' for chapter pages or 'thumb' for
  /// covers; [originalUrl] is the url the hook was originally
  /// called with; [id]/[ep] let a cold registry re-run the
  /// image hook. Returns null when no transform applies or
  /// the transform produced nothing usable — callers fall
  /// back to the raw bytes, which is never worse than the
  /// pre-batch-102 behavior.
  Future<List<int>?> transformImageBytes({
    required String mode,
    required String originalUrl,
    String id = '',
    String ep = '',
    required List<int> raw,
  }) async {
    try {
      final result = await engine.call('transformImage', {
        'mode': mode,
        'url': originalUrl,
        'id': id,
        'ep': ep,
        'dataB64': base64Encode(raw),
      });
      if (result is Map && result['ok'] == true) {
        final b64 = result['dataB64']?.toString() ?? '';
        if (b64.isNotEmpty) return base64Decode(b64);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Batch 103: runs a config's `modifyImage` code string
  /// over downloaded page bytes (image descramble). Null on
  /// any failure — the caller displays the raw bytes.
  Future<List<int>?> modifyImageBytes({
    required String code,
    required List<int> raw,
  }) async {
    try {
      final result = await engine.call('modifyImage', {
        'code': code,
        'dataB64': base64Encode(raw),
      });
      if (result is Map && result['ok'] == true) {
        final b64 = result['dataB64']?.toString() ?? '';
        if (b64.isNotEmpty) return base64Decode(b64);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Batch 103: asks the page's registered `onLoadFailed`
  /// for a replacement config after a failed download.
  /// Returns the normalized config map, or null when the
  /// source offered none.
  Future<Map<String, dynamic>?> loadFailedConfig({
    required String originalUrl,
    String id = '',
    String ep = '',
  }) async {
    try {
      final result = await engine.call('loadFailed', {
        'url': originalUrl,
        'id': id,
        'ep': ep,
      });
      if (result is Map) return result.cast<String, dynamic>();
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Batch 103: `comic.loadThumbnails` — detail-screen
  /// preview page urls. Sources without the hook answer
  /// null in the engine, which maps to an empty list here.
  @override
  Future<List<String>> loadThumbnails(MangaItem manga) async {
    try {
      final result = await engine.call('loadThumbnails', {'id': manga.id});
      if (result is List) {
        return [
          for (final url in result)
            if (url is String && url.isNotEmpty) url,
        ];
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  /// Batch 88: run `comic.onThumbnailLoad` over list/detail
  /// covers the same way. Sources without the hook answer
  /// null and the items pass through untouched.
  Future<List<MangaItem>> _withThumbnailConfigs(List<MangaItem> items) async {
    if (items.isEmpty) return items;
    try {
      // Batch 96: a 6 s cap on the cover-hook pass. A
      // homepage-sized result (100-300 covers) whose
      // onThumbnailLoad does per-cover work used to gate
      // the WHOLE list behind it — the explore grid showed
      // a skeleton while covers were still being signed.
      // On timeout the catch below returns the list
      // untouched (covers load from their raw URLs), which
      // is the same degradation as a failing hook.
      final configs = await engine
          .call('thumbnailConfigs', {
            'urls': [for (final item in items) item.coverUrl],
          })
          .timeout(const Duration(seconds: 6));
      return applyThumbnailConfigs(items, configs);
    } catch (_) {
      return items;
    }
  }

  @override
  Future<MangaAccountInfo?> accountInfo() async {
    final result = await engine.call('account', const {});
    if (result is! Map) return null;
    final info = mapJsAccountInfo(
      result.cast<String, dynamic>(),
      sessionOpen: MangaAccountSessions.isLoggedIn(jsKey),
    );
    return info.hasLogin ? info : null;
  }

  @override
  Future<void> login(String username, String password) async {
    await engine.call('login', {'username': username, 'password': password});
    await MangaAccountSessions.markLoggedIn(jsKey);
  }

  @override
  Future<void> logout() async {
    try {
      await engine.call('logout', const {});
    } finally {
      await MangaAccountSessions.markLoggedOut(jsKey);
    }
  }
}

/// Maps a dispatcher 'account' probe result to the model.
/// Pure — the unit-testable half of batch 74's login support.
MangaAccountInfo mapJsAccountInfo(
  Map<String, dynamic> json, {
  required bool sessionOpen,
}) {
  final website = json['registerWebsite']?.toString() ?? '';
  return MangaAccountInfo(
    hasLogin: json['hasLogin'] == true,
    hasLogout: json['hasLogout'] == true,
    isLoggedIn: json['hasToken'] == true || sessionOpen,
    registerWebsite: website.isEmpty ? null : website,
  );
}

/// Batch 74: which JS sources hold an account session opened
/// through the login page. Cookie-based sources (jm shape)
/// keep no token in their KV for the bridge's isLogged check
/// to find, so the host tracks the session itself; the
/// source's own logout + KV token clearing still run through
/// the engine on sign-out.
class MangaAccountSessions {
  MangaAccountSessions._();

  static List<String> _keys() {
    try {
      final raw = GStorage.getSetting(SettingsKeys.mangaAccountSessionsJson);
      if (raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return const [];
  }

  static bool isLoggedIn(String jsKey) => _keys().contains(jsKey);

  static Future<void> markLoggedIn(String jsKey) async {
    final keys = _keys();
    if (keys.contains(jsKey)) return;
    await GStorage.putSetting(
      SettingsKeys.mangaAccountSessionsJson,
      jsonEncode([...keys, jsKey]),
    );
  }

  static Future<void> markLoggedOut(String jsKey) async {
    final keys = _keys();
    if (!keys.contains(jsKey)) return;
    await GStorage.putSetting(
      SettingsKeys.mangaAccountSessionsJson,
      jsonEncode(keys.where((k) => k != jsKey).toList()),
    );
  }
}

/// B412: readable text from string/number, a localized
/// map ({en:.., 'zh-hans':..}), a {name|title} object, or
/// a list of those — never "[object Object]"-style garbage
/// from stringifying a map.
String _jsText(dynamic v) {
  if (v == null) return '';
  if (v is String) return v.trim();
  if (v is num) return '$v';
  if (v is List) {
    return v.map(_jsText).where((s) => s.isNotEmpty).join(', ');
  }
  if (v is Map) {
    for (final k in const [
      'en',
      'zh-hans',
      'zh',
      'ja',
      'name',
      'title',
      'label',
      'url',
      'src',
    ]) {
      final s = _jsText(v[k]);
      if (s.isNotEmpty) return s;
    }
    for (final e in v.values) {
      final s = _jsText(e);
      if (s.isNotEmpty) return s;
    }
  }
  return '';
}

String _jsPick(Map<dynamic, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final s = _jsText(m[k]);
    if (s.isNotEmpty) return s;
  }
  return '';
}

/// Maps one Venera `Comic` JSON object to a [MangaItem].
/// Pure and synchronous — the unit-testable half of the JS
/// source support.
MangaItem mapJsComic(Map<String, dynamic> json, {required String sourceId}) {
  final tags = <String>[];
  final attrs = json['attributes'] is Map
      ? json['attributes'] as Map<dynamic, dynamic>
      : const <dynamic, dynamic>{};
  String pick(List<String> keys) {
    final top = _jsPick(json, keys);
    return top.isNotEmpty ? top : _jsPick(attrs, keys);
  }

  final rawTags = json['tags'] ?? json['genres'] ?? attrs['tags'];
  void addTag(dynamic tag) {
    final s = tag is Map
        ? (_jsPick(tag, const ['name', 'title', 'label']).isNotEmpty
              ? _jsPick(tag, const ['name', 'title', 'label'])
              : (tag['attributes'] is Map
                    ? _jsPick(tag['attributes'] as Map, const ['name'])
                    : ''))
        : _jsText(tag);
    if (s.isNotEmpty) tags.add(s);
  }

  if (rawTags is List) {
    rawTags.forEach(addTag);
  } else if (rawTags is Map) {
    // Details-style grouped tags: {group: [names]} or
    // flat {group: name}.
    for (final group in rawTags.values) {
      if (group is List) {
        group.forEach(addTag);
      } else {
        addTag(group);
      }
    }
  } else if (rawTags is String && rawTags.isNotEmpty) {
    tags.addAll(
      rawTags
          .split(RegExp(r'[,，、]'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty),
    );
  }
  return MangaItem(
    id: pick(const [
      'id',
      'comicId',
      'mangaId',
      'bookId',
      'uuid',
      'slug',
      'path_word',
    ]),
    title: pick(const ['title', 'name', 'bookName', 'comicName', 'label']),
    description: pick(const [
      'description',
      'desc',
      'summary',
      'brief',
      'intro',
    ]),
    coverUrl: pick(const [
      'cover',
      'coverUrl',
      'cover_url',
      'thumbnail',
      'thumb',
      'image',
      'img',
      'pic',
      'poster',
    ]),
    author: pick(const [
      'subtitle',
      'subTitle',
      'author',
      'authors',
      'artist',
      'writer',
    ]),
    status: normalizeMangaStatus(
      pick(const ['status', 'state', 'serialStatus', 'updateStatus', 'comicStatus', 'mangaStatus', 'serial_status', 'isFinished', 'finished']),
    ),
    year: null,
    tags: tags,
    source: sourceId,
    // B379 （高4): carry the rating when the source
    // reports one, so the suggestive filter can act.
    contentRating:
        (json['contentRating'] ?? json['ageRating'])?.toString() ?? '',
  );
}

/// Maps a dispatcher result ({comics: [...]} — or a bare list —
/// from search / explore / categoryComics) to items. Explore
/// results may be a list of SECTIONS ({title, comics: [...]},
/// the multi-part explore shape verified against manga_dex.js)
/// or a map carrying sections under 'sections'/'parts'; both
/// are flattened to their comics.
List<MangaItem> mapJsComicList(dynamic result, {required String sourceId}) {
  // B412: every envelope alias, nested included
  // ({data:{list:[...]}} previously flattened to a
  // successful empty page). A non-empty list under a
  // later key beats an empty one under an earlier key.
  const listKeys = [
    'comics',
    'items',
    'list',
    'results',
    'data',
    'manga',
    'rows',
    'records',
    'content',
    'books',
    'entries',
    'sections',
    'parts',
  ];
  List<dynamic>? dig(dynamic node, int depth) {
    if (node is List) return node;
    if (node is! Map || depth > 4) return null;
    List<dynamic>? empty;
    for (final k in listKeys) {
      final v = node[k];
      if (v is List) {
        if (v.isNotEmpty) return v;
        empty ??= v;
      } else if (v is Map) {
        final inner = dig(v, depth + 1);
        if (inner != null && inner.isNotEmpty) return inner;
        empty ??= inner;
      }
    }
    return empty;
  }

  var raw = dig(result, 0);
  // Batch 37: some sources' explore returns a map keyed by
  // SECTION TITLE ({推荐: [...], 热门: [...]}) — copy_manga
  // among them. Its home section and explore tab read as
  // permanently empty because only the comics/sections/parts
  // keys were consulted. Flatten the values instead.
  if ((raw == null || raw.isEmpty) && result is Map) {
    final flattened = [
      for (final value in result.values)
        if (value is List) ...value,
    ];
    if (flattened.isNotEmpty) raw = flattened;
  }
  if (raw is! List) return const [];
  final items = <MangaItem>[];
  void addEntry(dynamic entry) {
    // B412: bare string/number entry is an id-only comic.
    if (entry is String || entry is num) {
      final id = '$entry'.trim();
      if (id.isEmpty) return;
      items.add(mapJsComic({'id': id, 'title': id}, sourceId: sourceId));
      return;
    }
    if (entry is! Map) return;
    // B418: non-string keys must not die on cast/index.
    final map = <String, dynamic>{
      for (final e in entry.entries) e.key.toString(): e.value,
    };
    // A section, not a comic: a list under any alias and
    // no comic identity of its own.
    if (map['id'] == null && map['cover'] == null) {
      for (final k in listKeys) {
        final nested = map[k];
        if (nested is List) {
          for (final inner in nested) {
            addEntry(inner);
          }
          return;
        }
      }
    }
    items.add(mapJsComic(map, sourceId: sourceId));
  }

  for (final entry in raw) {
    addEntry(entry);
  }
  // Batch 185: an entry whose id never materialized cannot
  // be opened (every detail call keys on the id) — the
  // cross-source merge filters these, but single-source
  // lists reached the UI with them and died on tap.
  final beforeFilter = items.length;
  items.removeWhere((item) => item.id.trim().isEmpty);
  // Batch 188: a page whose entries ALL dropped is not
  // an empty page — the source answered with a shape
  // this build cannot read. Returning [] made the UI
  // latch "no more content" mid-list; throwing lands
  // the call on the retry path instead, where it
  // belongs. (A genuinely empty page has no entries
  // at all and still returns [].)
  if (beforeFilter > 0 && items.isEmpty) {
    throw StateError('这一页的条目都缺少可用标识，无法打开');
  }
  final kept = WanShuEngine.dedupeIndices([for (final i in items) i.id]);
  return kept == null ? items : [for (final i in kept) items[i]];
}

/// Some sources wrap ComicDetails in a {comic: {...}}
/// envelope (B412: also {data: {...}} / {result: {...}});
/// merge it over the outer map so chapters/tags sit at
/// the top. Outer chapter aliases survive the merge.
Map<String, dynamic> unwrapJsDetails(Map<String, dynamic> result) {
  for (final k in const ['comic', 'data', 'result']) {
    final inner = result[k];
    if (inner is Map &&
        (inner['title'] != null ||
            inner['name'] != null ||
            inner['chapters'] != null ||
            inner['eps'] != null ||
            inner['episodes'] != null)) {
      return {
        ...result,
        ...inner.cast<String, dynamic>(),
        for (final ck in const ['chapters', 'eps', 'episodes', 'chapterList'])
          if (result[ck] != null) ck: result[ck],
      };
    }
  }
  return result;
}

/// Maps Venera category definitions to the zone's tag model.
/// Entries are strings or {name, key} objects.
List<MangaTag> mapJsCategories(dynamic result) {
  if (result is! List) return const [];
  final tags = <MangaTag>[];
  for (final entry in result) {
    if (entry is String) {
      if (entry.isNotEmpty) {
        tags.add(MangaTag(id: entry, name: entry, group: ''));
      }
    } else if (entry is Map) {
      final name =
          (entry['name'] ?? entry['title'] ?? entry['label'] ?? '')
              .toString();
      if (name.isEmpty) continue;
      final key =
          (entry['key'] ?? entry['id'] ?? entry['param'] ?? name)
              .toString();
      tags.add(
        MangaTag(
          id: key,
          name: name,
          group: entry['group']?.toString() ?? '',
          itemType: entry['itemType']?.toString() ?? 'category',
          label: entry['label']?.toString() ?? '',
        ),
      );
    }
  }
  return tags;
}

/// Flattens a ComicDetails `chapters` value into reading order.
/// Venera shapes: {groupTitle: {epId: epTitle}} (insertion
/// order preserved by the JS normalization pass) or a list of
/// {id, title}.
List<MangaChapter> mapJsChapters(Map<String, dynamic> details) {
  // B412: chapter-list aliases + nested envelope
  // ({data:{eps:[...]}}); a non-empty alias beats an
  // empty one. Group maps fall through untouched.
  const chapterKeys = [
    'chapters',
    'eps',
    'episodes',
    'chapterList',
    'list',
    'items',
    'results',
    'data',
  ];
  dynamic raw;
  dynamic node = details;
  for (var depth = 0; depth < 4 && node is Map; depth++) {
    dynamic next;
    var found = false;
    for (final k in chapterKeys) {
      final v = node[k];
      if (v is List && v.isNotEmpty) {
        raw = v;
        found = true;
        break;
      }
      if (v is Map && v.isNotEmpty && raw == null) raw = v;
      if (v is List && raw == null) raw = v;
      if (v is Map && next == null && chapterKeys.any((kk) => v[kk] != null)) {
        next = v;
      }
    }
    if (found) break;
    // A group map under chapters/eps/... is the raw value
    // itself; only descend when it looks like an envelope.
    if (next == null) break;
    node = next;
    raw = null;
  }
  // Entry id/title aliases, shared by list and group forms.
  String entryId(Map<dynamic, dynamic> m) => _jsPick(m, const [
    'id',
    'epId',
    'ep_id',
    'chapterId',
    'chapter_id',
    'key',
    'url',
    'href',
    'path',
  ]);
  String entryTitle(Map<dynamic, dynamic> m) =>
      _jsPick(m, const ['title', 'name', 'chapterTitle', 'label']);
  final chapters = <MangaChapter>[];
  final seenIds = <String>{};
  void add(String id, String title) {
    if (id.isEmpty) return;
    // Batch 185: duplicate episode ids (a group map that
    // repeats an id, a list with the same chapter twice)
    // collide in the download index and confuse reader
    // chapter lookup. First occurrence wins, order kept.
    // (No reordering: the contract is the source's order —
    // both oldest-first and newest-first sources exist.)
    if (!seenIds.add(id)) return;
    chapters.add(
      MangaChapter(
        id: id,
        volume: null,
        chapter: parseJsChapterNumber(title),
        title: title,
        language: '',
        pages: 0,
        publishedAt: null,
      ),
    );
  }

  if (raw is Map) {
    for (final entry in raw.entries) {
      final group = entry.value;
      if (group is String || group is num) {
        // Flat {epId: title} map (no groups).
        add(entry.key.toString(), group.toString());
      } else if (group is Map) {
        // Group envelope {list: [...]} or {epId: title|{...}}.
        final innerList = [
          for (final k in chapterKeys)
            if (group[k] is List) group[k] as List,
        ].firstOrNull;
        if (innerList != null) {
          for (final item in innerList) {
            if (item is Map) {
              add(entryId(item), entryTitle(item));
            } else if (item != null) {
              add(item.toString(), item.toString());
            }
          }
        } else {
          for (final inner in group.entries) {
            final v = inner.value;
            add(inner.key.toString(), v is Map ? entryTitle(v) : _jsText(v));
          }
        }
      } else if (group is List) {
        for (final item in group) {
          if (item is Map) {
            add(entryId(item), entryTitle(item));
          } else if (item != null) {
            // String/number chapter entry inside a group
            // was dropped before.
            add(item.toString(), item.toString());
          }
        }
      }
    }
  } else if (raw is List) {
    for (final entry in raw) {
      if (entry is Map) {
        final nested = entry['chapter'];
        if (nested is Map && entryId(entry).isEmpty) {
          add(entryId(nested), entryTitle(nested));
        } else {
          add(entryId(entry), entryTitle(entry));
        }
      } else if (entry != null) {
        add(entry.toString(), entry.toString());
      }
    }
  }
  return chapters;
}

/// Best-effort chapter number from an episode title
/// ('第12话' / 'Chapter 12.5' / '12 - …').
String? parseJsChapterNumber(String title) {
  final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(title);
  return match?.group(1);
}

/// Maps a loadEp result ({images: [...]}) to pages. Images are
/// URL strings, or {url, headers} objects on sources whose CDN
/// needs per-image headers.
List<MangaPage> mapJsPages(Map<String, dynamic> result) {
  // B412: page-list aliases + nested envelope
  // ({data:{images:[...]}}); non-empty beats empty.
  const pageKeys = [
    'images',
    'pages',
    'urls',
    'list',
    'items',
    'results',
    'data',
  ];
  dynamic images;
  dynamic node = result;
  for (var depth = 0; depth < 4 && node is Map; depth++) {
    dynamic next;
    var found = false;
    for (final k in pageKeys) {
      final v = node[k];
      if (v is List && v.isNotEmpty) {
        images = v;
        found = true;
        break;
      }
      if (v is List && images == null) images = v;
      if (v is Map && next == null && pageKeys.any((kk) => v[kk] != null)) {
        next = v;
      }
    }
    if (found || next == null) break;
    node = next;
    images = null;
  }
  // B403: page-HTML fallback — a source that returns the
  // chapter markup (html/body/content) instead of a URL
  // list still yields pages via lazy-attr/srcset/background
  // extraction, instead of an empty chapter.
  // B419: index-keyed {images:{1:url,2:url}}.
  if (images is! List || images.isEmpty) {
    images = mangaIndexKeyedList(result['images'] ?? result['pages']) ??
        images;
  }
  if (images is! List || images.isEmpty) {
    final html = result['html'] ?? result['body'] ?? result['content'];
    if (html is String && html.contains('<')) {
      images = extractMangaPageUrlsFromHtml(
        html,
        baseUrl: result['url']?.toString(),
      );
    }
  }
  if (images is! List) return const [];
  final fallbackHeaders = <String, String>{};
  final rawHeaders = result['imageHeaders'] ?? result['headers'];
  if (rawHeaders is Map) {
    for (final entry in rawHeaders.entries) {
      fallbackHeaders[entry.key.toString()] = entry.value.toString();
    }
  }
  // Batch 185: page URLs are validated and deduplicated
  // here, at the one exit every JS source's page list
  // passes through. Empty strings (a map entry whose url
  // stringified to ''), non-URL junk and non-http(s)/file
  // schemes used to become pages verbatim — each one a
  // guaranteed broken page in the reader and a phantom
  // entry in the progress denominator; duplicates rendered
  // twice and counted twice. Order is preserved.
  final pages = <MangaPage>[];
  final seen = <String>{};
  void addPage(String url, Map<String, String> headers) {
    final cleaned = url.trim();
    if (cleaned.isEmpty) return;
    if (!cleaned.startsWith('http://') &&
        !cleaned.startsWith('https://') &&
        !cleaned.startsWith('file://')) {
      return;
    }
    if (!seen.add(cleaned)) return;
    pages.add(MangaPage(cleaned, headers: headers));
  }

  for (final image in images) {
    if (image is String && image.contains('<img')) {
      // B403: an entry that is itself an <img> tag.
      for (final url in extractMangaPageUrlsFromHtml(image)) {
        addPage(url, fallbackHeaders);
      }
    } else if (image is String) {
      addPage(image, fallbackHeaders);
    } else if (image is Map) {
      addPage(
        _jsPick(image, const [
          'url',
          'src',
          'href',
          'link',
          'path',
          'image',
          'img',
        ]),
        {
          ...fallbackHeaders,
          if (image['headers'] is Map)
            for (final entry in (image['headers'] as Map).entries)
              entry.key.toString(): entry.value.toString(),
        },
      );
    }
  }
  return pages;
}

/// Batch 88: applies `comic.onImageLoad` results (a list
/// parallel to [pages]; null entries mean "no change") to a
/// chapter's pages. A config may replace the URL and add or
/// override headers. Configs asking for a non-GET request are
/// not honored — the reader loads pages with GET only — and
/// local (downloaded) pages are never rewritten.
List<MangaPage> applyImageConfigs(List<MangaPage> pages, dynamic configs) {
  if (configs is! List) return pages;
  return [
    for (var i = 0; i < pages.length; i++)
      _applyImageConfig(pages[i], i < configs.length ? configs[i] : null),
  ];
}

/// Batch 103: applies ONE normalized hook config to a page —
/// also the entry point for `onLoadFailed` replacement
/// configs, which arrive one at a time after a failed load.
MangaPage applyImageConfigToPage(MangaPage page, dynamic config) =>
    _applyImageConfig(page, config, fromFallback: true);

MangaPage _applyImageConfig(
  MangaPage page,
  dynamic config, {
  bool fromFallback = false,
}) {
  if (config is! Map || page.url.startsWith('file://')) return page;
  final method = config['method']?.toString().toUpperCase();
  if (method != null && method.isNotEmpty && method != 'GET') return page;
  final url = config['url']?.toString() ?? '';
  final modify = config['modify']?.toString() ?? '';
  final effectiveUrl = url.isNotEmpty ? url : page.url;
  // Registration keying differs by pass: the initial pass
  // registered the hook functions under the page's ORIGINAL
  // url (the one the hook was called with — batch 102),
  // while an onLoadFailed replacement was registered under
  // its own url by the dispatcher.
  final markerKey = fromFallback ? effectiveUrl : page.url;
  return MangaPage(
    effectiveUrl,
    headers: {...page.headers, ..._configHeaders(config['headers'])},
    // Batch 102: the dispatcher flags configs whose hook
    // carried an onResponse; the transform is keyed by the
    // page's ORIGINAL url.
    transformOf: config['transform'] == true ? markerKey : page.transformOf,
    // Batch 103: modifyImage code string and onLoadFailed
    // presence, same keying. A replacement config without
    // its own markers keeps the originals (the fallback hook
    // speaks for the same logical page).
    modifyCode: modify.isNotEmpty ? modify : page.modifyCode,
    fallbackOf: config['fallback'] == true ? markerKey : page.fallbackOf,
    descramble: config['descramble']?.toString() ?? page.descramble,
  );
}

/// Batch 88: applies `comic.onThumbnailLoad` results to
/// items' covers the same way (URL replacement + headers,
/// which the cover widgets pass as `item.coverHeaders`).
List<MangaItem> applyThumbnailConfigs(List<MangaItem> items, dynamic configs) {
  if (configs is! List) return items;
  return [
    for (var i = 0; i < items.length; i++)
      _applyThumbnailConfig(items[i], i < configs.length ? configs[i] : null),
  ];
}

MangaItem _applyThumbnailConfig(MangaItem item, dynamic config) {
  if (config is! Map || item.coverUrl.isEmpty) return item;
  final method = config['method']?.toString().toUpperCase();
  if (method != null && method.isNotEmpty && method != 'GET') return item;
  final url = config['url']?.toString() ?? '';
  final headers = _configHeaders(config['headers']);
  // Batch 102: a transform-only config (same url, no extra
  // headers) is still a change — the cover bytes must go
  // through the registered onResponse.
  final transform = config['transform'] == true;
  if (url.isEmpty && headers.isEmpty && !transform) return item;
  return item.copyWith(
    coverUrl: url.isNotEmpty ? url : item.coverUrl,
    headers: {...item.headers, ...headers},
    coverTransformOf: transform ? item.coverUrl : null,
  );
}

Map<String, String> _configHeaders(dynamic raw) {
  if (raw is! Map) return const {};
  return {
    for (final entry in raw.entries)
      entry.key.toString(): entry.value.toString(),
  };
}

/// Merges a ComicDetails payload into the list-level item.
MangaItem mapJsDetails(Map<String, dynamic> details, MangaItem base) {
  // B412: pass the whole payload through mapJsComic's
  // alias handling instead of a whitelist that dropped
  // name/coverUrl/author/desc spellings; base fills gaps.
  final rich = mapJsComic({...details, 'id': base.id}, sourceId: base.source);
  return base.copyWith(
    title: rich.title.isNotEmpty ? rich.title : base.title,
    description: rich.description.isNotEmpty
        ? rich.description
        : base.description,
    coverUrl: rich.coverUrl.isNotEmpty ? rich.coverUrl : base.coverUrl,
    author: rich.author.isNotEmpty ? rich.author : base.author,
    status: rich.status.isNotEmpty ? rich.status : base.status,
    tags: rich.tags.isNotEmpty ? rich.tags : base.tags,
    contentRating: rich.contentRating.isNotEmpty
        ? rich.contentRating
        : base.contentRating,
  );
}

/// Batch 191: one entry of a JS source's declared
/// settings schema, as reported by the runtime.
class MangaSettingDef {
  const MangaSettingDef({
    required this.key,
    required this.title,
    required this.type,
    required this.options,
    required this.defaultValue,
    required this.validator,
    required this.buttonText,
    required this.hasCallback,
  });

  factory MangaSettingDef.fromJson(String key, Map<String, dynamic> json) {
    return MangaSettingDef(
      key: key,
      title: (json['title'] as String?) ?? key,
      type: (json['type'] as String?) ?? 'input',
      options: [
        if (json['options'] is List)
          for (final option in json['options'] as List)
            if (option is Map)
              (
                value: option['value']?.toString() ?? '',
                text:
                    option['text']?.toString() ??
                    option['value']?.toString() ??
                    '',
              )
            else
              (value: option.toString(), text: option.toString()),
      ],
      defaultValue: json['defaultValue'],
      validator: json['validator'] as String?,
      buttonText: json['buttonText'] as String?,
      hasCallback: json['hasCallback'] == true,
    );
  }

  final String key;
  final String title;

  /// select / input / switch / callback (anything else
  /// renders as a text input).
  final String type;
  final List<({String value, String text})> options;
  final Object? defaultValue;
  final String? validator;
  final String? buttonText;
  final bool hasCallback;
}
