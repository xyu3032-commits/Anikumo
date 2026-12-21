import 'dart:async';

import 'package:speech_to_text/speech_to_text.dart';

import 'package:anikumo/services/logging/logger.dart';

/// Batch 284 (#18): voice search input.
///
/// Wraps the platform speech recognizer. Everything is
/// failure-silent: a device without a recognizer, without
/// permission or on an unsupported platform (desktop)
/// reports unavailable, and the search page simply never
/// shows the microphone button — no dead entry anywhere.

/// Picks the recognition locale from the recognizer's
/// locale ids: simplified Chinese first, then any other
/// Chinese variant, then whatever the recognizer lists
/// first. Pure, so the preference order is testable.
/// Batch 334 (#31): how recognition will run, so the
/// UI can disclose it instead of silently going online.
enum VoiceRecognitionMode {
  /// On-device recognition; speech never leaves the
  /// device.
  offline,

  /// Platform recognizer may send speech to a server
  /// (offline attempt failed or was not requested).
  online,

  /// No recognizer on this device/platform.
  unavailable,

  /// Recognizer exists but microphone permission was
  /// denied.
  permissionDenied,
}

/// Pure mode decision for the voice-control sheet.
VoiceRecognitionMode decideVoiceMode({
  required bool available,
  required bool hasPermission,
  required bool offlineFirst,
  bool offlineFailed = false,
}) {
  if (!available) return VoiceRecognitionMode.unavailable;
  if (!hasPermission) return VoiceRecognitionMode.permissionDenied;
  if (offlineFirst && !offlineFailed) return VoiceRecognitionMode.offline;
  return VoiceRecognitionMode.online;
}

String? pickVoiceLocale(List<String> localeIds) {
  if (localeIds.isEmpty) return null;
  String normalize(String id) => id.replaceAll('-', '_').toLowerCase();
  for (final id in localeIds) {
    final n = normalize(id);
    if (n == 'zh_cn' || n.startsWith('zh_hans')) return id;
  }
  for (final id in localeIds) {
    if (normalize(id).startsWith('zh')) return id;
  }
  return localeIds.first;
}

class VoiceSearchService {
  VoiceSearchService._();

  static final VoiceSearchService instance = VoiceSearchService._();

  final SpeechToText _speech = SpeechToText();
  bool? _available;
  String? _localeId;

  /// Fired when the recognizer stops on its own (silence
  /// timeout, error, or a finished utterance).
  void Function()? onListeningDone;

  /// Pending offline-attempt failure handler (B334):
  /// set while an on-device session has produced no
  /// result yet, so its error can fall back to online
  /// recognition exactly once.
  void Function()? _onRecognitionError;

  /// True when this device can take voice input right
  /// now. The answer is probed once and cached; any
  /// failure along the way means "unavailable".
  Future<bool> isAvailable() async {
    final cached = _available;
    if (cached != null) return cached;
    try {
      final ok = await _speech.initialize(
        onStatus: (status) {
          if (status == SpeechToText.doneStatus ||
              status == SpeechToText.notListeningStatus) {
            onListeningDone?.call();
          }
        },
        onError: (_) => _onRecognitionError?.call(),
      );
      if (!ok) return _available = false;
      try {
        final locales = await _speech.locales();
        _localeId = pickVoiceLocale([for (final l in locales) l.localeId]);
      } catch (_) {
        _localeId = null;
      }
      return _available = true;
    } catch (e) {
      AnikumoLogger().w('VoiceSearch: initialize failed', error: e);
      return _available = false;
    }
  }

  bool get isListening => _speech.isListening;

  /// Microphone permission state (B334), so the UI can
  /// tell "denied" apart from "no recognizer".
  Future<bool> hasPermission() async {
    try {
      return await _speech.hasPermission;
    } catch (_) {
      return false;
    }
  }

  /// Current recognition mode for disclosure (B334).
  Future<VoiceRecognitionMode> probeMode({required bool offlineFirst}) async {
    final available = await isAvailable();
    return decideVoiceMode(
      available: available,
      hasPermission: available && await hasPermission(),
      offlineFirst: offlineFirst,
    );
  }

  /// Starts a dictation session; [onResult] receives the
  /// live transcript and whether it is final.
  ///
  /// B334: with [preferOffline] the session first tries
  /// on-device recognition; if that errors before any
  /// result, it retries once online and reports the
  /// switch through [onMode] so the UI discloses it.
  Future<void> startListening({
    required void Function(String words, bool isFinal) onResult,
    bool preferOffline = false,
    void Function(VoiceRecognitionMode mode)? onMode,
  }) async {
    if (!await isAvailable()) {
      onMode?.call(VoiceRecognitionMode.unavailable);
      return;
    }
    if (!await hasPermission()) {
      onMode?.call(VoiceRecognitionMode.permissionDenied);
      return;
    }
    var gotResult = false;
    Future<void> attempt({required bool onDevice}) async {
      await _speech.listen(
        onResult: (result) {
          gotResult = true;
          _onRecognitionError = null;
          onResult(result.recognizedWords, result.finalResult);
        },
        listenOptions: SpeechListenOptions(
          partialResults: true,
          listenMode: ListenMode.dictation,
          localeId: _localeId,
          cancelOnError: true,
          onDevice: onDevice,
          pauseFor: const Duration(seconds: 3),
          listenFor: const Duration(seconds: 30),
        ),
      );
    }

    try {
      if (preferOffline) {
        onMode?.call(VoiceRecognitionMode.offline);
        _onRecognitionError = () {
          _onRecognitionError = null;
          if (gotResult) return;
          onMode?.call(VoiceRecognitionMode.online);
          unawaited(
            attempt(onDevice: false).catchError((Object e) {
              AnikumoLogger().w('VoiceSearch: online retry failed', error: e);
              onListeningDone?.call();
            }),
          );
        };
        await attempt(onDevice: true);
      } else {
        onMode?.call(VoiceRecognitionMode.online);
        await attempt(onDevice: false);
      }
    } catch (e) {
      AnikumoLogger().w('VoiceSearch: listen failed', error: e);
      _onRecognitionError = null;
      onListeningDone?.call();
    }
  }

  Future<void> stopListening() async {
    try {
      await _speech.stop();
    } catch (_) {}
  }

  Future<void> cancelListening() async {
    try {
      await _speech.cancel();
    } catch (_) {}
  }
}
