import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:liuguang_core/liuguang_core.dart';

import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_vireonix_client.dart';
import 'package:anikumo/services/liuguang/tmdb_enrich.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/manga/manga_api.dart';
import 'package:anikumo/services/manga/manga_search_utils.dart';
import 'package:anikumo/services/novel/novel_api.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 316: AI recommendation assistant — service layer.
///
/// No AI key ships in the app (user ruling): the default
/// channel is the Supabase relay, which forwards the
/// Responses-shaped body and passes the response through;
/// a user-filled key switches to calling OpenMinds'
/// Responses API directly (the only shape it serves).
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

  /// Batch 339: relay model choice (auto / gpt61 / deepseek).
  /// Ignored while a direct key is set.
  static AiModelChoice get modelChoice => resolveAiModelChoice(
    readSettingOrDefault(SettingsKeys.aiAssistantModelChoice),
  );

  static AiChannel get channel => resolveAiChannel(
    userKey,
    choice: modelChoice,
  );

  /// Chinese source string naming the active channel,
  /// for the page subtitle (S.t at the call site). The
  /// relay rotates upstreams itself — no manual switch.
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
  /// clears back to the auto-rotating relay.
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

  /// Batch 339: persists the relay model choice; the direct
  /// key path keeps its own free-form model.
  static Future<void> saveModelChoice(AiModelChoice choice) =>
      GStorage.putSetting(
        SettingsKeys.aiAssistantModelChoice,
        choice.storageValue,
      );

  /// The relay is the default channel, so the assistant
  /// works out of the box; not-configured only if the
  /// relay endpoint itself is missing.
  static bool get configured => kAiRelayUrl.isNotEmpty;

  /// Batch 321: a relay failure falls over to the keyless
  /// vireonix direct channel for quota / HTTP / network
  /// errors; a user cancellation or image rejection does
  /// not (retrying would only fake or ignore it). Pure.
  static bool _fallbackToVireonix(AiAssistantErrorKind kind) => switch (kind) {
    AiAssistantErrorKind.quota ||
    AiAssistantErrorKind.http ||
    AiAssistantErrorKind.network ||
    AiAssistantErrorKind.notConfigured => true,
    AiAssistantErrorKind.cancelled ||
    AiAssistantErrorKind.imageUnsupported => false,
  };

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

  /// Effective model: relay auto/gpt61 use gpt-6.1-sol,
  /// relay deepseek uses the salgr model; direct uses the
  /// user's stored model name as-is.
  static String get model => resolveAiAssistantModel(
    readSettingOrDefault(SettingsKeys.aiAssistantModel),
    direct: usingUserKey,
    choice: modelChoice,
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
  /// not-configured / image-unsupported / network / HTTP.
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
  /// channel rotation (user key → relay 6.1 → FreeAI →
  /// vireonix direct). Used by the episode summary; throws
  /// [AiAssistantException] when every attempt fails.
  static Future<String> generateText(
    String prompt, {
    required String instructions,
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
  }) {
    final turns = [
      AiTurn(role: 'user', text: prompt),
    ];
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
  // first-byte (180s) and idle (60s, heartbeat-reset)
  // deadlines itself, since the relay's free fallback
  // can think for 1-2 minutes before its first token.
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

  /// Streaming only — OpenMinds accepts nothing else, on
  /// both the relay and the direct channel. Image
  /// rejection is surfaced as its own kind, never retried
  /// into a text-only fake.
  static Future<String> _callModel(
    List<AiTurn> turns, {
    required bool hasImage,
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
    String? instructions,
    bool rawPreview = false,
  }) async {
    final attempts = aiAssistantAttemptOrder(
      hasUserKey: usingUserKey,
      choice: modelChoice,
    );
    AiAssistantException? lastError;
    for (final attempt in attempts) {
      try {
        if (attempt == AiAttempt.vireonix) {
          final text = await VireonixClient.call(
            turns,
            onPreview: onPreview,
            cancelToken: cancelToken,
            instructions: instructions,
          );
          if (text != null && text.trim().isNotEmpty) return text;
          lastError ??= const AiAssistantException(
            AiAssistantErrorKind.network,
          );
          continue;
        }
        final (target, effectiveModel) = switch (attempt) {
          // Batch 339: DeepSeek uncensored rides the relay's
          // salgr channel; the auto relay fallback stays on
          // gpt-6.1-sol with no channel header.
          AiAttempt.salgr => (AiChannel.salgr, kAiSalgrModel),
          AiAttempt.relay => (AiChannel.relay, kAiAssistantDefaultModel),
          _ => (channel, model),
        };
        return await _callDirectOrRelay(
          turns,
          hasImage: hasImage,
          onPreview: onPreview,
          cancelToken: cancelToken,
          instructions: instructions,
          rawPreview: rawPreview,
          target: target,
          effectiveModel: effectiveModel,
        );
      } on AiAssistantException catch (e) {
        lastError = e;
        // Batch 321: the user's own key is the first and
        // only pick — no silent fallback to the relay.
        if (attempt == AiAttempt.userDirect) rethrow;
        // Batch 339: a failed salgr attempt falls back to
        // the auto chain (relay 6.1 → FreeAI → vireonix)
        // so the user still gets an answer; only a user
        // cancellation stops the rotation.
        if (attempt == AiAttempt.salgr) {
          if (e.kind == AiAssistantErrorKind.cancelled) rethrow;
          continue;
        }
        if (!_fallbackToVireonix(e.kind)) rethrow;
      }
    }
    throw lastError ?? const AiAssistantException(AiAssistantErrorKind.network);
  }

  /// One call on the user's own provider (direct) or the
  /// Supabase relay — the batch 316-318 path unchanged.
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
    try {
      final endpoint = _endpointFor(target);
      final response = await _dio(endpoint.headers).post<ResponseBody>(
        endpoint.url,
        data: body,
        options: Options(responseType: ResponseType.stream),
        cancelToken: cancelToken,
      );
      final stream = response.data?.stream;
      if (stream == null) {
        throw const AiAssistantException(AiAssistantErrorKind.network);
      }
      final buffer = StringBuffer();
      var sawCompletedText = false;
      await _consumeStream(
        stream,
        cancelToken: cancelToken,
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
          onPreview?.call(
            rawPreview
                ? buffer.toString()
                : partialReplyPreview(buffer.toString()),
          );
        },
      );
      final text = buffer.toString();
      if (text.trim().isEmpty) {
        throw const AiAssistantException(AiAssistantErrorKind.network);
      }
      return text;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        throw const AiAssistantException(AiAssistantErrorKind.cancelled);
      }
      final status = e.response?.statusCode;
      final errorBody = await _errorBody(e);
      if (_isQuota(status, errorBody)) {
        throw _quotaException();
      }
      if (hasImage && isImageUnsupportedError(errorBody)) {
        throw const AiAssistantException(AiAssistantErrorKind.imageUnsupported);
      }
      if (status != null && status >= 400) {
        throw AiAssistantException(AiAssistantErrorKind.http, '$status');
      }
      AnikumoLogger().w('AiAssistant: network failure', error: e);
      throw const AiAssistantException(AiAssistantErrorKind.network);
    }
  }

  /// Reads SSE lines with the batch-318 deadlines: first
  /// byte within [kAiFirstByteTimeout], then no gap over
  /// [kAiStreamIdleTimeout] — every line resets the idle
  /// timer, including the relay's `: ping` heartbeats
  /// (which carry no payload). [onLine] may throw an
  /// [AiAssistantException] to abort. Cancellation via
  /// [cancelToken] surfaces as the cancelled kind.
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
        () => finish(const AiAssistantException(AiAssistantErrorKind.network)),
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

  static Future<AiCard?> _searchCandidate(AiCandidate candidate) async {
    return switch (candidate.zone) {
      AiZone.anime => _animeCard(candidate.title, candidate.reason),
      AiZone.manga => _mangaCard(candidate.title, candidate.reason),
      AiZone.novel => _novelCard(candidate.title, candidate.reason),
      AiZone.film => _filmCard(candidate.title, candidate.reason),
    };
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
    final page = await BangumiApi.bangumiSearch(title, limit: 10);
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
    final page = await BangumiApi.bangumiSearch(keyword, limit: 8);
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
    final works = await TmdbEnrichService.instance.searchWorks(title);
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
    final works = await TmdbEnrichService.instance.searchWorks(keyword);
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
