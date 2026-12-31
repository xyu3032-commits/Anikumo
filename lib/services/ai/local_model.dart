import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B399-A: user-supplied on-device model files.
///
/// The app ships no model file and no model source: the
/// user pastes a direct file URL, the file is downloaded
/// into app support storage and managed here. Inference
/// lives behind [LocalInferenceEngine] (see
/// local_inference_engine.dart); no engine plugin is
/// bundled yet, so a downloaded model cannot run yet —
/// the UI says so instead of faking replies.
enum LocalModelStatus { notDownloaded, failed, ready }

class LocalModel {
  const LocalModel({
    required this.id,
    required this.name,
    required this.url,
    required this.fileName,
    this.expectedSha256 = '',
    this.sizeBytes = 0,
    this.status = LocalModelStatus.notDownloaded,
    this.errorDetail = '',
    this.addedAtMs = 0,
  });

  final String id;
  final String name;
  final String url;
  final String fileName;

  /// Optional user-supplied SHA-256 (lowercase hex).
  final String expectedSha256;

  /// Verified byte size once [status] is ready.
  final int sizeBytes;
  final LocalModelStatus status;

  /// Raw failure detail (HTTP status / socket text),
  /// shown after the localized failure label.
  final String errorDetail;
  final int addedAtMs;

  bool get isReady => status == LocalModelStatus.ready;

  LocalModel copyWith({
    int? sizeBytes,
    LocalModelStatus? status,
    String? errorDetail,
  }) {
    return LocalModel(
      id: id,
      name: name,
      url: url,
      fileName: fileName,
      expectedSha256: expectedSha256,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      status: status ?? this.status,
      errorDetail: errorDetail ?? this.errorDetail,
      addedAtMs: addedAtMs,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'fileName': fileName,
    'sha256': expectedSha256,
    'sizeBytes': sizeBytes,
    'status': status.name,
    'errorDetail': errorDetail,
    'addedAtMs': addedAtMs,
  };

  static LocalModel? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], name = raw['name'], url = raw['url'];
    final fileName = raw['fileName'];
    if (id is! String || name is! String || url is! String) {
      return null;
    }
    if (fileName is! String || fileName.isEmpty) return null;
    return LocalModel(
      id: id,
      name: name,
      url: url,
      fileName: fileName,
      expectedSha256: raw['sha256'] is String ? raw['sha256'] as String : '',
      sizeBytes: raw['sizeBytes'] is int ? raw['sizeBytes'] as int : 0,
      status: LocalModelStatus.values.firstWhere(
        (s) => s.name == raw['status'],
        orElse: () => LocalModelStatus.notDownloaded,
      ),
      errorDetail: raw['errorDetail'] is String
          ? raw['errorDetail'] as String
          : '',
      addedAtMs: raw['addedAtMs'] is int ? raw['addedAtMs'] as int : 0,
    );
  }
}

/// Returns a Chinese source-string error key, or null when
/// [raw] is an acceptable model file URL. Credentialed
/// URLs (user:pass@host) are refused so secrets never get
/// persisted in settings or shown in the list.
String? validateLocalModelUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty) {
    return '模型地址无效';
  }
  if (uri.userInfo.isNotEmpty) return '模型地址不能带账号或密码';
  return null;
}

/// Returns a Chinese source-string error key, or null when
/// [raw] is empty (optional) or 64 hex chars.
String? validateLocalModelSha256(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
    return 'SHA256 需为 64 位十六进制';
  }
  return null;
}

abstract final class LocalModelStore {
  static bool get guestBlocked => PrivacyGate.guestMode;

  static List<LocalModel> load() {
    try {
      final raw = GStorage.getSetting(SettingsKeys.localModelsJson);
      if (raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final item in decoded) ?LocalModel.fromJson(item)];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveAll(List<LocalModel> models) async {
    await GStorage.putSetting(
      SettingsKeys.localModelsJson,
      jsonEncode([for (final m in models) m.toJson()]),
    );
  }

  static String get currentId {
    try {
      return GStorage.getSetting(SettingsKeys.localModelCurrentId);
    } catch (_) {
      return '';
    }
  }

  static Future<void> setCurrent(String id) async {
    if (guestBlocked) return;
    await GStorage.putSetting(SettingsKeys.localModelCurrentId, id);
  }

  static LocalModel create({
    required String name,
    required String url,
    required String expectedSha256,
  }) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final digest = sha256.convert(utf8.encode('$url|$name|$nowMs'));
    final id = digest.toString().substring(0, 16);
    var base = Uri.parse(url.trim()).pathSegments.lastOrNull ?? '';
    base = base.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (base.isEmpty || base == '.' || base == '..') base = 'model.bin';
    return LocalModel(
      id: id,
      name: name.trim(),
      url: url.trim(),
      fileName: '${id}_$base',
      expectedSha256: expectedSha256.trim().toLowerCase(),
      addedAtMs: nowMs,
    );
  }

  static Future<Directory> modelsDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/local_models');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<File> fileFor(LocalModel model) async =>
      File('${(await modelsDir()).path}/${model.fileName}');

  static Future<File> partFileFor(LocalModel model) async =>
      File('${(await modelsDir()).path}/${model.fileName}.part');

  /// Bytes on disk for [models], finished + partial files.
  static Future<int> totalBytesOnDisk(List<LocalModel> models) async {
    var total = 0;
    for (final model in models) {
      for (final file in [await fileFor(model), await partFileFor(model)]) {
        if (await file.exists()) total += await file.length();
      }
    }
    return total;
  }

  static Future<int> partialBytes(LocalModel model) async {
    final part = await partFileFor(model);
    return await part.exists() ? part.length() : 0;
  }

  static Future<void> deleteFiles(LocalModel model) async {
    for (final file in [await fileFor(model), await partFileFor(model)]) {
      if (await file.exists()) await file.delete();
    }
  }
}
