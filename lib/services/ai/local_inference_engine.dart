import 'package:anikumo/services/ai/local_model.dart';

/// B399-A: on-device inference seam.
///
/// Engine status (checked against pubspec.yaml): the app
/// bundles ML Kit translation / OCR only — there is no
/// llama.cpp/GGUF, ONNX Runtime or TFLite engine plugin,
/// and this batch must not change pubspec. So the current
/// engine is [UnavailableLocalInferenceEngine]: models can
/// be downloaded and managed, but generation honestly
/// reports unavailable instead of returning a cloud reply
/// dressed up as local output. Bundling a real engine
/// later only means swapping [LocalInferenceEngines.current]
/// for an implementation of this interface.
abstract interface class LocalInferenceEngine {
  /// True only when a real engine plugin is bundled and
  /// can load [LocalModel] files on this platform.
  bool get isAvailable;

  /// Display name of the bundled engine ('' when none).
  String get engineName;

  /// Model file extensions this engine can load,
  /// lowercase without the dot (e.g. 'gguf').
  Set<String> get supportedExtensions;

  /// Generates a reply from [model] entirely on-device.
  /// Throws [LocalInferenceUnavailableException] when no
  /// engine is bundled — never falls back to the network.
  Future<String> generate({required LocalModel model, required String prompt});
}

class LocalInferenceUnavailableException implements Exception {
  const LocalInferenceUnavailableException();

  @override
  String toString() => 'Local inference engine is not bundled';
}

class UnavailableLocalInferenceEngine implements LocalInferenceEngine {
  const UnavailableLocalInferenceEngine();

  @override
  bool get isAvailable => false;

  @override
  String get engineName => '';

  @override
  Set<String> get supportedExtensions => const {};

  @override
  Future<String> generate({
    required LocalModel model,
    required String prompt,
  }) async {
    throw const LocalInferenceUnavailableException();
  }
}

abstract final class LocalInferenceEngines {
  /// Swap point for a future bundled engine plugin.
  static const LocalInferenceEngine current = UnavailableLocalInferenceEngine();
}

/// Lowercase extension of a model file name ('' if none),
/// for display and future engine matching.
String localModelExtension(LocalModel model) {
  final name = model.fileName;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}
