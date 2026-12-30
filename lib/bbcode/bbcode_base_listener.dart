import 'package:flutter/material.dart';
import 'package:antlr4/antlr4.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/bbcode/bbcode_elements.dart';

import 'generated/BBCodeListener.dart';
import 'generated/BBCodeParser.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// B379 （高2): tag start positions used to live in one
/// process-global [bbCodeTag], so (a) nested same-name
/// tags overwrote each other, (b) an exception mid-walk
/// left stale indices that the NEXT comment inherited,
/// and (c) empty/mismatched tags dereferenced null or
/// out-of-range indices (`[url][/url]`, `[size]…` without
/// an attribute, `[color=#zzz]…`). Positions now live on
/// this listener instance as a per-tag stack, and every
/// exit validates its index and attribute before use.
class BBCodeBaseListener implements BBCodeListener {
  final List<dynamic> bbcode = [];

  /// Start index stack per normalized (lowercase) tag.
  final Map<String, List<int>> _open = {};

  static const _known = {
    'url',
    'user',
    'quote',
    'b',
    'i',
    's',
    'u',
    'photo',
    'img',
    'mask',
    'size',
    'color',
  };

  String? _tagName(TagContext ctx) => ctx.tagName?.text?.toLowerCase();

  void _enterTag(TagContext ctx) {
    final tagName = _tagName(ctx);
    if (tagName == null || !_known.contains(tagName)) {
      AnikumoLogger().e(
          'BBCode: unrecognized Tag: ${ctx.text}, please submit an issue with logs, bangumi, and episode information');
      return;
    }
    (_open[tagName] ??= []).add(bbcode.length);
  }

  /// Pops the matching start index; null when the exit has
  /// no enter (mismatched markup) — the tag is then a no-op.
  int? _popStart(String tagName) {
    final stack = _open[tagName];
    if (stack == null || stack.isEmpty) return null;
    final start = stack.removeLast();
    if (stack.isEmpty) _open.remove(tagName);
    return start;
  }

  /// Applies [apply] to every BBCodeText in [start, end).
  void _applyRange(int? start, void Function(BBCodeText) apply) {
    if (start == null) return;
    final from = start.clamp(0, bbcode.length);
    for (int i = from; i < bbcode.length; i++) {
      final node = bbcode[i];
      if (node is BBCodeText) apply(node);
    }
  }

  BBCodeText? _textAt(int? index) {
    if (index == null || index < 0 || index >= bbcode.length) return null;
    final node = bbcode[index];
    return node is BBCodeText ? node : null;
  }

  /// Validates a color attribute: `#rgb`, `#rrggbb`,
  /// `#aarrggbb` hex, or a plain color name. Anything else
  /// (e.g. `#gggggg`, `red;evil`) is dropped, not parsed.
  static String? sanitizeColor(String? raw) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('#')) {
      final hex = value.substring(1);
      final ok = (hex.length == 3 || hex.length == 6 || hex.length == 8) &&
          RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex);
      return ok ? value : null;
    }
    return RegExp(r'^[a-zA-Z]+$').hasMatch(value) ? value : null;
  }

  /// `[size=…]`: missing/non-numeric attribute keeps the
  /// default size; absurd values are clamped so a comment
  /// cannot blow up (or zero out) the layout.
  static int? sanitizeSize(String? raw) {
    final parsed = int.tryParse(raw?.trim() ?? '');
    if (parsed == null) return null;
    return parsed.clamp(8, 72);
  }

  void _exitTag(TagContext ctx) {
    final tagName = _tagName(ctx);
    if (tagName == null || !_known.contains(tagName)) {
      AnikumoLogger().e(
          'BBCode: unrecognized Tag: ${ctx.text}, please submit an issue with logs, bangumi, and episode information');
      return;
    }
    final start = _popStart(tagName);
    switch (tagName) {
      case 'url':
        // Empty [url][/url]: start == bbcode.length, no
        // text node to attach the link to — no-op.
        final node = _textAt(start);
        if (node != null) {
          final attr = ctx.attr?.text?.trim();
          node.link = (attr != null && attr.isNotEmpty) ? attr : node.text;
        }
        break;
      case 'user':
        final node = _textAt(start);
        final attr = ctx.attr?.text?.trim();
        if (node != null && attr != null && attr.isNotEmpty) {
          node.link = 'https://bangumi.tv/user/$attr';
          if (!node.text.startsWith('@')) node.text = '@${node.text}';
        }
        break;
      case 'quote':
        _applyRange(start, (node) => node.quoted = true);
        if (start != null) {
          bbcode.add(const Icon(AnikumoIcons.format_quote));
        }
        break;
      case 'b':
        _applyRange(start, (node) => node.bold = true);
        break;
      case 'i':
        _applyRange(start, (node) => node.italic = true);
        break;
      case 's':
        _applyRange(start, (node) => node.strikeThrough = true);
        break;
      case 'u':
        _applyRange(start, (node) => node.underline = true);
        break;
      case 'photo':
      case 'img':
        final node = _textAt(start);
        if (node != null && start != null) {
          bbcode[start] = BBCodeImg(imageUrl: node.text.trim());
        }
        break;
      case 'mask':
        _applyRange(start, (node) => node.masked = true);
        break;
      case 'size':
        final size = sanitizeSize(ctx.attr?.text);
        if (size != null) _applyRange(start, (node) => node.size = size);
        break;
      case 'color':
        final color = sanitizeColor(ctx.attr?.text);
        if (color != null) _applyRange(start, (node) => node.color = color);
        break;
    }
  }

  @override
  void enterDocument(DocumentContext ctx) {}

  @override
  void exitDocument(DocumentContext ctx) {
    // Unclosed tags leave stack entries behind; they die
    // with this instance, but clear anyway so a reused
    // listener can never inherit stale indices.
    _open.clear();
  }

  @override
  void enterElement(ElementContext ctx) {}

  @override
  void exitElement(ElementContext ctx) {}

  @override
  void enterTag(TagContext ctx) {
    _enterTag(ctx);
  }

  @override
  void exitTag(TagContext ctx) {
    _exitTag(ctx);
  }

  @override
  void enterPlain(PlainContext ctx) {
    bbcode.add(BBCodeText(text: ctx.text));
  }

  @override
  void exitPlain(PlainContext ctx) {}

  @override
  void enterBgm(BgmContext ctx) {
    /// 处理 (bgm35) 类型的表情
    bbcode.add(BBCodeBgm(id: int.tryParse(ctx.id?.text ?? '') ?? 0));
  }

  @override
  void exitBgm(BgmContext ctx) {}

  @override
  void enterMusume(MusumeContext ctx) {
    /// 处理 (musume_07) 类型的表情
    bbcode.add(BBCodeMusume(id: int.tryParse(ctx.id?.text ?? '') ?? 0));
  }

  @override
  void exitMusume(MusumeContext ctx) {}

  @override
  void enterSticker(StickerContext ctx) {
    /// 处理 (=A=) 类型的表情
    /// ctx.start!.type 为 BBCode.tokens 内的 token 值
    bbcode.add(BBCodeSticker(id: (ctx.start?.type ?? 11) - 11));
  }

  @override
  void exitSticker(StickerContext ctx) {}

  @override
  void enterEveryRule(ParserRuleContext ctx) {}

  @override
  void exitEveryRule(ParserRuleContext ctx) {}

  @override
  void visitTerminal(TerminalNode node) {}

  @override
  void visitErrorNode(ErrorNode node) {}
}
