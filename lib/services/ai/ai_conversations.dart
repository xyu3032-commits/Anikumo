import 'dart:convert';

import 'package:anikumo/services/ai/ai_assistant.dart';

/// Batch 344: multi-conversation persistence for the AI
/// assistant. Conversations live in one settings JSON
/// payload (same storage pattern as the old single
/// history): {v, activeId, conversations:[...]}.
/// Caps keep growth bounded: newest 50 conversations,
/// newest 200 messages each.
const int kAiMaxConversations = 50;
const int kAiMaxMessagesPerConversation = 200;

class AiConversation {
  AiConversation({
    required this.id,
    required this.title,
    required this.updatedAt,
    required this.messages,
  });

  final String id;
  String title;
  int updatedAt;
  List<AiChatMessage> messages;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'updatedAt': updatedAt,
    'messages': [for (final m in messages) m.toJson()],
  };

  static AiConversation? fromJson(dynamic json) {
    if (json is! Map) return null;
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return AiConversation(
      id: id,
      title: json['title']?.toString() ?? '',
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      messages: [
        for (final raw in (json['messages'] as List? ?? const []))
          ?AiChatMessage.fromJson(raw),
      ],
    );
  }
}

/// Title from the first user message (trimmed, capped).
String aiConversationTitle(List<AiChatMessage> messages) {
  for (final m in messages) {
    if (m.isUser && m.text.trim().isNotEmpty) {
      final t = m.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      return t.length <= 24 ? t : '${t.substring(0, 24)}…';
    }
  }
  return '';
}

class AiConversationStore {
  AiConversationStore({required this.conversations, required this.activeId});

  List<AiConversation> conversations;
  String activeId;

  AiConversation? get active {
    for (final c in conversations) {
      if (c.id == activeId) return c;
    }
    return conversations.isEmpty ? null : conversations.first;
  }

  /// Sort newest first, apply caps. Returns this.
  AiConversationStore normalized() {
    conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (conversations.length > kAiMaxConversations) {
      conversations = conversations.sublist(0, kAiMaxConversations);
    }
    for (final c in conversations) {
      if (c.messages.length > kAiMaxMessagesPerConversation) {
        c.messages = c.messages.sublist(
          c.messages.length - kAiMaxMessagesPerConversation,
        );
      }
    }
    if (active == null && conversations.isNotEmpty) {
      activeId = conversations.first.id;
    }
    return this;
  }

  String encode() => jsonEncode({
    'v': 1,
    'activeId': activeId,
    'conversations': [for (final c in conversations) c.toJson()],
  });

  static AiConversationStore decode(String raw) {
    if (raw.trim().isEmpty) {
      return AiConversationStore(conversations: [], activeId: '');
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return AiConversationStore(conversations: [], activeId: '');
      }
      return AiConversationStore(
        conversations: [
          for (final raw in (decoded['conversations'] as List? ?? const []))
            ?AiConversation.fromJson(raw),
        ],
        activeId: decoded['activeId']?.toString() ?? '',
      ).normalized();
    } catch (_) {
      return AiConversationStore(conversations: [], activeId: '');
    }
  }
}
