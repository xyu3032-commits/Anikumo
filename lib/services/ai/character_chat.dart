import 'package:dio/dio.dart';

import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// B362 (#56): AI character chat — talk with a character
/// in their voice. Evidence is only what the character
/// page already shows (name, relation, infobox fields,
/// summary, voice actors). The prompt hard-rules: stay
/// in character from that evidence, and anything beyond
/// it is演绎 (roleplay invention) that must be flagged
/// as such, never presented as canon. With no evidence
/// at all the AI is never called.

class CharacterChatInput {
  const CharacterChatInput({
    required this.name,
    this.relation = '',
    this.summary = '',
    this.infoFields = const [],
    this.actors = const [],
    this.history = const [],
    required this.message,
  });

  final String name;
  final String relation;
  final String summary;

  /// "key：value" lines from the character infobox.
  final List<String> infoFields;
  final List<String> actors;

  /// Recent turns as "用户：…" / "角色：…" lines.
  final List<String> history;
  final String message;
}

class CharacterChatResult {
  const CharacterChatResult({
    required this.text,
    required this.aiGenerated,
    this.insufficient = false,
    this.degradedFromAi = false,
  });

  final String text;
  final bool aiGenerated;
  final bool insufficient;
  final bool degradedFromAi;
}

bool hasCharacterChatEvidence(CharacterChatInput input) =>
    input.summary.trim().isNotEmpty ||
    input.infoFields.any((f) => f.trim().isNotEmpty) ||
    input.relation.trim().isNotEmpty;

const String kCharacterChatInstructions =
    '你在 Anikumo 里扮演一位动画角色和用户聊天。只能依据用户提供的角色资料塑造口吻、'
    '性格和已知设定；资料里没有的剧情、关系、能力一律不要当成原作事实陈述。'
    '如果对话需要超出资料的内容，可以演绎，但必须在那句前面标明「（演绎）」，'
    '让用户分得清哪些是设定、哪些是即兴。不要剧透资料之外的后续剧情。'
    '输出纯文本，用中文，第一人称，200 字以内，不要标题，不要 Markdown。';

/// Prompt from evidence + history + message; '' when
/// there is no evidence or no message. Pure.
String buildCharacterChatPrompt(CharacterChatInput input) {
  if (!hasCharacterChatEvidence(input)) return '';
  if (input.message.trim().isEmpty) return '';
  final lines = <String>[
    '请扮演角色「${input.name.trim()}」和我聊天。',
    '只依据下面列出的资料；超出资料的内容必须标明「（演绎）」。',
  ];
  if (input.relation.trim().isNotEmpty) {
    lines.add('【与作品的关系】${input.relation.trim()}');
  }
  for (final field in input.infoFields.take(12)) {
    if (field.trim().isNotEmpty) lines.add('【资料】${field.trim()}');
  }
  if (input.actors.isNotEmpty) {
    lines.add('【声优】${input.actors.join('、')}');
  }
  if (input.summary.trim().isNotEmpty) {
    lines.add('【角色简介】${input.summary.trim()}');
  }
  for (final turn in input.history.take(12)) {
    if (turn.trim().isNotEmpty) lines.add(turn.trim());
  }
  lines.add('用户：${input.message.trim()}');
  lines.add('角色：');
  return lines.join('\n');
}

String buildLocalCharacterChat(CharacterChatInput input) {
  if (!hasCharacterChatEvidence(input)) {
    return S.t('这位角色暂无资料，依据不足，无法扮演（不编造设定）。');
  }
  final buffer = StringBuffer()
    ..writeln(input.name.trim())
    ..writeln()
    ..write(S.t('AI 通道暂时不可用，下面是这位角色的已知资料：'));
  if (input.relation.trim().isNotEmpty) {
    buffer
      ..writeln()
      ..write(input.relation.trim());
  }
  if (input.summary.trim().isNotEmpty) {
    buffer
      ..writeln()
      ..write(input.summary.trim());
  }
  return buffer.toString().trim();
}

abstract final class CharacterChatService {
  static Future<CharacterChatResult> ask(
    CharacterChatInput input, {
    void Function(String preview)? onPreview,
    CancelToken? cancelToken,
  }) async {
    if (!hasCharacterChatEvidence(input)) {
      return CharacterChatResult(
        text: buildLocalCharacterChat(input),
        aiGenerated: false,
        insufficient: true,
      );
    }
    if (AiAssistantService.configured) {
      try {
        final text = await AiAssistantService.generateText(
          buildCharacterChatPrompt(input),
          instructions: kCharacterChatInstructions,
          onPreview: onPreview,
          cancelToken: cancelToken,
        );
        if (text.trim().isNotEmpty) {
          return CharacterChatResult(text: text.trim(), aiGenerated: true);
        }
      } on AiAssistantException catch (e) {
        if (e.kind == AiAssistantErrorKind.cancelled) rethrow;
      } catch (_) {}
    }
    return CharacterChatResult(
      text: buildLocalCharacterChat(input),
      aiGenerated: false,
      degradedFromAi: true,
    );
  }
}
