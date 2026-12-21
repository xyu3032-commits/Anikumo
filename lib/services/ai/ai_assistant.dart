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

const String kAiAssistantDefaultModel = 'gpt-6.1-sol';

/// Batch 339 (user ruling 2026-12-21): selectable DeepSeek
/// uncensored model through the relay's `salgr` channel.
/// Overrides the batch 318 "no relay model choice" rule
/// for this one added model; auto / gpt-6.1-sol behavior
/// stays exactly as before.
const String kAiSalgrChannel = 'salgr';
const String kAiSalgrModel = 'deepseek-4.1-flash-1214-uncensored';

/// User-facing model choice for the app relay. Direct keys
/// still win and keep their own free-form model name.
enum AiModelChoice {
  auto('auto'),
  gpt61('gpt61'),
  deepseek('deepseek');

  const AiModelChoice(this.storageValue);
  final String storageValue;
}

/// Unknown / empty stored value falls back to auto. Pure.
AiModelChoice resolveAiModelChoice(String stored) {
  final value = stored.trim().toLowerCase();
  for (final choice in AiModelChoice.values) {
    if (choice.storageValue == value) return choice;
  }
  return AiModelChoice.auto;
}

/// Chinese source string (for S.t) naming a model choice. Pure.
String aiModelChoiceLabelKey(AiModelChoice choice) => switch (choice) {
  AiModelChoice.auto => '自动',
  AiModelChoice.gpt61 => 'GPT-6.1 Sol',
  AiModelChoice.deepseek => 'DeepSeek 无审查版',
};

/// Batch 318 (user ruling): the relay serves everyone on
/// gpt-6.1-sol only — no relay model choice. A user-filled
/// key goes direct and may name any model the user's own
/// account can use (e.g. gpt-6-astra); empty falls back
/// to the default.
///
/// Batch 339: when no direct key is set, the user may pick
/// the DeepSeek uncensored relay model; auto and gpt61 both
/// resolve to the default gpt-6.1-sol. Pure.
String resolveAiAssistantModel(
  String stored, {
  required bool direct,
  AiModelChoice choice = AiModelChoice.auto,
}) {
  if (!direct) {
    return choice == AiModelChoice.deepseek
        ? kAiSalgrModel
        : kAiAssistantDefaultModel;
  }
  final model = stored.trim();
  return model.isEmpty ? kAiAssistantDefaultModel : model;
}

/// Which channel a request takes: the user's own key
/// (direct to OpenMinds) wins; otherwise the relay — with
/// the salgr channel when DeepSeek uncensored is picked.
enum AiChannel { direct, relay, salgr }

AiChannel resolveAiChannel(
  String userKey, {
  AiModelChoice choice = AiModelChoice.auto,
}) {
  if (userKey.trim().isNotEmpty) return AiChannel.direct;
  return choice == AiModelChoice.deepseek ? AiChannel.salgr : AiChannel.relay;
}

/// Batch 318 (user ruling): no manual channel switch.
/// The relay rotates upstreams server-side (OpenMinds
/// first, FreeAI free-but-slow as fallback, 429 only
/// when both are out); the app sends no channel header.
/// A user-filled key still wins and goes direct.

/// Chinese source string (for S.t) naming the active
/// channel in the page subtitle. Pure.
String aiChannelLabelKey(AiChannel channel) => switch (channel) {
  AiChannel.direct => '直连通道',
  AiChannel.salgr => '应用中转 · DeepSeek',
  AiChannel.relay => '应用中转 · 自动',
};

/// Chinese source string (for S.t) for a 429: both relay
/// upstreams are out (or the user's own key is), so the
/// way out is adding a personal key. Pure.
const String kAiQuotaMessageKey = '今日 AI 额度已用完，可添加自己的 key 继续用';

/// Batch 318 timeouts: FreeAI reasons for a long time
/// before its first token, so the first-byte wait is
/// generous; once bytes flow, the relay's 8s heartbeat
/// keeps the idle timer reset.
const Duration kAiFirstByteTimeout = Duration(seconds: 180);
const Duration kAiStreamIdleTimeout = Duration(seconds: 60);

/// Batch 321 (user ruling): vireonix direct fallback.
/// No key, Chat Completions shape, model auto; called
/// straight from the app only when the relay chain
/// (gpt-6.1-sol → FreeAI) fails.
const String kVireonixBaseUrl = 'https://vireonix.ai/v1';
const String kVireonixModel = 'auto';

/// One fallback step of the assistant's auto-rotation.
/// [salgr] is the selected DeepSeek relay channel (falls
/// back to [relay] on failure); [relay] covers the relay's
/// own 6.1 → FreeAI order; [vireonix] is the last-resort
/// direct call.
enum AiAttempt { userDirect, salgr, relay, vireonix }

/// Rotation order: a self-filled provider wins on its own;
/// otherwise the relay chain (6.1 → FreeAI) runs first and
/// vireonix direct is the last-resort fallback. With the
/// DeepSeek uncensored choice selected, salgr goes first
/// and the auto chain stays as the fallback. Pure, so the
/// order is unit-testable.
List<AiAttempt> aiAssistantAttemptOrder({
  required bool hasUserKey,
  AiModelChoice choice = AiModelChoice.auto,
}) {
  if (hasUserKey) return const [AiAttempt.userDirect];
  if (choice == AiModelChoice.deepseek) {
    return const [AiAttempt.salgr, AiAttempt.relay, AiAttempt.vireonix];
  }
  return const [AiAttempt.relay, AiAttempt.vireonix];
}

/// Endpoint + headers for the vireonix direct channel:
/// no API key (never an Authorization header), Chat
/// Completions shape. Pure.
({String url, Map<String, String> headers}) vireonixEndpoint({
  String baseUrl = kVireonixBaseUrl,
  bool stream = true,
}) {
  var base = baseUrl.trim();
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  return (
    url: '$base/chat/completions',
    headers: {
      'Content-Type': 'application/json',
      'Accept': stream ? 'text/event-stream' : 'application/json',
    },
  );
}

/// Text out of a non-streaming Chat Completions payload
/// (`choices[0].message.content`); null on any other
/// shape. Pure.
String? parseChatAssistantText(dynamic data) {
  if (data is! Map) return null;
  final choices = data['choices'];
  if (choices is! List || choices.isEmpty) return null;
  final first = choices.first;
  if (first is! Map) return null;
  final message = first['message'];
  if (message is! Map) return null;
  final content = message['content'];
  if (content is String && content.trim().isNotEmpty) return content.trim();
  if (content is List) {
    final buffer = StringBuffer();
    for (final part in content) {
      if (part is Map && part['text'] is String) {
        buffer.write(part['text']);
      }
    }
    final text = buffer.toString().trim();
    return text.isEmpty ? null : text;
  }
  return null;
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
    AiChannel.salgr => (
      url: relayUrl,
      headers: {
        if (relayAnonKey.isNotEmpty) 'Authorization': 'Bearer $relayAnonKey',
        if (relayAnonKey.isNotEmpty) 'apikey': relayAnonKey,
        'x-device-id': deviceId,
        // Batch 339: DeepSeek uncensored goes to the relay's
        // salgr channel; the relay translates to chat SSE.
        'x-ai-channel': kAiSalgrChannel,
      },
    ),
    AiChannel.relay => (
      url: relayUrl,
      headers: {
        if (relayAnonKey.isNotEmpty) 'Authorization': 'Bearer $relayAnonKey',
        if (relayAnonKey.isNotEmpty) 'apikey': relayAnonKey,
        'x-device-id': deviceId,
        // No x-ai-channel: the relay rotates upstreams
        // itself (batch 318).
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
      'anime' || '动漫' || '动画' || '番剧' => AiZone.anime,
      'manga' || '漫画' => AiZone.manga,
      'novel' || '小说' || '轻小说' || '网文' => AiZone.novel,
      'film' || 'movie' || 'tv' || '影视' || '电影' || '电视剧' || '剧集' => AiZone.film,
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

/// Parses the model's plan. Tolerates code fences and
/// prose around the JSON object; returns null when there
/// is no usable plan (the caller falls back to a keyword
/// search and says so). Pure.
AiPlan? parseAiPlan(String text) {
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  dynamic decoded;
  try {
    decoded = jsonDecode(text.substring(start, end + 1));
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final reply = (decoded['reply']?.toString() ?? '').trim();
  final zones = <AiZone>[];
  final rawZones = decoded['zones'];
  if (rawZones is List) {
    for (final raw in rawZones) {
      final zone = AiZone.fromName(raw.toString());
      if (zone != null && !zones.contains(zone)) zones.add(zone);
    }
  }
  final keywords = <String>[];
  final rawKeywords = decoded['keywords'];
  if (rawKeywords is List) {
    for (final raw in rawKeywords) {
      final keyword = raw.toString().trim();
      if (keyword.isNotEmpty && !keywords.contains(keyword)) {
        keywords.add(keyword);
      }
      if (keywords.length >= 3) break;
    }
  }
  final candidates = <AiCandidate>[];
  final rawCandidates = decoded['candidates'];
  if (rawCandidates is List) {
    for (final raw in rawCandidates) {
      if (raw is! Map) continue;
      final title = (raw['title']?.toString() ?? '').trim();
      if (title.isEmpty) continue;
      final zone =
          AiZone.fromName(raw['zone']?.toString() ?? '') ??
          (zones.isNotEmpty ? zones.first : AiZone.anime);
      var reason = (raw['reason']?.toString() ?? '').trim();
      if (reason.length > 80) reason = '${reason.substring(0, 80)}…';
      candidates.add(AiCandidate(zone: zone, title: title, reason: reason));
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

/// Resolves a plan into cards: candidates first (a title
/// no source finds is dropped), then keyword fill per
/// zone when candidates landed thin. Searchers are
/// injected so this stays unit-testable.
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

  for (final card in resolved) {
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
  });

  final String role;
  final String text;
  final bool hasImage;
  final List<AiCard> cards;
  final String? notice;
  final int ts;

  bool get isUser => role == 'user';

  Map<String, dynamic> toJson() => {
    'role': role,
    'text': text,
    if (hasImage) 'image': true,
    if (cards.isNotEmpty) 'cards': [for (final c in cards) c.toJson()],
    if (notice != null) 'notice': notice,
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
