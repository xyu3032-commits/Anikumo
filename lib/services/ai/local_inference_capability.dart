import 'package:anikumo/services/ai/local_inference_engine.dart';
import 'package:anikumo/services/ai/local_model.dart';

/// B404: local-AI engine wiring assessment, landed as code
/// so the UI and the header-adapt path report the same
/// truth instead of each guessing.
///
/// Checked against pubspec (1.6.0): bundled on-device ML is
/// ML Kit translation + text recognition only. Neither can
/// run a user-downloaded LLM file (GGUF/ONNX/TFLite), and
/// no llama.cpp/ONNX Runtime/TFLite plugin is bundled, so
/// there is nothing honest to wire generate() to today.
/// `ffi` is present but ships no native inference library;
/// loading an arbitrary user-supplied .so would be a code
/// execution hole, not a feature. Wiring a real engine =
/// add ONE plugin dependency + implement
/// [LocalInferenceEngine] + swap
/// [LocalInferenceEngines.current]; model download/manage
/// and every caller already go through that seam.
enum LocalInferenceBlocker {
  /// Engine bundled and model loadable.
  none,

  /// No inference engine plugin in this build.
  engineNotBundled,

  /// Engine exists but cannot load this file extension.
  unsupportedFormat,

  /// No model selected/downloaded yet.
  noModel,
}

LocalInferenceBlocker assessLocalInference({
  LocalInferenceEngine engine = LocalInferenceEngines.current,
  LocalModel? model,
}) {
  if (!engine.isAvailable) {
    return LocalInferenceBlocker.engineNotBundled;
  }
  if (model == null) return LocalInferenceBlocker.noModel;
  if (!engine.supportedExtensions.contains(localModelExtension(model))) {
    return LocalInferenceBlocker.unsupportedFormat;
  }
  return LocalInferenceBlocker.none;
}

/// Chinese source string for the blocker (S.t key), or
/// null when inference can run.
String? localInferenceBlockerText(LocalInferenceBlocker blocker) =>
    switch (blocker) {
      LocalInferenceBlocker.none => null,
      LocalInferenceBlocker.engineNotBundled => '推理引擎未内置',
      LocalInferenceBlocker.unsupportedFormat => '当前引擎不支持这个模型格式',
      LocalInferenceBlocker.noModel => '还没有下载本地模型',
    };
