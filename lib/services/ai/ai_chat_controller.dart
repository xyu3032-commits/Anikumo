import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/ai/ai_conversations.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

typedef AiAskFn =
    Future<AiAssistantAnswer> Function({
      required List<AiChatMessage> history,
      required String userText,
      Uint8List? imageBytes,
      String imageMime,
      void Function(String replyPreview)? onPreview,
      CancelToken? cancelToken,
    });

/// Batch 344: conversation state lives here, not in the
/// page State. Leaving the AI page mid-stream no longer
/// cancels the request: it keeps running, the partial
/// reply is persisted as it streams, and the finished
/// answer lands in its conversation. Reopening the page
/// restores the last active conversation.
class AiChatController extends ChangeNotifier {
  AiChatController({
    String Function()? loadRaw,
    String Function()? loadLegacyRaw,
    Future<void> Function(String raw)? saveRaw,
    AiAskFn? askFn,
  }) : _loadRaw =
           loadRaw ??
           (() =>
               readSettingOrDefault(SettingsKeys.aiAssistantConversationsJson)),
       _loadLegacyRaw =
           loadLegacyRaw ??
           (() => readSettingOrDefault(SettingsKeys.aiAssistantHistoryJson)),
       _saveRaw =
           saveRaw ??
           ((raw) => GStorage.putSetting(
             SettingsKeys.aiAssistantConversationsJson,
             raw,
           )),
       _askFn = askFn ?? AiAssistantService.ask {
    _store = AiConversationStore.decode(_loadRaw());
    if (_store.conversations.isEmpty) {
      // Migrate the pre-B344 single history, if any.
      final legacy = decodeAiHistory(_loadLegacyRaw());
      if (legacy.isNotEmpty) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final conv = AiConversation(
          id: 'c$now',
          title: aiConversationTitle(legacy),
          updatedAt: legacy.last.ts > 0 ? legacy.last.ts : now,
          messages: legacy,
        );
        _store = AiConversationStore(conversations: [conv], activeId: conv.id);
        unawaited(_persist());
      }
    }
    if (_store.conversations.isEmpty) {
      final conv = _freshConversation();
      _store = AiConversationStore(conversations: [conv], activeId: conv.id);
    }
  }

  static final AiChatController instance = AiChatController();

  final String Function() _loadRaw;
  final String Function() _loadLegacyRaw;
  final Future<void> Function(String raw) _saveRaw;
  final AiAskFn _askFn;

  late AiConversationStore _store;
  String? _busyConversationId;
  String _preview = '';
  int _waitSeconds = 0;
  Timer? _waitTimer;
  Timer? _persistThrottle;
  CancelToken? _cancelToken;
  String? _retryText;
  String? _retryConversationId;

  List<AiConversation> get conversations => _store.conversations;
  AiConversation get active => _store.active!;
  String get activeId => _store.activeId;
  List<AiChatMessage> get messages => active.messages;
  bool get busy => _busyConversationId != null;
  bool get busyInActive => _busyConversationId == activeId;
  String get preview => busyInActive ? _preview : '';
  int get waitSeconds => _waitSeconds;
  String? get retryText => _retryConversationId == activeId ? _retryText : null;

  AiConversation _freshConversation() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return AiConversation(
      id: 'c$now-${now.hashCode & 0xffff}',
      title: '',
      updatedAt: now,
      messages: [],
    );
  }

  Future<void> _persist() async {
    _store.normalized();
    await _saveRaw(_store.encode());
  }

  DateTime? _lastPreviewPersist;

  void _persistThrottled() {
    // First partial lands immediately (exit right after
    // streaming starts still keeps it); then at most
    // once per 2s.
    final now = DateTime.now();
    if (_lastPreviewPersist == null ||
        now.difference(_lastPreviewPersist!) >=
            const Duration(seconds: 2)) {
      _lastPreviewPersist = now;
      unawaited(_persist());
      return;
    }
    if (_persistThrottle?.isActive ?? false) return;
    _persistThrottle = Timer(const Duration(seconds: 2), () {
      _lastPreviewPersist = DateTime.now();
      unawaited(_persist());
    });
  }

  /// New empty conversation becomes active. Reuses the
  /// current one when it is still empty (no pile-up).
  void newConversation() {
    if (active.messages.isEmpty) return;
    final conv = _freshConversation();
    _store.conversations = [conv, ..._store.conversations];
    _store.activeId = conv.id;
    _retryText = null;
    unawaited(_persist());
    notifyListeners();
  }

  void switchTo(String id) {
    if (id == activeId) return;
    if (!_store.conversations.any((c) => c.id == id)) return;
    _store.activeId = id;
    unawaited(_persist());
    notifyListeners();
  }

  void deleteConversation(String id) {
    if (_busyConversationId == id) _cancelToken?.cancel();
    _store.conversations = [
      for (final c in _store.conversations)
        if (c.id != id) c,
    ];
    if (_store.conversations.isEmpty) {
      final conv = _freshConversation();
      _store.conversations = [conv];
      _store.activeId = conv.id;
    } else if (!_store.conversations.any((c) => c.id == _store.activeId)) {
      _store.activeId = _store.conversations.first.id;
    }
    unawaited(_persist());
    notifyListeners();
  }

  void renameConversation(String id, String title) {
    for (final c in _store.conversations) {
      if (c.id == id) c.title = title.trim();
    }
    unawaited(_persist());
    notifyListeners();
  }

  void cancel() => _cancelToken?.cancel();

  /// Send in the active conversation. Runs to completion
  /// even if the page is closed; partial text is saved
  /// (incomplete) as it streams.
  Future<void> send(
    String text, {
    Uint8List? imageBytes,
    String imageMime = 'image/jpeg',
    required String Function(AiAssistantException e) errorText,
    required String genericErrorText,
  }) async {
    final trimmed = text.trim();
    if (busy || (trimmed.isEmpty && imageBytes == null)) return;
    final conv = active;
    final history = List<AiChatMessage>.of(conv.messages);
    final now = DateTime.now().millisecondsSinceEpoch;
    conv.messages = [
      ...history,
      AiChatMessage(
        role: 'user',
        text: trimmed,
        hasImage: imageBytes != null,
        ts: now,
      ),
      // Streaming placeholder: persisted immediately so an
      // exit/kill mid-stream keeps the partial reply.
      AiChatMessage(role: 'assistant', text: '', ts: now, incomplete: true),
    ];
    if (conv.title.isEmpty) conv.title = aiConversationTitle(conv.messages);
    conv.updatedAt = now;
    _busyConversationId = conv.id;
    _preview = '';
    _lastPreviewPersist = null;
    _waitSeconds = 0;
    _retryText = null;
    _retryConversationId = null;
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    _waitTimer?.cancel();
    _waitTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (busy) {
        _waitSeconds++;
        notifyListeners();
      }
    });
    notifyListeners();
    await _persist();

    void replacePlaceholder(AiChatMessage message) {
      final msgs = List<AiChatMessage>.of(conv.messages);
      if (msgs.isNotEmpty && msgs.last.incomplete) {
        msgs[msgs.length - 1] = message;
      } else {
        msgs.add(message);
      }
      conv.messages = msgs;
      conv.updatedAt = DateTime.now().millisecondsSinceEpoch;
    }

    try {
      final answer = await _askFn(
        history: history,
        userText: trimmed,
        imageBytes: imageBytes,
        imageMime: imageMime,
        onPreview: (preview) {
          if (preview.isEmpty) return;
          _preview = preview;
          replacePlaceholder(
            AiChatMessage(
              role: 'assistant',
              text: preview,
              ts: now,
              incomplete: true,
            ),
          );
          _persistThrottled();
          notifyListeners();
        },
        cancelToken: cancelToken,
      );
      replacePlaceholder(
        AiChatMessage(
          role: 'assistant',
          text: answer.reply,
          cards: answer.cards,
          notice: answer.notice,
          ts: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } on AiAssistantException catch (e) {
      replacePlaceholder(
        AiChatMessage(
          role: 'assistant',
          text: _preview.isNotEmpty ? _preview : errorText(e),
          ts: DateTime.now().millisecondsSinceEpoch,
          incomplete: _preview.isNotEmpty,
        ),
      );
      if (e.kind != AiAssistantErrorKind.cancelled) {
        _retryText = trimmed;
        _retryConversationId = conv.id;
      }
    } catch (_) {
      replacePlaceholder(
        AiChatMessage(
          role: 'assistant',
          text: _preview.isNotEmpty ? _preview : genericErrorText,
          ts: DateTime.now().millisecondsSinceEpoch,
          incomplete: _preview.isNotEmpty,
        ),
      );
      _retryText = trimmed;
      _retryConversationId = conv.id;
    } finally {
      _waitTimer?.cancel();
      _waitTimer = null;
      _persistThrottle?.cancel();
      _busyConversationId = null;
      _preview = '';
      _cancelToken = null;
      await _persist();
      notifyListeners();
    }
  }
}
