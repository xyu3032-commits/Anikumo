import 'dart:convert';

import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/services/storage/settings_keys.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_translator.dart';

/// B310 #5 realtime danmaku translation. On-device ML Kit
/// (B278 channel), hash cache, per-batch rate cap so a dense
/// episode never stalls playback; failures keep the original.
typedef DanmakuTranslateFn = Future<String> Function(
    String text, String source, String target);

class DanmakuTranslator {
  DanmakuTranslator({DanmakuTranslateFn? translate, this.maxPerBatch = 60}) {
    _translate = translate ?? _mlKit;
  }

  late final DanmakuTranslateFn _translate;
  final int maxPerBatch;
  final Map<String, String> _cache = {};
  final Map<String, OnDeviceTranslator> _engines = {};
  final Set<String> _modelsReady = {};

  static String cacheKey(String text, String target) =>
      '$target:${base64Url.encode(utf8.encode(text))}';

  Future<String> _mlKit(String text, String source, String target) async {
    final src = mlKitLanguageFor(source);
    final dst = mlKitLanguageFor(target);
    if (src == null || dst == null) throw UnsupportedError('lang');
    final id = '${src.bcpCode}>${dst.bcpCode}';
    if (!_modelsReady.contains(id)) {
      final mgr = OnDeviceTranslatorModelManager();
      for (final code in [src.bcpCode, dst.bcpCode]) {
        if (!await mgr.isModelDownloaded(code)) {
          await mgr.downloadModel(code);
        }
      }
      _modelsReady.add(id);
    }
    final engine = _engines.putIfAbsent(
        id,
        () => OnDeviceTranslator(
            sourceLanguage: src, targetLanguage: dst));
    return engine.translateText(text);
  }

  /// Detect a rough source language from script; same-script
  /// as target returns null (no translation needed).
  static String? detectSource(String text, String target) {
    final hasKana = RegExp(r'[\u3040-\u30ff]').hasMatch(text);
    final hasHangul = RegExp(r'[\uac00-\ud7a3]').hasMatch(text);
    final hasHan = RegExp(r'[\u4e00-\u9fff]').hasMatch(text);
    final hasLatin = RegExp(r'[A-Za-z]{2,}').hasMatch(text);
    final src = hasKana
        ? 'ja'
        : hasHangul
            ? 'ko'
            : hasHan
                ? 'zh'
                : hasLatin
                    ? 'en'
                    : null;
    return (src == null || src == target) ? null : src;
  }

  /// Translate [entries] in place. Only the first
  /// [maxPerBatch] uncached, translatable entries are sent;
  /// the rest keep their original text this round.
  Future<int> translateEntries(List<DanmakuEntry> entries,
      {required String target, bool dual = false}) async {
    var sent = 0;
    var changed = 0;
    for (final e in entries) {
      final original = e.message;
      final key = cacheKey(original, target);
      var translated = _cache[key];
      if (translated == null) {
        final src = detectSource(original, target);
        if (src == null) continue;
        if (sent >= maxPerBatch) continue;
        sent++;
        try {
          translated = await _translate(original, src, target);
        } catch (_) {
          continue; // keep original, never drop danmaku
        }
        if (translated.trim().isEmpty || translated == original) continue;
        _cache[key] = translated;
      }
      e.message = dual ? '$original\n$translated' : translated;
      changed++;
    }
    return changed;
  }

  int get cacheSize => _cache.length;
}

bool get danmakuTranslateOn {
  try {
    return GStorage.getSetting(SettingsKeys.danmakuTranslateEnabled);
  } catch (_) {
    return false;
  }
}

/// Apply settings-driven translation to a freshly loaded
/// episode. No-op when disabled or unsupported platform.
Future<void> maybeTranslateDanmaku(List<DanmakuEntry> entries) async {
  if (!danmakuTranslateOn || !subtitleTranslationSupported) return;
  try {
    final target = GStorage.getSetting(SettingsKeys.danmakuTranslateTarget);
    final dual = GStorage.getSetting(SettingsKeys.danmakuTranslateDual);
    await DanmakuTranslator()
        .translateEntries(entries, target: target, dual: dual);
  } catch (_) {
    // originals stay
  }
}
