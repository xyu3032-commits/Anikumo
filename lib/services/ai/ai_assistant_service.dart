import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:liuguang_core/liuguang_core.dart';

import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/liuguang/tmdb_enrich.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/manga/manga_api.dart';
import 'package:anikumo/services/manga/manga_search_utils.dart';
import 'package:anikumo/services/novel/novel_api.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/preview_throttler.dart';

/// Batch 316: AI recommendation assistant — service layer.
///
/// No AI key ships in the app (user ruling): the default
/// channel is the Supabase relay, which forwards the
/// Responses-shaped body and passes the response through;
/// a user-filled key switches to calling the user's own
/// provider directly (Responses or Chat, their choice).
/// Batch 342: relay = Slexer DeepSeek only.
/// Parses the structured plan, then resolves
/// every candidate against the real zone data sources:
/// anime via Bangumi search, manga/novel via the installed
/// sources' cross search (readable items, so a card tap
/// lands on a detail page that can actually open), film
/// via TMDB search with the film sources as fallback.
/// The key (user's own first, built-in injected second)
/// is never logged.
enum AiAssistantErrorKind {
  notConfigured,
  imageUnsupported,
  quota,
  network,
  http,
  timeout,
  cancelled,
}

class AiAssistantException implements Exception {
  const AiAssistantException(
    this.kind, [
    this.detail = '',
    this.quotaMessageKey,
  ]);
  final AiAssistantErrorKind kind;
  final String detail;

  /// Chinese source string for S.t when [kind] is quota,
  /// already split by the channel that hit its limit.
  final String? quotaMessageKey;
}

class AiAssistantAnswer {
  const AiAssistantAnswer({
    required this.reply,
    required this.cards,
    this.notice,
  });
  final String reply;
  final List<AiCard> cards;

  /// Chinese source string for S.t, when something
  /// degraded (unparseable plan, nothing found).
  final String? notice;
}

abstract final class AiAssistantService {
  static String get userKey =>
      readSettingOrDefault(SettingsKeys.aiAssistantApiKey).trim();

  static AiChannel get channel => resolveAiChannel(userKey);

  /// Chinese source string naming the active channel,
  /// for the page subtitle (S.t at the call site). The
  /// relay serves Slexer DeepSeek only — no manual switch.
  static String get channelLabelKey => aiChannelLabelKey(channel);

  /// The user's own provider base URL (OpenMinds when
  /// unset) and wire format; direct channel only.
  static String get baseUrl =>
      resolveAiBaseUrl(readSettingOrDefault(SettingsKeys.aiAssistantBaseUrl));

  static AiApiFormat get apiFormat => resolveAiApiFormat(
    readSettingOrDefault(SettingsKeys.aiAssistantApiFormat),
  );

  /// Persists the user's own provider (base URL / key /
  /// model / format) from the key sheet; empty key
  /// clears back to the app relay.
  static Future<void> saveUserKey(
    String key, {
    String? model,
    String? baseUrl,
    AiApiFormat? format,
  }) async {
    await GStorage.putSetting(SettingsKeys.aiAssistantApiKey, key.trim());
    if (model != null) {
      // Free-form for the direct channel (the user's own
      // account decides what it can use); empty = default.
      await GStorage.putSetting(SettingsKeys.aiAssistantModel, model.trim());
    }
    if (baseUrl != null) {
      await GStorage.putSetting(
        SettingsKeys.aiAssistantBaseUrl,
        baseUrl.trim(),
      );
    }
    if (format != null) {
      await GStorage.putSetting(
        SettingsKeys.aiAssistantApiFormat,
        format.storageValue,
      );
    }
  }

  /// The relay is the default channel, so the assistant
  /// works out of the box; not-configured only if the
  /// relay endpoint itself is missing.
  static bool get configured => kAiRelayUrl.isNotEmpty;

  static bool get usingUserKey => userKey.isNotEmpty;

  /// Random per-device id for relay rate limiting,
  /// generated once and kept on-device.
  static String deviceId() {
    final stored = readSettingOrDefault(
      SettingsKeys.aiAssistantDeviceId,
    ).trim();
    if (stored.isNotEmpty) return stored;
    final random = Random.secure();
    final id = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    unawaited(GStorage.putSetting(SettingsKeys.aiAssistantDeviceId, id));
    return id;
  }

  /// Effective model: the relay always uses the app's
  /// DeepSeek model; direct uses the user's stored model
  /// name as-is. Batch 342: no relay model choice.
  static String get model => resolveAiAssistantModel(
    readSettingOrDefault(SettingsKeys.aiAssistantModel),
    direct: usingUserKey,
  );

  /// The stored direct-channel model name (empty = default),
  /// for prefilling the key sheet's free-form model field
  /// without mixing in the relay choice.
  static String get storedModelName =>
      readSettingOrDefault(SettingsKeys.aiAssistantModel).trim();

  static bool get entryEnabled =>
      readSettingOrDefault(SettingsKeys.aiAssistantEntryEnabled);

  static List<AiChatMessage> loadHistory() => decodeAiHistory(
    readSettingOrDefault(SettingsKeys.aiAssistantHistoryJson),
  );

  static Future<void> saveHistory(List<AiChatMessage> messages) =>
      GStorage.putSetting(
        SettingsKeys.aiAssistantHistoryJson,
        encodeAiHistory(messages),
      );

  static Future<void> clearHistory() =>
      GStorage.putSetting(SettingsKeys.aiAssistantHistoryJson, '');

  /// One assistant turn. [history] is the conversation so
  /// far (without the new user message); only the recent
  /// turns ride along. [onPreview] receives the reply text
  /// as it streams in. Throws [AiAssistantException] for
  /// not-configured / image-unsupported / network / HTTP /
  /// timeout / cancelled.
  static Future<AiAssistantAnswer> ask({
    required List<AiChatMessage> history,
    required String userText,
    Uint8List? imageBytes,
    String imageMime = 'image/jpeg',
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
  }) async {
    if (!configured) {
      throw const AiAssistantException(AiAssistantErrorKind.notConfigured);
    }
    final turns = trimAiTurns([
      for (final message in history)
        AiTurn(
          role: message.role,
          text: message.hasImage && message.isUser
              ? '${message.text}（附了一张图片）'
              : message.text,
        ),
      AiTurn(
        role: 'user',
        text: userText.trim().isEmpty ? '看看这张图，推荐相近的作品' : userText,
        imageDataUrl: imageBytes == null
            ? null
            : 'data:$imageMime;base64,${base64Encode(imageBytes)}',
      ),
    ]);
    final raw = await _callModel(
      turns,
      hasImage: imageBytes != null,
      onPreview: onPreview,
      cancelToken: cancelToken,
    );
    final plan = parseAiPlan(raw);
    final degraded = plan == null;
    final effectivePlan = plan ?? fallbackAiPlan(userText);
    final cards = await assembleAiCards(
      plan: effectivePlan,
      searchCandidate: _searchCandidate,
      searchKeyword: _searchKeyword,
    );
    final reply = effectivePlan.reply.isNotEmpty
        ? effectivePlan.reply
        : (cards.isEmpty ? '' : '为你找到这些，看看有没有合眼缘的。');
    return AiAssistantAnswer(
      reply: reply,
      cards: cards,
      notice: degraded
          ? 'AI 回复没法解析，已按你的原话直接搜索'
          : (cards.isEmpty &&
                    (effectivePlan.candidates.isNotEmpty ||
                        effectivePlan.keywords.isNotEmpty)
                ? '真实数据源里没找到匹配的作品，换个说法试试'
                : null),
    );
  }

  /// Batch 321 (#4): free-text generation through the same
  /// channel (user key → relay). Used by the episode
  /// summary; throws [AiAssistantException] on failure.
  static Future<String> generateText(
    String prompt, {
    required String instructions,
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
  }) {
    final turns = [AiTurn(role: 'user', text: prompt)];
    return _callModel(
      turns,
      hasImage: false,
      onPreview: onPreview,
      cancelToken: cancelToken,
      instructions: instructions,
      rawPreview: true,
    );
  }

  static ({String url, Map<String, String> headers}) _endpointFor(
    AiChannel target,
  ) => aiChannelEndpoint(
    channel: target,
    userKey: userKey,
    deviceId: deviceId(),
    baseUrl: baseUrl,
    format: apiFormat,
  );

  /// Wire format of the next request: the relay always
  /// speaks Responses; direct uses the user's choice.
  static AiApiFormat _requestFormatFor(AiChannel target) =>
      target == AiChannel.direct ? apiFormat : AiApiFormat.responses;

  // No dio receive timeout: the stream loop enforces
  // first-byte (90s, above the relay's 60s upstream
  // timeout), idle (45s, heartbeat-reset) and overall
  // (180s) deadlines itself.
  static Dio _dio(Map<String, String> headers) => Dio(
    BaseOptions(connectTimeout: const Duration(seconds: 20), headers: headers),
  );

  static AiAssistantException _quotaException() => const AiAssistantException(
    AiAssistantErrorKind.quota,
    '',
    kAiQuotaMessageKey,
  );

  static bool _isQuota(int? status, String body) =>
      status == 429 ||
      body.toLowerCase().contains('rate limit') ||
      body.toLowerCase().contains('quota') ||
      body.contains('daily_limit');

  /// Streaming only — Responses on the relay and (by
  /// default) on the direct channel; a custom provider may
  /// pick Chat Completions. Batch 342: attempt order is the
  /// user's own key (direct) or the relay alone — no
  /// fallback rotation. Image rejection is surfaced as its
  /// own kind, never retried into a text-only fake.
  static Future<String> _callModel(
    List<AiTurn> turns, {
    required bool hasImage,
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
    String? instructions,
    bool rawPreview = false,
  }) async {
    final attempts = aiAssistantAttemptOrder(hasUserKey: usingUserKey);
    final target = attempts.first == AiAttempt.userDirect
        ? AiChannel.direct
        : AiChannel.relay;
    return _callDirectOrRelay(
      turns,
      hasImage: hasImage,
      onPreview: onPreview,
      cancelToken: cancelToken,
      instructions: instructions,
      rawPreview: rawPreview,
      target: target,
      effectiveModel: model,
    );
  }

  /// One call on the user's own provider (direct) or the
  /// Supabase relay. Batch 342: an overall deadline caps the
  /// whole request + stream, so the UI can never spin
  /// forever; relay JSON errors map to honest kinds.
  static Future<String> _callDirectOrRelay(
    List<AiTurn> turns, {
    required bool hasImage,
    required AiChannel target,
    required String effectiveModel,
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
    String? instructions,
    bool rawPreview = false,
  }) async {
    final sys = instructions ?? aiAssistantInstructions();
    final format = _requestFormatFor(target);
    final body = format == AiApiFormat.chatCompletions
        ? buildChatCompletionsRequest(
            model: effectiveModel,
            instructions: sys,
            turns: turns,
          )
        : buildResponsesRequest(
            model: effectiveModel,
            instructions: sys,
            turns: turns,
            stream: true,
          );
    // A single overall deadline covers connect, first byte
    // and the entire stream. It cancels the Dio call/stream
    // and surfaces an honest timeout (never a forever spin).
    final overallCancel = CancelToken();
    var timedOut = false;
    Timer? overallTimer;
    void abortForTimeout() {
      timedOut = true;
      overallCancel.cancel('ai_overall_timeout');
    }

    if (cancelToken != null) {
      // If the caller cancels, our own token follows so Dio
      // aborts the in-flight request immediately.
      unawaited(
        cancelToken.whenCancel.then((_) {
          if (!overallCancel.isCancelled) overallCancel.cancel();
        }),
      );
    }

    // B348b: coalesce per-token previews (extraction +
    // whole-page rebuild) to ~10/s; flushed in finally so
    // the final partial text still lands on error/cancel.
    final previewThrottler = PreviewThrottler();
    try {
      overallTimer = Timer(kAiOverallTimeout, abortForTimeout);
      final endpoint = _endpointFor(target);
      final response = await _dio(endpoint.headers).post<ResponseBody>(
        endpoint.url,
        data: body,
        options: Options(responseType: ResponseType.stream),
        cancelToken: overallCancel,
      );
      final stream = response.data?.stream;
      if (stream == null) {
        throw const AiAssistantException(AiAssistantErrorKind.network);
      }
      // Relay JSON error responses (502 unconfigured /
      // upstream_timeout / daily_limit / ...) arrive as a
      // JSON body even with a 200? No: they are non-2xx and
      // handled in the Dio catch below. A 200 JSON body on
      // the relay is not expected for stream:true.
      final buffer = StringBuffer();
      var sawCompletedText = false;
      await _consumeStream(
        stream,
        cancelToken: overallCancel,
        onLine: (line) {
          final error = format == AiApiFormat.chatCompletions
              ? parseChatStreamError(line)
              : parseResponsesStreamError(line);
          if (error != null) {
            if (_isQuota(null, error)) throw _quotaException();
            if (hasImage && isImageUnsupportedError(error)) {
              throw const AiAssistantException(
                AiAssistantErrorKind.imageUnsupported,
              );
            }
            throw AiAssistantException(AiAssistantErrorKind.http, error);
          }
          final delta = format == AiApiFormat.chatCompletions
              ? parseChatStreamDelta(line)
              : parseResponsesStreamDelta(line);
          if (delta == null) return;
          if (format == AiApiFormat.responses &&
              line.contains('response.completed')) {
            // Full text, replaces whatever deltas accumulated.
            buffer
              ..clear()
              ..write(delta);
            sawCompletedText = true;
          } else if (!sawCompletedText) {
            buffer.write(delta);
          }
          if (onPreview != null) {
            previewThrottler.add(
              buffer.toString,
              (raw) => onPreview(rawPreview ? raw : partialReplyPreview(raw)),
            );
          }
        },
      );
      final text = buffer.toString();
      if (text.trim().isEmpty) {
        throw const AiAssistantException(AiAssistantErrorKind.network);
      }
      return text;
    } on DioException catch (e) {
      if (timedOut) {
        throw const AiAssistantException(AiAssistantErrorKind.timeout);
      }
      if (CancelToken.isCancel(e)) {
        throw const AiAssistantException(AiAssistantErrorKind.cancelled);
      }
      final status = e.response?.statusCode;
      final errorBody = await _errorBody(e);
      final mapped = _mapErrorBody(status, errorBody, hasImage: hasImage);
      if (mapped != null) throw mapped;
      AnikumoLogger().w('AiAssistant: network failure', error: e);
      throw const AiAssistantException(AiAssistantErrorKind.network);
    } on AiAssistantException {
      if (timedOut) {
        throw const AiAssistantException(AiAssistantErrorKind.timeout);
      }
      rethrow;
    } finally {
      previewThrottler.flush();
      overallTimer?.cancel();
    }
  }

  /// Maps a non-2xx HTTP error body to a precise exception
  /// kind, or null when nothing more specific than the
  /// status code is known. Relay JSON errors:
  /// {"error":"unconfigured"} -> notConfigured,
  /// {"error":"upstream_timeout"} -> timeout,
  /// {"error":"daily_limit"} / 429 -> quota, else HTTP.
  static AiAssistantException? _mapErrorBody(
    int? status,
    String body, {
    required bool hasImage,
  }) {
    final lower = body.toLowerCase();
    if (status == 429 ||
        lower.contains('daily_limit') ||
        lower.contains('rate limit') ||
        lower.contains('quota')) {
      return _quotaException();
    }
    if (lower.contains('"unconfigured"')) {
      return const AiAssistantException(AiAssistantErrorKind.notConfigured);
    }
    if (lower.contains('"upstream_timeout"') || lower.contains('"timeout"')) {
      return const AiAssistantException(AiAssistantErrorKind.timeout);
    }
    if (hasImage && isImageUnsupportedError(body)) {
      return const AiAssistantException(AiAssistantErrorKind.imageUnsupported);
    }
    if (status != null && status >= 400) {
      var detail = '$status';
      final marker = RegExp(r'"error"\s*:\s*"([^"]+)"').firstMatch(body);
      if (marker != null && marker.group(1)!.isNotEmpty) {
        detail = '$status ${marker.group(1)}';
      }
      return AiAssistantException(AiAssistantErrorKind.http, detail);
    }
    return null;
  }

  /// Reads SSE lines with deadlines: first byte within
  /// [kAiFirstByteTimeout], then no gap over
  /// [kAiStreamIdleTimeout] — every line resets the idle
  /// timer, including the relay's `: ping` heartbeats
  /// (which carry no payload). A first-byte/idle miss
  /// surfaces as [AiAssistantErrorKind.timeout]. [onLine]
  /// may throw an [AiAssistantException] to abort.
  /// Cancellation via [cancelToken] surfaces as cancelled.
  static Future<void> _consumeStream(
    Stream<Uint8List> stream, {
    required void Function(String line) onLine,
    CancelToken? cancelToken,
  }) {
    final completer = Completer<void>();
    Timer? deadline;
    late final StreamSubscription<String> subscription;

    void finish([Object? error]) {
      deadline?.cancel();
      unawaited(subscription.cancel());
      if (completer.isCompleted) return;
      if (error == null) {
        completer.complete();
      } else {
        completer.completeError(error);
      }
    }

    void armDeadline(Duration limit) {
      deadline?.cancel();
      deadline = Timer(
        limit,
        () => finish(const AiAssistantException(AiAssistantErrorKind.timeout)),
      );
    }

    armDeadline(kAiFirstByteTimeout);
    subscription = stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            // Heartbeats and blank lines count as activity.
            armDeadline(kAiStreamIdleTimeout);
            if (isSseHeartbeatLine(line) || line.trim().isEmpty) return;
            try {
              onLine(line);
            } catch (e) {
              finish(e);
            }
          },
          onError: (Object e) => finish(
            e is AiAssistantException
                ? e
                : const AiAssistantException(AiAssistantErrorKind.network),
          ),
          onDone: () => finish(),
          cancelOnError: true,
        );
    if (cancelToken != null) {
      unawaited(
        cancelToken.whenCancel.then(
          (_) => finish(
            const AiAssistantException(AiAssistantErrorKind.cancelled),
          ),
        ),
      );
    }
    return completer.future;
  }

  static Future<String> _errorBody(DioException e) async {
    final data = e.response?.data;
    try {
      if (data is ResponseBody) {
        final bytes = await data.stream
            .fold<List<int>>([], (all, chunk) => all..addAll(chunk))
            .timeout(const Duration(seconds: 5));
        return utf8.decode(bytes, allowMalformed: true);
      }
      return data?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }

  // ── Real-source resolution ──────────────────────────

  /// Resolves one candidate. Batch 342: if the exact title
  /// finds nothing, retry once or twice with a simplified
  /// title (brackets/season/subtitle stripped) so a
  /// candidate does not vanish just because the model wrote
  /// a decorated name. Never throws (the caller turns null
  /// into a placeholder card).
  static Future<AiCard?> _searchCandidate(AiCandidate candidate) async {
    for (final title in aiTitleSearchVariants(candidate.title)) {
      try {
        final card = await switch (candidate.zone) {
          AiZone.anime => _animeCard(title, candidate.reason),
          AiZone.manga => _mangaCard(title, candidate.reason),
          AiZone.novel => _novelCard(title, candidate.reason),
          AiZone.film => _filmCard(title, candidate.reason),
        };
        if (card != null) return card;
      } catch (_) {
        // Try the next variant; null -> placeholder card.
      }
    }
    return null;
  }

  static Future<List<AiCard>> _searchKeyword(AiZone zone, String keyword) {
    return switch (zone) {
      AiZone.anime => _animeKeyword(keyword),
      AiZone.manga => _mangaKeyword(keyword),
      AiZone.novel => _novelKeyword(keyword),
      AiZone.film => _filmKeyword(keyword),
    };
  }

  static Future<AiCard?> _animeCard(String title, String reason) async {
    final page = await BangumiApi.bangumiSearch(
      title,
      limit: 10,
    ).timeout(const Duration(seconds: 20), onTimeout: () => null);
    final items = page?.items ?? const [];
    if (items.isEmpty) return null;
    final index = pickBestTitleMatch([
      for (final item in items)
        item.nameCn.isNotEmpty ? item.nameCn : item.name,
    ], title);
    if (index < 0) return null;
    final item = items[index];
    return AiCard(
      zone: AiZone.anime,
      title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
      coverUrl: item.images['large'] ?? item.images['common'] ?? '',
      score: item.ratingScore > 0 ? item.ratingScore : null,
      reason: reason,
      meta: item.airDate.length >= 4 ? item.airDate.substring(0, 4) : '',
      bangumiItem: item,
    );
  }

  static Future<List<AiCard>> _animeKeyword(String keyword) async {
    final page = await BangumiApi.bangumiSearch(
      keyword,
      limit: 8,
    ).timeout(const Duration(seconds: 20), onTimeout: () => null);
    return [
      for (final item in (page?.items ?? const []).take(4))
        AiCard(
          zone: AiZone.anime,
          title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
          coverUrl: item.images['large'] ?? item.images['common'] ?? '',
          score: item.ratingScore > 0 ? item.ratingScore : null,
          meta: item.airDate.length >= 4 ? item.airDate.substring(0, 4) : '',
          bangumiItem: item,
        ),
    ];
  }

  static Future<AiCard?> _mangaCard(String title, String reason) async {
    final results = await MangaApi.searchMangaMulti(
      title,
      limit: 12,
    ).timeout(const Duration(seconds: 25), onTimeout: () => const []);
    final ranked = filterRelevantMangaResults(
      rankMangaResults(results, title),
      title,
      strict: true,
    );
    if (ranked.isEmpty) return null;
    final index = pickBestTitleMatch([for (final i in ranked) i.title], title);
    if (index < 0) return null;
    final item = ranked[index];
    return AiCard(
      zone: AiZone.manga,
      title: item.title,
      coverUrl: item.coverUrl,
      reason: reason,
      meta: [
        if (item.author.isNotEmpty) item.author,
        if (item.year != null) '${item.year}',
      ].join(' · '),
      mangaItem: item,
    );
  }

  static Future<List<AiCard>> _mangaKeyword(String keyword) async {
    final results = await MangaApi.searchMangaMulti(
      keyword,
      limit: 16,
    ).timeout(const Duration(seconds: 25), onTimeout: () => const []);
    final ranked = filterRelevantMangaResults(
      rankMangaResults(results, keyword),
      keyword,
      strict: true,
    );
    return [
      for (final item in ranked.take(4))
        AiCard(
          zone: AiZone.manga,
          title: item.title,
          coverUrl: item.coverUrl,
          meta: item.author,
          mangaItem: item,
        ),
    ];
  }

  static Future<AiCard?> _novelCard(String title, String reason) async {
    final results = await NovelApi.searchCross(
      title,
    ).timeout(const Duration(seconds: 35), onTimeout: () => const []);
    final ranked = rankNovels(title, results, strict: true);
    if (ranked.isEmpty) return null;
    final index = pickBestTitleMatch([for (final i in ranked) i.title], title);
    if (index < 0) return null;
    final item = ranked[index];
    return AiCard(
      zone: AiZone.novel,
      title: item.title,
      coverUrl: item.coverUrl,
      reason: reason,
      meta: [
        if (item.author.isNotEmpty) item.author,
        if (item.kind.isNotEmpty) item.kind,
      ].join(' · '),
      novelItem: item,
    );
  }

  static Future<List<AiCard>> _novelKeyword(String keyword) async {
    final results = await NovelApi.searchCross(
      keyword,
    ).timeout(const Duration(seconds: 35), onTimeout: () => const []);
    final ranked = rankNovels(keyword, results, strict: true);
    return [
      for (final item in ranked.take(4))
        AiCard(
          zone: AiZone.novel,
          title: item.title,
          coverUrl: item.coverUrl,
          meta: item.author,
          novelItem: item,
        ),
    ];
  }

  static Future<AiCard?> _filmCard(String title, String reason) async {
    final works = await TmdbEnrichService.instance
        .searchWorks(title)
        .timeout(const Duration(seconds: 20), onTimeout: () => const []);
    if (works.isNotEmpty) {
      final index = pickBestTitleMatch([for (final w in works) w.title], title);
      if (index >= 0) {
        final work = works[index];
        return AiCard(
          zone: AiZone.film,
          title: work.title,
          coverUrl: work.posterUrl ?? '',
          score: work.score > 0 ? work.score : null,
          reason: reason,
          meta: work.year != null ? '${work.year}' : '',
          tmdbWork: work,
          filmYear: work.year,
          filmIsSeries: work.isSeries,
        );
      }
    }
    // No TMDB key / no TMDB hit: the installed film
    // sources themselves are the real data.
    final items = await _filmSourceSearch(title);
    if (items.isEmpty) return null;
    final index = pickBestTitleMatch([for (final i in items) i.title], title);
    if (index < 0) return null;
    return _cardFromMediaItem(items[index], reason);
  }

  static Future<List<AiCard>> _filmKeyword(String keyword) async {
    final works = await TmdbEnrichService.instance
        .searchWorks(keyword)
        .timeout(const Duration(seconds: 20), onTimeout: () => const []);
    if (works.isNotEmpty) {
      return [
        for (final work in works.take(4))
          AiCard(
            zone: AiZone.film,
            title: work.title,
            coverUrl: work.posterUrl ?? '',
            score: work.score > 0 ? work.score : null,
            meta: work.year != null ? '${work.year}' : '',
            tmdbWork: work,
            filmYear: work.year,
            filmIsSeries: work.isSeries,
          ),
      ];
    }
    final items = await _filmSourceSearch(keyword);
    return [for (final item in items.take(4)) _cardFromMediaItem(item, '')];
  }

  static AiCard _cardFromMediaItem(MediaItem item, String reason) => AiCard(
    zone: AiZone.film,
    title: item.title,
    coverUrl: item.artwork.poster ?? '',
    score: item.rating.score > 0 ? item.rating.score : null,
    reason: reason,
    meta: item.year != null ? '${item.year}' : '',
    filmItem: item,
    filmYear: item.year,
    filmIsSeries: item.mediaType == MediaType.series,
  );

  static Future<List<MediaItem>> _filmSourceSearch(String keyword) async {
    final service = VideoEngineService.instance;
    service.loadRegistry();
    if (!service.hasSources) return const [];
    try {
      final engine = await service.engine();
      final page = await engine
          .search(SearchRequest(keyword: keyword))
          .timeout(const Duration(seconds: 25));
      return page.items;
    } catch (_) {
      return const [];
    }
  }

  /// Resolves a film card to a playable source item, the
  /// same way the film search page's TMDB mode does.
  /// Null = no installed source carries it (the page then
  /// hands the title to the film search instead).
  static Future<MediaItem?> resolveFilmCard(AiCard card) async {
    if (card.filmItem != null) return card.filmItem;
    final work =
        card.tmdbWork ??
        TmdbWork(
          tmdbId: 0,
          isSeries: card.filmIsSeries,
          title: card.title,
          year: card.filmYear,
        );
    final service = VideoEngineService.instance;
    service.loadRegistry();
    if (!service.hasSources) return null;
    final engine = await service.engine();
    final matcher = TmdbWorkMatcher(
      (kw) async => (await engine.search(SearchRequest(keyword: kw))).items,
    );
    final matches = await matcher
        .matchesFor(work)
        .timeout(const Duration(seconds: 30), onTimeout: () => const []);
    return matches.isEmpty ? null : matches.first;
  }
}
