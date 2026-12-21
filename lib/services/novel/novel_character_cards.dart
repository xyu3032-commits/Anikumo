import 'dart:convert';

import 'package:anikumo/services/ai/ai_text_client.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 311 (#14): 小说角色卡 + AI 续写. Cards are stored
/// locally per book (storageKey), generated through the
/// user's own AI endpoint (B303 self-filled pattern) or
/// edited by hand. Continuations likewise: generated only
/// when an endpoint is configured, saved into a local
/// 续写本. Nothing is faked when unconfigured.

class NovelCharacterCard {
  const NovelCharacterCard({
    required this.name,
    this.role = '',
    this.description = '',
  });

  final String name;
  final String role;
  final String description;

  Map<String, dynamic> toJson() => {
    'name': name,
    'role': role,
    'description': description,
  };

  static NovelCharacterCard? fromJson(dynamic json) {
    if (json is! Map) return null;
    final name = json['name']?.toString().trim() ?? '';
    if (name.isEmpty) return null;
    return NovelCharacterCard(
      name: name,
      role: json['role']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
    );
  }
}

class NovelContinuation {
  const NovelContinuation({
    required this.id,
    required this.bookKey,
    required this.bookTitle,
    required this.sourceText,
    required this.text,
    required this.createdAtMs,
  });

  final String id;
  final String bookKey;
  final String bookTitle;

  /// The paragraph the continuation grows from.
  final String sourceText;
  final String text;
  final int createdAtMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'bookKey': bookKey,
    'bookTitle': bookTitle,
    'sourceText': sourceText,
    'text': text,
    'createdAtMs': createdAtMs,
  };

  static NovelContinuation? fromJson(dynamic json) {
    if (json is! Map) return null;
    final text = json['text']?.toString() ?? '';
    if (text.isEmpty) return null;
    return NovelContinuation(
      id: json['id']?.toString() ?? '',
      bookKey: json['bookKey']?.toString() ?? '',
      bookTitle: json['bookTitle']?.toString() ?? '',
      sourceText: json['sourceText']?.toString() ?? '',
      text: text,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Encodes the whole card store: bookKey → cards. Pure.
String encodeCharacterCards(Map<String, List<NovelCharacterCard>> store) {
  return jsonEncode({
    for (final entry in store.entries)
      entry.key: [for (final card in entry.value) card.toJson()],
  });
}

/// Decodes the card store; corrupt input → empty. Pure.
Map<String, List<NovelCharacterCard>> decodeCharacterCards(String raw) {
  if (raw.trim().isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    return {
      for (final entry in decoded.entries)
        entry.key.toString(): [
          if (entry.value is List)
            for (final item in entry.value as List)
              if (NovelCharacterCard.fromJson(item) case final card?) card,
        ],
    };
  } catch (_) {
    return {};
  }
}

String encodeContinuations(List<NovelContinuation> items) =>
    jsonEncode([for (final item in items) item.toJson()]);

List<NovelContinuation> decodeContinuations(String raw) {
  if (raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final item in decoded)
        if (NovelContinuation.fromJson(item) case final entry?) entry,
    ];
  } catch (_) {
    return const [];
  }
}

/// Parses AI-returned character cards: a JSON array of
/// {name, role, description}, tolerating code fences and
/// surrounding prose. Pure.
List<NovelCharacterCard> parseAiCharacterCards(String text) {
  final start = text.indexOf('[');
  final end = text.lastIndexOf(']');
  if (start < 0 || end <= start) return const [];
  try {
    final decoded = jsonDecode(text.substring(start, end + 1));
    if (decoded is! List) return const [];
    return [
      for (final item in decoded)
        if (NovelCharacterCard.fromJson(item) case final card?) card,
    ].take(12).toList();
  } catch (_) {
    return const [];
  }
}

String buildCharacterCardPrompt({
  required String title,
  required String intro,
}) {
  return '请从小说《$title》的简介中提取主要角色，做成角色卡。'
      '只输出 JSON 数组，每项 {"name":"姓名","role":"身份/定位",'
      '"description":"一句话介绍"}，最多 8 个，不要编造简介里没有的角色。\n'
      '简介：$intro';
}

String buildContinuationPrompt({
  required String title,
  required String paragraph,
}) {
  return '请续写小说《$title》的下面这段文字，保持原有文风与人称，'
      '续写 300-500 字，不要加标题或解释。\n原文：\n$paragraph';
}

abstract final class NovelCharacterCardStore {
  static Map<String, List<NovelCharacterCard>> _load() => decodeCharacterCards(
    readSettingOrDefault(SettingsKeys.novelCharacterCardsJson),
  );

  static List<NovelCharacterCard> cardsFor(String bookKey) =>
      _load()[bookKey] ?? const [];

  static Future<void> saveCards(
    String bookKey,
    List<NovelCharacterCard> cards,
  ) async {
    final store = _load();
    if (cards.isEmpty) {
      store.remove(bookKey);
    } else {
      store[bookKey] = cards;
    }
    await GStorage.putSetting(
      SettingsKeys.novelCharacterCardsJson,
      encodeCharacterCards(store),
    );
  }

  /// AI generation; null when unconfigured or the reply
  /// carries no usable cards.
  static Future<List<NovelCharacterCard>?> generate({
    required String title,
    required String intro,
  }) async {
    final text = await AiTextClient.generateText(
      buildCharacterCardPrompt(title: title, intro: intro),
    );
    if (text == null) return null;
    final cards = parseAiCharacterCards(text);
    return cards.isEmpty ? null : cards;
  }
}

abstract final class NovelContinuationStore {
  static List<NovelContinuation> load() => decodeContinuations(
    readSettingOrDefault(SettingsKeys.novelContinuationsJson),
  );

  static List<NovelContinuation> forBook(String bookKey) => [
    for (final item in load())
      if (item.bookKey == bookKey) item,
  ];

  static Future<void> add(NovelContinuation item) async {
    final items = [item, ...load()];
    await GStorage.putSetting(
      SettingsKeys.novelContinuationsJson,
      encodeContinuations(items.take(100).toList()),
    );
  }

  static Future<void> remove(String id) async {
    await GStorage.putSetting(
      SettingsKeys.novelContinuationsJson,
      encodeContinuations([
        for (final item in load())
          if (item.id != id) item,
      ]),
    );
  }

  /// AI continuation; null when unconfigured/failed.
  static Future<String?> generate({
    required String title,
    required String paragraph,
  }) {
    return AiTextClient.generateText(
      buildContinuationPrompt(title: title, paragraph: paragraph),
    );
  }
}
