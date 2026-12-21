import 'dart:convert';

import 'package:liuguang_core/liuguang_core.dart' show MediaItem;

import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/services/liuguang/tmdb_enrich.dart' show TmdbWork;

/// Batch 316: AI recommendation assistant — pure logic.
///
/// The model only ever outputs a structured plan (zones,
/// keywords, candidate titles + one-line reasons). Every
/// card the user sees is resolved against a real data
/// source by the service layer; a candidate title that no
/// source can find is dropped, never faked. This file is
/// the testable core: Responses API request/response
/// shapes, plan parsing with an honest keyword fallback,
/// card assembly, and the on-device chat history codec.

/// OpenMinds serves the Responses API only
/// (chat/completions is a designed 404 there). Direct
/// calls happen only with the user's own key.
const String kOpenMindsBaseUrl = 'https://openminds.one/v1';

/// Batch 316 (user ruling): no AI key ships inside the
/// app. The default channel is a Supabase Edge Function
/// relay that holds the key server-side, forwards the
/// same Responses-shaped body and passes the response
/// through untouched; the app sends the anon key plus a
/// random per-device id header for rate limiting.
///
/// The relay endpoint and its anon (publishable) key —
/// public-safe by design, embedded as constants. The
/// relay enforces a per-device daily limit (429
/// daily_limit) and a model whitelist.
const String kAiRelayUrl =
    'https://vhrhjxdengbvxqsutqxb.supabase.co/functions/v1/anikumo-ai';
const String kAiRelayAnonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZocmhqeGRlbmdidnhxc3V0cXhiIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc1OTIyMTUsImV4cCI6MjExMzE2ODIxNX0.Lt0-VXzIdjPa9sp_PiJ9ylYiqq53pkO3bA6C-lgK0tc';

/// Batch 342 (user ruling 2026-12-22): the app relay serves
/// the Slexer DeepSeek model only — no relay model choice,
/// no fallback channels. A user-filled key still goes
/// direct and may name any model the user's own account
/// can use; empty falls back to the default.
const String kAiAssistantDefaultModel = 'deepseek-v4.1-flash-1214';

/// Batch 342: relay-only model resolution. Direct keys keep
/// their own free-form model name; empty falls back to the
/// default deepseek model. Pure.
String resolveAiAssistantModel(String stored, {required bool direct}) {
  if (!direct) return kAiAssistantDefaultModel;
  final model = stored.trim();
  return model.isEmpty ? kAiAssistantDefaultModel : model;
}

/// Which channel a request takes: the user's own key
/// (direct to their provider) wins; otherwise the app relay
/// (Slexer DeepSeek only).
enum AiChannel { direct, relay }

AiChannel resolveAiChannel(String userKey) {
  return userKey.trim().isNotEmpty ? AiChannel.direct : AiChannel.relay;
}

/// Chinese source string (for S.t) naming the active
/// channel in the page subtitle. Pure.
String aiChannelLabelKey(AiChannel channel) => switch (channel) {
  AiChannel.direct => '直连通道',
  AiChannel.relay => '应用中转 · DeepSeek',
};

/// Chinese source string (for S.t) for a 429: the relay
/// daily quota is used up (or the user's own key is), so
/// the way out is adding a personal key. Pure.
const String kAiQuotaMessageKey = '今日 AI 额度已用完，可添加自己的 key 继续用';

/// Batch 342 timeouts: the relay sends an 8s `: ping`
/// heartbeat and times out the upstream at 60s before the
/// first byte, so the app's first-byte wait sits above
/// that; once bytes flow, heartbeats keep the idle timer
/// reset. [kAiOverallTimeout] caps the whole request so the
/// loading indicator can never spin forever.
const Duration kAiFirstByteTimeout = Duration(seconds: 90);
const Duration kAiStreamIdleTimeout = Duration(seconds: 45);
const Duration kAiOverallTimeout = Duration(seconds: 180);

/// One step of the assistant's channel order. [userDirect]
/// is the user's own key/provider; [relay] is the app relay
/// (Slexer DeepSeek only). No fallback rotation.
enum AiAttempt { userDirect, relay }

/// Attempt order: a self-filled provider wins on its own;
/// otherwise the relay runs alone. Pure, so the order is
/// unit-testable.
List<AiAttempt> aiAssistantAttemptOrder({required bool hasUserKey}) {
  if (hasUserKey) return const [AiAttempt.userDirect];
  return const [AiAttempt.relay];
}

/// SSE comment line (the relay's `: ping` heartbeat).
/// Carries no payload; its only job is resetting the
/// idle timer. Pure.
bool isSseHeartbeatLine(String line) => line.trim().startsWith(':');

/// Batch 318: wire format of the user's own provider.
/// The relay always speaks Responses; direct calls use
/// whichever format the user picked.
enum AiApiFormat {
  responses('responses'),
  chatCompletions('chat');

  const AiApiFormat(this.storageValue);
  final String storageValue;
}

AiApiFormat resolveAiApiFormat(String stored) =>
    stored.trim() == AiApiFormat.chatCompletions.storageValue
    ? AiApiFormat.chatCompletions
    : AiApiFormat.responses;

/// Normalizes a user-typed provider base URL: trims,
/// drops trailing slashes, empty = OpenMinds prefill.
String resolveAiBaseUrl(String stored) {
  var base = stored.trim();
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  return base.isEmpty ? kOpenMindsBaseUrl : base;
}

/// Endpoint + auth headers for a channel. Pure, so the
/// routing is unit-testable without a network.
({String url, Map<String, String> headers}) aiChannelEndpoint({
  required AiChannel channel,
  required String userKey,
  required String deviceId,
  String baseUrl = '',
  AiApiFormat format = AiApiFormat.responses,
  String relayUrl = kAiRelayUrl,
  String relayAnonKey = kAiRelayAnonKey,
}) {
  return switch (channel) {
    AiChannel.direct => (
      url:
          '${resolveAiBaseUrl(baseUrl)}${format == AiApiFormat.chatCompletions ? '/chat/completions' : '/responses'}',
      headers: {'Authorization': 'Bearer ${userKey.trim()}'},
    ),
    AiChannel.relay => (
      url: relayUrl,
      headers: {
        if (relayAnonKey.isNotEmpty) 'Authorization': 'Bearer $relayAnonKey',
        if (relayAnonKey.isNotEmpty) 'apikey': relayAnonKey,
        'x-device-id': deviceId,
        // Batch 342: single upstream (Slexer DeepSeek);
        // no channel header is sent.
      },
    ),
  };
}

enum AiZone {
  anime('动漫'),
  manga('漫画'),
  novel('小说'),
  film('影视');

  const AiZone(this.label);
  final String label;

  static AiZone? fromName(String raw) {
    final value = raw.trim().toLowerCase();
    return switch (value) {
      'anime' || '动漫' || '動漫' || '动画' || '動畫' || '番剧' || '番劇' => AiZone.anime,
      'manga' || '漫画' || '漫畫' => AiZone.manga,
      'novel' || '小说' || '小說' || '轻小说' || '輕小說' || '网文' || '網文' => AiZone.novel,
      'film' ||
      'movie' ||
      'tv' ||
      '影视' ||
      '影視' ||
      '电影' ||
      '電影' ||
      '电视剧' ||
      '電視劇' ||
      '剧集' ||
      '劇集' => AiZone.film,
      _ => null,
    };
  }
}

class AiCandidate {
  const AiCandidate({
    required this.zone,
    required this.title,
    this.reason = '',
  });

  final AiZone zone;
  final String title;
  final String reason;
}

class AiPlan {
  const AiPlan({
    this.reply = '',
    this.zones = const [],
    this.keywords = const [],
    this.candidates = const [],
  });

  final String reply;
  final List<AiZone> zones;
  final List<String> keywords;
  final List<AiCandidate> candidates;

  bool get isEmpty => reply.isEmpty && keywords.isEmpty && candidates.isEmpty;
}

/// System prompt: JSON-only plan, real well-known works,
/// Chinese common titles (the data sources search best by
/// them), image identification folded into the same shape.
String aiAssistantInstructions() => '''
你是 Anikumo 的推荐助手，帮用户在动漫、漫画、小说、影视四个专区里找作品。
只输出一个 JSON 对象，不要 Markdown 代码块，不要 JSON 以外的任何文字：
{"reply":"一句简短回复","zones":["anime"],"keywords":["治愈"],"candidates":[{"zone":"anime","title":"作品名","reason":"一句推荐理由"}]}
规则：
- zone 只能是 anime（动漫）、manga（漫画）、novel（小说）、film（影视）。
- 用户没指定专区或说都可以时，zones 包含多个专区，candidates 跨区混排。
- candidates 给 6 到 10 部真实存在、广为人知的作品，title 用中文常用名（影视用中文译名），reason 一句话说清为什么适合。
- keywords 给 1 到 3 个搜索关键词（题材/标签），供应用查真实数据源。
- 用户发了图片时：先识别图中的作品、画风或题材，在 reply 里说明识别结果，再推荐相近作品；识别不出来就如实说，并按画风题材推荐。
- 不要编造封面、评分、集数；不要推荐不存在的作品。
- 用户只是闲聊时 candidates 给空数组，reply 正常回复并引导他说想看的类型。''';

/// Parses the model's plan. Tolerates code fences, prose
/// around the JSON object, braces inside prose/strings,
/// candidate strings or maps, Chinese/Traditional zone
/// words, and truncated JSON (salvages whatever fields are
/// complete). Returns null only when nothing usable was
/// found (the caller falls back to a keyword search). Pure.
AiPlan? parseAiPlan(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;

  // Try every balanced top-level-ish JSON object in the
  // text, in order. Prose braces ("{not json}") fail to
  // decode and are skipped; a later real object still wins.
  Map? decoded;
  for (final candidate in _extractJsonObjects(trimmed)) {
    try {
      final value = jsonDecode(candidate);
      if (value is Map) {
        if (_looksLikePlanMap(value)) {
          decoded = value;
          break;
        }
        decoded ??= value;
      }
    } catch (_) {
      // Try the next object.
    }
  }

  AiPlan? planFromMap(Map raw) {
    final reply = _asText(raw['reply']);
    final zones = <AiZone>[];
    void addZone(AiZone? zone) {
      if (zone != null && !zones.contains(zone)) zones.add(zone);
    }

    final rawZones = raw['zones'];
    if (rawZones is List) {
      for (final item in rawZones) {
        if (item is Map) {
          addZone(
            AiZone.fromName(
              _asText(item['zone'] ?? item['name'] ?? item['label'] ?? ''),
            ),
          );
        } else {
          addZone(AiZone.fromName(_asText(item)));
        }
      }
    } else if (rawZones is String) {
      for (final part in rawZones.split(RegExp(r'[,，、/\s]+'))) {
        addZone(AiZone.fromName(part));
      }
    }

    final keywords = <String>[];
    void addKeyword(String keyword) {
      final value = keyword.trim();
      if (value.isNotEmpty &&
          !keywords.contains(value) &&
          keywords.length < 3) {
        keywords.add(value);
      }
    }

    final rawKeywords = raw['keywords'];
    if (rawKeywords is List) {
      for (final item in rawKeywords) {
        if (item is Map) {
          addKeyword(
            _asText(
              item['keyword'] ??
                  item['name'] ??
                  item['text'] ??
                  item['value'] ??
                  '',
            ),
          );
        } else {
          addKeyword(_asText(item));
        }
      }
    } else if (rawKeywords is String) {
      addKeyword(rawKeywords);
    }

    final candidates = <AiCandidate>[];
    final seenTitles = <String>{};
    AiZone fallbackZone() => zones.isNotEmpty ? zones.first : AiZone.anime;
    void addCandidate(AiZone? zone, String title, String reason) {
      final value = title.trim();
      if (value.isEmpty || candidates.length >= 12) return;
      if (!seenTitles.add(
        '${(zone ?? fallbackZone()).name}:${_normalizeTitle(value)}',
      )) {
        return;
      }
      var trimmedReason = reason.trim();
      if (trimmedReason.length > 80) {
        trimmedReason = '${trimmedReason.substring(0, 80)}…';
      }
      candidates.add(
        AiCandidate(
          zone: zone ?? fallbackZone(),
          title: value,
          reason: trimmedReason,
        ),
      );
    }

    final rawCandidates = raw['candidates'];
    if (rawCandidates is List) {
      for (final item in rawCandidates) {
        if (item is String) {
          addCandidate(null, item, '');
        } else if (item is Map) {
          final title = _asText(
            item['title'] ??
                item['name'] ??
                item['work'] ??
                item['titleCn'] ??
                '',
          );
          final zoneRaw = _asText(
            item['zone'] ?? item['zoneName'] ?? item['category'] ?? '',
          );
          addCandidate(
            AiZone.fromName(zoneRaw),
            title,
            _asText(item['reason'] ?? item['why'] ?? item['comment'] ?? ''),
          );
        }
      }
    }

    final plan = AiPlan(
      reply: reply,
      zones: zones,
      keywords: keywords,
      candidates: candidates,
    );
    return plan.isEmpty ? null : plan;
  }

  if (decoded != null) {
    final plan = planFromMap(decoded);
    if (plan != null) return plan;
  }

  // Salvage a truncated / malformed reply: the model may
  // have been cut off mid-JSON after writing reply/zones or
  // a few candidates. Pull out whatever fields are complete.
  final salvaged = _salvageAiPlan(trimmed);
  if (salvaged != null) return salvaged;
  return null;
}

bool _looksLikePlanMap(Map raw) =>
    raw.containsKey('reply') ||
    raw.containsKey('zones') ||
    raw.containsKey('keywords') ||
    raw.containsKey('candidates');

String _asText(dynamic value) {
  if (value == null) return '';
  if (value is String) return value.trim();
  if (value is num || value is bool) return value.toString();
  return '';
}

/// Balanced `{...}` substrings of [text], scanning left to
/// right and respecting JSON strings/escapes. Nested objects
/// are returned after their parent (parent first). Pure.
List<String> _extractJsonObjects(String text) {
  final objects = <String>[];
  var index = 0;
  while (index < text.length) {
    final start = text.indexOf('{', index);
    if (start < 0) break;
    var depth = 0;
    var inString = false;
    var escaped = false;
    var end = -1;
    for (var i = start; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          end = i;
          break;
        }
      }
    }
    if (end < 0) {
      // Unterminated object: still record it so salvage can run.
      objects.add(text.substring(start));
      break;
    }
    objects.add(text.substring(start, end + 1));
    // Continue after the outer object's opening so nested
    // objects (if the outer is prose-wrapped junk) are tried.
    index = start + 1;
  }
  return objects;
}

AiPlan? _salvageAiPlan(String text) {
  final replyMatch = RegExp(
    r'"reply"\s*:\s*"((?:[^"\\]|\\.)*)"',
  ).firstMatch(text);
  var reply = '';
  if (replyMatch != null) {
    try {
      reply = jsonDecode('"${replyMatch.group(1)}"') as String;
    } catch (_) {
      reply = replyMatch
          .group(1)!
          .replaceAll(r'\"', '"')
          .replaceAll(r'\n', '\n');
    }
    reply = reply.trim();
  }

  final zones = <AiZone>[];
  final zonesMatch = RegExp(r'"zones"\s*:\s*\[([^\]]*)\]').firstMatch(text);
  if (zonesMatch != null) {
    for (final m in RegExp(r'"([^"]*)"').allMatches(zonesMatch.group(1)!)) {
      final zone = AiZone.fromName(m.group(1)!);
      if (zone != null && !zones.contains(zone)) zones.add(zone);
    }
  }

  final keywords = <String>[];
  final keywordsMatch = RegExp(
    r'"keywords"\s*:\s*\[([^\]]*)\]',
  ).firstMatch(text);
  if (keywordsMatch != null) {
    for (final m in RegExp(r'"([^"]*)"').allMatches(keywordsMatch.group(1)!)) {
      final keyword = m.group(1)!.trim();
      if (keyword.isNotEmpty &&
          !keywords.contains(keyword) &&
          keywords.length < 3) {
        keywords.add(keyword);
      }
    }
  }

  // Candidate objects: look inside the candidates array if
  // it is present; otherwise scan every `{...}` object that
  // has a "title"/"name" field but no "reply".
  final candidates = <AiCandidate>[];
  final seen = <String>{};
  final candMatch = RegExp(r'"candidates"\s*:\s*\[').firstMatch(text);
  final searchFrom = candMatch == null ? 0 : candMatch.end;
  final region = text.substring(searchFrom);
  for (final obj in _extractJsonObjects(region)) {
    String? title;
    String zoneRaw = '';
    String reason = '';
    try {
      final decoded = jsonDecode(obj);
      if (decoded is Map) {
        title = _asText(
          decoded['title'] ?? decoded['name'] ?? decoded['work'] ?? '',
        );
        zoneRaw = _asText(
          decoded['zone'] ?? decoded['zoneName'] ?? decoded['category'] ?? '',
        );
        reason = _asText(decoded['reason'] ?? decoded['why'] ?? '');
      }
    } catch (_) {
      // Truncated object: grab complete fields by regex.
      final t = RegExp(r'"title"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(obj);
      if (t != null) title = t.group(1)!.trim();
      final z = RegExp(r'"zone"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(obj);
      if (z != null) zoneRaw = z.group(1)!.trim();
      final r = RegExp(r'"reason"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(obj);
      if (r != null) reason = r.group(1)!.trim();
    }
    if (title == null || title.trim().isEmpty) continue;
    final zone =
        AiZone.fromName(zoneRaw) ??
        (zones.isNotEmpty ? zones.first : AiZone.anime);
    final key = '${zone.name}:${_normalizeTitle(title)}';
    if (!seen.add(key) || candidates.length >= 12) continue;
    var trimmedReason = reason.trim();
    if (trimmedReason.length > 80) {
      trimmedReason = '${trimmedReason.substring(0, 80)}…';
    }
    candidates.add(
      AiCandidate(zone: zone, title: title.trim(), reason: trimmedReason),
    );
  }

  // Truncated candidate array with bare string items.
  if (candidates.isEmpty && candMatch != null) {
    for (final m in RegExp(r'"((?:[^"\\]|\\.)*)"').allMatches(region)) {
      final title = m.group(1)!.trim();
      if (title.isEmpty || title.startsWith('zone')) continue;
      final zone = zones.isNotEmpty ? zones.first : AiZone.anime;
      final key = '${zone.name}:${_normalizeTitle(title)}';
      if (!seen.add(key)) continue;
      candidates.add(AiCandidate(zone: zone, title: title));
      if (candidates.length >= 12) break;
    }
  }

  final plan = AiPlan(
    reply: reply,
    zones: zones,
    keywords: keywords,
    candidates: candidates,
  );
  return plan.isEmpty ? null : plan;
}

/// Shrinks a candidate title for a second search attempt:
/// strips 《》/brackets/parentheses, season suffixes and
/// everything after `：` / `:` / ` - ` / `·`. Returns the
/// simplified title, or empty when nothing changed. Pure.
String simplifyAiTitle(String title) {
  var value = title.trim();
  // Bracketed annotations: 《》「」『』【】[]()（） and fullwidth.
  value = value.replaceAll(RegExp(r'[《》「」『』【】\[\]()（）]'), ' ');
  value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  // Trailing year left behind by a stripped （2026）.
  value = value.replaceAll(RegExp(r'\s*(19|20)\d{2}$'), '').trim();
  // Season / part suffixes.
  value = value.replaceAll(
    RegExp(
      r'(\s*(第\s*[0-9一二三四五六七八九十]+\s*[季期部卷]|season\s*\d+|s\d+|part\s*\d+|剧场版|劇場版|the movie))+$',
      caseSensitive: false,
    ),
    '',
  );
  // Split at a subtitle separator and keep the main title.
  final parts = value.split(RegExp(r'\s*[：:·・]\s*|\s+[-—–]\s+'));
  if (parts.length > 1) value = parts.first.trim();
  // Trailing year in parentheses already stripped above.
  value = value.trim();
  final original = title.trim();
  if (value.isEmpty || _normalizeTitle(value) == _normalizeTitle(original)) {
    return '';
  }
  return value;
}

/// Search variants for a candidate title: the original
/// first, then progressively simplified forms (deduped).
/// Pure.
List<String> aiTitleSearchVariants(String title) {
  final out = <String>[];
  void add(String value) {
    final v = value.trim();
    if (v.isNotEmpty && !out.contains(v)) out.add(v);
  }

  add(title);
  final simplified = simplifyAiTitle(title);
  add(simplified);
  if (simplified.isNotEmpty) {
    final stricter = simplifyAiTitle(simplified);
    add(stricter);
  }
  return out;
}

/// Zones the user's own words point at, for the keyword
/// fallback. No zone word = all four zones. Pure.
List<AiZone> guessAiZones(String userText) {
  final zones = <AiZone>[];
  void add(AiZone zone, List<String> words) {
    if (words.any(userText.contains)) zones.add(zone);
  }

  add(AiZone.anime, ['动漫', '动画', '番剧', '新番', '番']);
  add(AiZone.manga, ['漫画']);
  add(AiZone.novel, ['小说', '轻小说', '网文', '书']);
  add(AiZone.film, ['影视', '电影', '电视剧', '剧集', '片子', '剧']);
  return zones.isEmpty ? AiZone.values : zones;
}

/// The honest degradation when the model output cannot be
/// parsed: search the user's own words directly.
AiPlan fallbackAiPlan(String userText) {
  final keyword = userText.trim();
  return AiPlan(
    zones: guessAiZones(keyword),
    keywords: keyword.isEmpty ? const [] : [keyword],
  );
}

/// One conversation turn fed to the model.
class AiTurn {
  const AiTurn({required this.role, required this.text, this.imageDataUrl});

  /// 'user' or 'assistant'.
  final String role;
  final String text;

  /// data: URL for an attached image (user turns only).
  final String? imageDataUrl;
}

/// Only the most recent turns ride along — cost control.
List<AiTurn> trimAiTurns(List<AiTurn> turns, {int maxTurns = 6}) =>
    turns.length <= maxTurns ? turns : turns.sublist(turns.length - maxTurns);

/// Responses API request body. Images ride as input_image
/// parts with a data URL, per the Responses shape. Pure.
Map<String, dynamic> buildResponsesRequest({
  required String model,
  required String instructions,
  required List<AiTurn> turns,
  bool stream = false,
}) {
  return {
    'model': model,
    'instructions': instructions,
    'input': [
      for (final turn in turns)
        {
          'role': turn.role,
          'content': [
            {
              'type': turn.role == 'assistant' ? 'output_text' : 'input_text',
              'text': turn.text,
            },
            if (turn.imageDataUrl != null && turn.imageDataUrl!.isNotEmpty)
              {'type': 'input_image', 'image_url': turn.imageDataUrl},
          ],
        },
    ],
    if (stream) 'stream': true,
  };
}

/// Text out of a Responses API payload: the convenience
/// output_text field, or the output[].content[] parts.
/// Null when the payload carries no text. Pure.
String? parseResponsesText(dynamic data) {
  if (data is! Map) return null;
  final direct = data['output_text'];
  if (direct is String && direct.trim().isNotEmpty) return direct;
  final output = data['output'];
  if (output is! List) return null;
  final buffer = StringBuffer();
  for (final item in output) {
    if (item is! Map) continue;
    final content = item['content'];
    if (content is! List) continue;
    for (final part in content) {
      if (part is! Map) continue;
      final type = part['type']?.toString() ?? '';
      if (type == 'output_text' || type == 'text' || type == 'refusal') {
        final text =
            part['text']?.toString() ?? part['refusal']?.toString() ?? '';
        buffer.write(text);
      }
    }
  }
  final text = buffer.toString();
  return text.trim().isEmpty ? null : text;
}

/// One SSE line of a streaming Responses call: the text
/// delta it carries, or null (keep-alive, [DONE], other
/// event types). A response.completed event yields the
/// full text so a missed delta still lands. Pure.
String? parseResponsesStreamDelta(String line) {
  var payload = line.trim();
  if (payload.startsWith('data:')) payload = payload.substring(5).trim();
  if (payload.isEmpty || payload == '[DONE]') return null;
  dynamic decoded;
  try {
    decoded = jsonDecode(payload);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final type = decoded['type']?.toString() ?? '';
  if (type == 'response.output_text.delta') {
    final delta = decoded['delta']?.toString() ?? '';
    return delta.isEmpty ? null : delta;
  }
  if (type == 'response.completed') {
    return parseResponsesText(decoded['response']);
  }
  return null;
}

/// The error message inside a streaming error event, or
/// null. Pure.
String? parseResponsesStreamError(String line) {
  var payload = line.trim();
  if (payload.startsWith('data:')) payload = payload.substring(5).trim();
  if (payload.isEmpty || payload == '[DONE]') return null;
  dynamic decoded;
  try {
    decoded = jsonDecode(payload);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final type = decoded['type']?.toString() ?? '';
  if (type == 'error' || type == 'response.failed') {
    final error = decoded['error'] ?? (decoded['response'] as Map?)?['error'];
    if (error is Map) {
      final message = error['message']?.toString() ?? '';
      if (message.isNotEmpty) return message;
    }
    return 'stream error';
  }
  return null;
}

/// Chat Completions request body for a custom provider:
/// instructions become the system message, images ride
/// as image_url parts. Always streaming. Pure.
Map<String, dynamic> buildChatCompletionsRequest({
  required String model,
  required String instructions,
  required List<AiTurn> turns,
  bool stream = true,
}) {
  return {
    'model': model,
    'stream': stream,
    'messages': [
      if (instructions.isNotEmpty) {'role': 'system', 'content': instructions},
      for (final turn in turns)
        {
          'role': turn.role,
          'content': turn.imageDataUrl == null || turn.imageDataUrl!.isEmpty
              ? turn.text
              : [
                  {'type': 'text', 'text': turn.text},
                  {
                    'type': 'image_url',
                    'image_url': {'url': turn.imageDataUrl},
                  },
                ],
        },
    ],
  };
}

/// One SSE line of a streaming Chat Completions call:
/// choices[0].delta.content, or null (heartbeat, [DONE],
/// role-only / reasoning-only chunks). Pure.
String? parseChatStreamDelta(String line) {
  var payload = line.trim();
  if (payload.startsWith(':')) return null;
  if (payload.startsWith('data:')) payload = payload.substring(5).trim();
  if (payload.isEmpty || payload == '[DONE]') return null;
  dynamic decoded;
  try {
    decoded = jsonDecode(payload);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final choices = decoded['choices'];
  if (choices is! List || choices.isEmpty) return null;
  final first = choices.first;
  if (first is! Map) return null;
  final delta = first['delta'];
  if (delta is! Map) return null;
  final content = delta['content']?.toString() ?? '';
  return content.isEmpty ? null : content;
}

/// The error message inside a Chat Completions stream
/// error payload, or null. Pure.
String? parseChatStreamError(String line) {
  var payload = line.trim();
  if (payload.startsWith(':')) return null;
  if (payload.startsWith('data:')) payload = payload.substring(5).trim();
  if (payload.isEmpty || payload == '[DONE]') return null;
  dynamic decoded;
  try {
    decoded = jsonDecode(payload);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final error = decoded['error'];
  if (error is Map) {
    final message = error['message']?.toString() ?? '';
    return message.isEmpty ? 'stream error' : message;
  }
  if (error is String && error.isNotEmpty) return error;
  return null;
}

/// Whether an error body says the model/endpoint cannot
/// take image input — the caller then says so honestly
/// instead of pretending the image was seen. Pure.
bool isImageUnsupportedError(String body) {
  final text = body.toLowerCase();
  final mentionsImage =
      text.contains('image') ||
      text.contains('vision') ||
      text.contains('multimodal');
  if (!mentionsImage) return false;
  return text.contains('not support') ||
      text.contains('unsupported') ||
      text.contains('does not accept') ||
      text.contains('invalid') ||
      text.contains('unknown');
}

/// Best-effort preview of the plan's reply while the JSON
/// is still streaming in. Pure.
String partialReplyPreview(String raw) {
  final match = RegExp(r'"reply"\s*:\s*"((?:[^"\\]|\\.)*)').firstMatch(raw);
  if (match == null) return '';
  try {
    return jsonDecode('"${match.group(1)}"') as String;
  } catch (_) {
    return match.group(1)!.replaceAll(r'\"', '"').replaceAll(r'\n', '\n');
  }
}

String _normalizeTitle(String title) =>
    title.toLowerCase().replaceAll(RegExp(r'[\s·・:：\-—_.,，。!！?？《》]'), '');

/// Index of the result that really is [target] (exact
/// normalized title first, then containment either way),
/// or -1 — an unrelated top hit must not become a card
/// wearing the candidate's reason. Pure.
int pickBestTitleMatch(List<String> resultTitles, String target) {
  final wanted = _normalizeTitle(target);
  if (wanted.isEmpty) return -1;
  var containsIndex = -1;
  for (var i = 0; i < resultTitles.length; i++) {
    final candidate = _normalizeTitle(resultTitles[i]);
    if (candidate.isEmpty) continue;
    if (candidate == wanted) return i;
    if (containsIndex < 0 &&
        (candidate.contains(wanted) || wanted.contains(candidate))) {
      containsIndex = i;
    }
  }
  return containsIndex;
}

/// One resolved recommendation card. The zone payload
/// (bangumiItem / mangaItem / novelItem / tmdbWork /
/// filmItem) rides along so a tap opens the real detail
/// page; the JSON form keeps enough identity to reopen
/// after a restart (anime by id, manga/novel by their
/// source-scoped item, film by TMDB work or title).
class AiCard {
  const AiCard({
    required this.zone,
    required this.title,
    this.coverUrl = '',
    this.score,
    this.reason = '',
    this.meta = '',
    this.bangumiItem,
    this.mangaItem,
    this.novelItem,
    this.tmdbWork,
    this.filmItem,
    this.filmYear,
    this.filmIsSeries = false,
    this.placeholder = false,
  });

  final AiZone zone;
  final String title;
  final String coverUrl;

  /// Real source score; null/0 = the source has none.
  final double? score;
  final String reason;

  /// Year / author / source line, from real data.
  final String meta;

  final BangumiItem? bangumiItem;
  final MangaItem? mangaItem;
  final NovelItem? novelItem;
  final TmdbWork? tmdbWork;
  final MediaItem? filmItem;
  final int? filmYear;
  final bool filmIsSeries;

  /// Batch 342: metadata lookup found nothing; the card keeps
  /// the candidate's title/reason with a placeholder cover and
  /// taps through to the zone's search instead of vanishing.
  final bool placeholder;

  String get dedupeKey => '${zone.name}:${_normalizeTitle(title)}';

  Map<String, dynamic> toJson() => {
    'zone': zone.name,
    'title': title,
    'cover': coverUrl,
    if (score != null) 'score': score,
    'reason': reason,
    'meta': meta,
    if (bangumiItem != null) 'bangumiId': bangumiItem!.id,
    if (mangaItem != null)
      'manga': {
        'id': mangaItem!.id,
        'title': mangaItem!.title,
        'description': mangaItem!.description,
        'coverUrl': mangaItem!.coverUrl,
        'author': mangaItem!.author,
        'status': mangaItem!.status,
        'year': mangaItem!.year,
        'tags': mangaItem!.tags,
        'source': mangaItem!.source,
        'headers': mangaItem!.headers,
      },
    if (novelItem != null) 'novel': novelItem!.toJson(),
    if (tmdbWork != null)
      'tmdb': {
        'id': tmdbWork!.tmdbId,
        'isSeries': tmdbWork!.isSeries,
        'title': tmdbWork!.title,
        'year': tmdbWork!.year,
        'poster': tmdbWork!.posterUrl,
        'score': tmdbWork!.score,
      },
    if (filmYear != null) 'filmYear': filmYear,
    if (filmIsSeries) 'filmIsSeries': true,
    if (placeholder) 'placeholder': true,
  };

  static AiCard? fromJson(dynamic json) {
    if (json is! Map) return null;
    final zone = AiZone.fromName(json['zone']?.toString() ?? '');
    final title = (json['title']?.toString() ?? '').trim();
    if (zone == null || title.isEmpty) return null;
    MangaItem? manga;
    final rawManga = json['manga'];
    if (rawManga is Map) {
      manga = MangaItem(
        id: rawManga['id']?.toString() ?? '',
        title: rawManga['title']?.toString() ?? title,
        description: rawManga['description']?.toString() ?? '',
        coverUrl: rawManga['coverUrl']?.toString() ?? '',
        author: rawManga['author']?.toString() ?? '',
        status: rawManga['status']?.toString() ?? '',
        year: (rawManga['year'] as num?)?.toInt(),
        tags: [
          for (final tag in (rawManga['tags'] as List? ?? const []))
            tag.toString(),
        ],
        source: rawManga['source']?.toString() ?? 'mangadex',
        headers: {
          for (final entry in (rawManga['headers'] as Map? ?? const {}).entries)
            entry.key.toString(): entry.value.toString(),
        },
      );
      if (manga.id.isEmpty) manga = null;
    }
    NovelItem? novel;
    final rawNovel = json['novel'];
    if (rawNovel is Map) novel = NovelItem.fromJson(rawNovel);
    TmdbWork? work;
    final rawTmdb = json['tmdb'];
    if (rawTmdb is Map) {
      final id = (rawTmdb['id'] as num?)?.toInt() ?? 0;
      if (id > 0) {
        work = TmdbWork(
          tmdbId: id,
          isSeries: rawTmdb['isSeries'] == true,
          title: rawTmdb['title']?.toString() ?? title,
          year: (rawTmdb['year'] as num?)?.toInt(),
          posterUrl: rawTmdb['poster']?.toString(),
          score: (rawTmdb['score'] as num?)?.toDouble() ?? 0,
        );
      }
    }
    final bangumiId = (json['bangumiId'] as num?)?.toInt() ?? 0;
    return AiCard(
      zone: zone,
      title: title,
      coverUrl: json['cover']?.toString() ?? '',
      score: (json['score'] as num?)?.toDouble(),
      reason: json['reason']?.toString() ?? '',
      meta: json['meta']?.toString() ?? '',
      bangumiItem: bangumiId > 0
          ? BangumiItem(
              id: bangumiId,
              type: 2,
              name: title,
              nameCn: title,
              summary: '',
              airDate: '',
              airWeekday: 0,
              rank: 0,
              images: {
                if ((json['cover']?.toString() ?? '').isNotEmpty)
                  'large': json['cover'].toString(),
              },
              tags: const [],
              alias: const [],
              ratingScore: (json['score'] as num?)?.toDouble() ?? 0,
              votes: 0,
              votesCount: const [],
              info: '',
            )
          : null,
      mangaItem: manga,
      novelItem: novel,
      tmdbWork: work,
      filmYear: (json['filmYear'] as num?)?.toInt() ?? work?.year,
      filmIsSeries: json['filmIsSeries'] == true || (work?.isSeries ?? false),
      placeholder: json['placeholder'] == true,
    );
  }
}

/// Round-robin across zones so a cross-zone answer really
/// mixes instead of stacking one zone first. Pure.
List<AiCard> interleaveAiCards(List<AiCard> cards) {
  final byZone = <AiZone, List<AiCard>>{};
  for (final card in cards) {
    byZone.putIfAbsent(card.zone, () => []).add(card);
  }
  if (byZone.length <= 1) return cards;
  final out = <AiCard>[];
  var index = 0;
  while (out.length < cards.length) {
    for (final zone in AiZone.values) {
      final list = byZone[zone];
      if (list != null && index < list.length) out.add(list[index]);
    }
    index++;
  }
  return out;
}

/// Resolves a plan into cards: candidates first; a title
/// no source finds is kept as a placeholder card (title +
/// reason + placeholder cover, tap opens the zone's search)
/// so a candidate never silently vanishes. Then keyword
/// fill per zone when candidates landed thin. Searchers
/// are injected so this stays unit-testable.
Future<List<AiCard>> assembleAiCards({
  required AiPlan plan,
  required Future<AiCard?> Function(AiCandidate candidate) searchCandidate,
  required Future<List<AiCard>> Function(AiZone zone, String keyword)
  searchKeyword,
  int maxCards = 12,
}) async {
  final resolved = await Future.wait([
    for (final candidate in plan.candidates)
      searchCandidate(candidate).catchError((_) => null),
  ]);
  final cards = <AiCard>[];
  final seen = <String>{};
  void add(AiCard? card) {
    if (card == null || cards.length >= maxCards) return;
    if (seen.add(card.dedupeKey)) cards.add(card);
  }

  for (var i = 0; i < resolved.length; i++) {
    final card =
        resolved[i] ??
        AiCard(
          zone: plan.candidates[i].zone,
          title: plan.candidates[i].title,
          reason: plan.candidates[i].reason,
          placeholder: true,
        );
    add(card);
  }
  if (cards.length < 4 && plan.keywords.isNotEmpty) {
    final zones = plan.zones.isNotEmpty
        ? plan.zones
        : {for (final c in plan.candidates) c.zone}.toList();
    final fills = await Future.wait([
      for (final zone in zones)
        searchKeyword(
          zone,
          plan.keywords.first,
        ).catchError((_) => const <AiCard>[]),
    ]);
    for (final fill in fills) {
      for (final card in fill) {
        add(card);
      }
    }
  }
  return interleaveAiCards(cards);
}

/// One persisted chat message. [notice] is a Chinese
/// source string the UI localizes with S.t (degradation
/// notes); image bytes are never persisted, only the
/// fact an image was attached.
class AiChatMessage {
  const AiChatMessage({
    required this.role,
    required this.text,
    this.hasImage = false,
    this.cards = const [],
    this.notice,
    this.ts = 0,
    this.incomplete = false,
  });

  final String role;
  final String text;
  final bool hasImage;
  final List<AiCard> cards;
  final String? notice;
  final int ts;

  /// Batch 344: streamed partial / interrupted reply kept
  /// when the page (or app) exits mid-stream.
  final bool incomplete;

  bool get isUser => role == 'user';

  Map<String, dynamic> toJson() => {
    'role': role,
    'text': text,
    if (hasImage) 'image': true,
    if (cards.isNotEmpty) 'cards': [for (final c in cards) c.toJson()],
    if (notice != null) 'notice': notice,
    if (incomplete) 'incomplete': true,
    'ts': ts,
  };

  static AiChatMessage? fromJson(dynamic json) {
    if (json is! Map) return null;
    final role = json['role']?.toString() ?? '';
    if (role != 'user' && role != 'assistant') return null;
    return AiChatMessage(
      role: role,
      text: json['text']?.toString() ?? '',
      hasImage: json['image'] == true,
      cards: [
        for (final raw in (json['cards'] as List? ?? const []))
          ?AiCard.fromJson(raw),
      ],
      notice: json['notice']?.toString(),
      incomplete: json['incomplete'] == true,
      ts: (json['ts'] as num?)?.toInt() ?? 0,
    );
  }
}

const int kAiHistoryMaxMessages = 60;

String encodeAiHistory(List<AiChatMessage> messages) {
  final kept = messages.length <= kAiHistoryMaxMessages
      ? messages
      : messages.sublist(messages.length - kAiHistoryMaxMessages);
  return jsonEncode([for (final m in kept) m.toJson()]);
}

List<AiChatMessage> decodeAiHistory(String raw) {
  if (raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [for (final item in decoded) ?AiChatMessage.fromJson(item)];
  } catch (_) {
    return const [];
  }
}
