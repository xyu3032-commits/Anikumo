import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 358 (#39): spoiler text guard — the text lane
/// next to the B313 episode mask. Comments, danmaku
/// text and synopses that look like they give away
/// plot are masked behind a tap-to-reveal cover.
///
/// Rule lane first (keyword tiers by strength), with
/// an optional AI verdict the user can ask for on a
/// masked item. Off by default; the guard never edits
/// or deletes the underlying text, it only covers it.
abstract final class SpoilerTextGuard {
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.spoilerTextGuardEnabled);

  /// 0 轻 / 1 标准 / 2 严格.
  static int get strength =>
      readSettingOrDefault(SettingsKeys.spoilerTextStrength).clamp(0, 2);

  static bool get useAi => readSettingOrDefault(SettingsKeys.spoilerTextUseAi);

  static bool shouldMask(String text) =>
      enabled && looksLikeSpoiler(text, strength: strength);
}

/// Strong give-away words: mask at every strength.
const _strongWords = [
  '剧透',
  '真凶',
  '凶手是',
  '结局是',
  '最后死了',
  '死了',
  '死亡',
  '牺牲了',
  '黑化',
  '反转',
  '身份是',
  '其实是',
  '卧底是',
  'spoiler',
  'dies',
  'the killer',
  'ending is',
  'plot twist',
  'ネタバレ',
  '犯人は',
  '死ぬ',
  '結末は',
];

/// Softer plot words: mask from 标准 up.
const _softWords = [
  '结局',
  '最后',
  '最终',
  '真相',
  '秘密',
  '背叛',
  '复活',
  '结婚了',
  '分手了',
  '退场',
  '领便当',
  '刀了',
  '哭死',
  'finale',
  'truth is',
  'betray',
  'revives',
  '最終回',
  '真実',
  '裏切り',
];

final _episodeMention = RegExp(
  r'第\s*\d+\s*[集话話]|ep\.?\s*\d+|episode\s*\d+',
  caseSensitive: false,
);

/// Pure verdict. [strength] 0 checks strong words
/// only, 1 adds soft words, 2 also masks any text
/// that mentions a specific episode number (the
/// classic "第 12 集……" give-away shape). Empty and
/// very short texts never mask.
bool looksLikeSpoiler(String text, {required int strength}) {
  final body = text.trim().toLowerCase();
  if (body.length < 4) return false;
  for (final word in _strongWords) {
    if (body.contains(word)) return true;
  }
  if (strength >= 1) {
    for (final word in _softWords) {
      if (body.contains(word)) return true;
    }
  }
  if (strength >= 2 && _episodeMention.hasMatch(body)) return true;
  return false;
}

/// Prompt for the optional AI verdict lane. The model
/// must answer with exactly SPOILER or SAFE.
String spoilerAiPrompt(String text) =>
    '判断下面这段动漫评论/弹幕/简介是否包含会剧透未看观众的剧情信息'
    '（人物死亡、结局、真凶、重大反转等）。只回答一个词：'
    '是剧透回答 SPOILER，不是回答 SAFE。\n\n$text';

/// Parses the AI verdict; null when the reply carries
/// neither token (caller keeps the rule verdict).
bool? parseSpoilerAiVerdict(String reply) {
  final body = reply.toUpperCase();
  final spoilerAt = body.indexOf('SPOILER');
  final safeAt = body.indexOf('SAFE');
  if (spoilerAt < 0 && safeAt < 0) return null;
  if (safeAt < 0) return true;
  if (spoilerAt < 0) return false;
  return spoilerAt < safeAt;
}
