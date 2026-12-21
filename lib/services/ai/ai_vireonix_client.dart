import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';

/// Batch 321: keyless vireonix direct client — the last
/// resort of the assistant's auto-rotation (after the
/// relay's 6.1 → FreeAI chain). Chat Completions shape,
/// `model=auto`, no Authorization header ever.
///
/// Stream first (`stream:true` SSE); when the server does
/// not speak SSE (a plain JSON body or a stream error),
/// retry once non-streaming so a one-shot reply still
/// shows. Waiting / cancellation reuse the caller's
/// [CancelToken] and the assistant's deadlines.
abstract final class VireonixClient {
  static Dio _dio(Map<String, String> headers) => Dio(
    BaseOptions(connectTimeout: const Duration(seconds: 20), headers: headers),
  );

  static Map<String, dynamic> _body(
    List<AiTurn> turns, {
    required bool stream,
    String? instructions,
  }) => buildChatCompletionsRequest(
    model: kVireonixModel,
    instructions: instructions ?? aiAssistantInstructions(),
    turns: turns,
    stream: stream,
  );

  /// One Chat Completions call. Returns the assistant text
  /// or null when vireonix is unreachable / unsupported /
  /// empty. Throws [AiAssistantException] only for
  /// cancellation, so the caller can stop the whole rotation.
  static Future<String?> call(
    List<AiTurn> turns, {
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
    String? instructions,
  }) async {
    // Batch 321 (#4): free-text callers (episode summary)
    // send their own instructions and want the raw text
    // previewed, not the assistant JSON's `reply` field.
    final bareText = instructions != null;
    try {
      final streamed = await _tryStream(
        turns,
        onPreview: onPreview,
        cancelToken: cancelToken,
        instructions: instructions,
        bareText: bareText,
      );
      if (streamed != null) return streamed;
    } on AiAssistantException catch (e) {
      if (e.kind == AiAssistantErrorKind.cancelled) rethrow;
      // SSE unsupported / stream error: fall through to the
      // one-shot non-streaming attempt.
    }
    return _tryNonStream(
      turns,
      onPreview: onPreview,
      cancelToken: cancelToken,
      instructions: instructions,
      bareText: bareText,
    );
  }

  static Future<String?> _tryStream(
    List<AiTurn> turns, {
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
    String? instructions,
    bool bareText = false,
  }) async {
    final endpoint = vireonixEndpoint(stream: true);
    try {
      final response = await _dio(endpoint.headers).post<ResponseBody>(
        endpoint.url,
        data: _body(turns, stream: true, instructions: instructions),
        options: Options(responseType: ResponseType.stream),
        cancelToken: cancelToken,
      );
      final stream = response.data?.stream;
      if (stream == null) return null;
      final contentType =
          response.headers.value('content-type')?.toLowerCase() ?? '';
      if (contentType.contains('application/json')) {
        // Server ignored stream:true and returned one JSON
        // payload — surface it as a one-shot reply.
        final raw = await stream
            .fold<List<int>>([], (all, chunk) => all..addAll(chunk))
            .timeout(const Duration(seconds: 90));
        final text = parseChatAssistantText(
          jsonDecode(utf8.decode(raw, allowMalformed: true)),
        );
        if (text != null) {
          onPreview?.call(bareText ? text : partialReplyPreview(text));
        }
        return text;
      }
      final buffer = StringBuffer();
      await _consumeSse(
        stream,
        cancelToken: cancelToken,
        onLine: (line) {
          if (parseChatStreamError(line) != null) {
            throw const AiAssistantException(AiAssistantErrorKind.http, 'vireonix');
          }
          final delta = parseChatStreamDelta(line);
          if (delta == null) return;
          buffer.write(delta);
          onPreview?.call(
            bareText ? buffer.toString() : partialReplyPreview(buffer.toString()),
          );
        },
      );
      final text = buffer.toString();
      return text.trim().isEmpty ? null : text;
    } on AiAssistantException {
      rethrow;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        throw const AiAssistantException(AiAssistantErrorKind.cancelled);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _tryNonStream(
    List<AiTurn> turns, {
    void Function(String replyPreview)? onPreview,
    CancelToken? cancelToken,
    String? instructions,
    bool bareText = false,
  }) async {
    final endpoint = vireonixEndpoint(stream: false);
    try {
      final response = await _dio(endpoint.headers).post<dynamic>(
        endpoint.url,
        data: _body(turns, stream: false, instructions: instructions),
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 120),
        ),
        cancelToken: cancelToken,
      );
      final data = response.data;
      final decoded = data is String
          ? jsonDecode(data)
          : data is Map
          ? data
          : null;
      final text = parseChatAssistantText(decoded);
      if (text != null) {
        onPreview?.call(bareText ? text : partialReplyPreview(text));
      }
      return text;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        throw const AiAssistantException(AiAssistantErrorKind.cancelled);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Same deadline model as the assistant's SSE loop:
  /// first byte within [kAiFirstByteTimeout], then every
  /// line (heartbeat included) resets the idle timer.
  static Future<void> _consumeSse(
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

    void arm(Duration limit) {
      deadline?.cancel();
      deadline = Timer(
        limit,
        () => finish(const AiAssistantException(AiAssistantErrorKind.http, 'timeout')),
      );
    }

    arm(kAiFirstByteTimeout);
    subscription = stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            arm(kAiStreamIdleTimeout);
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
}
