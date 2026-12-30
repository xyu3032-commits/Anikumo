import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'package:anikumo/services/backup/backup_crypto.dart';
import 'package:anikumo/services/backup/local_backup.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B374 (#34): backup to the user's own S3-compatible storage,
/// path-style + SigV4. Credentials are never logged or put in
/// error values — failures carry a kind and HTTP status only.
class S3Config {
  const S3Config({
    required this.endpoint, required this.bucket,
    this.region = 'us-east-1', required this.accessKey,
    required this.secretKey, this.prefix = 'anikumo/',
    this.allowInsecureHttp = false,
  });

  factory S3Config.fromSettings() => S3Config(
    endpoint: GStorage.getSetting(SettingsKeys.s3BackupEndpoint),
    bucket: GStorage.getSetting(SettingsKeys.s3BackupBucket),
    region: GStorage.getSetting(SettingsKeys.s3BackupRegion),
    accessKey: GStorage.getSetting(SettingsKeys.s3BackupAccessKey),
    secretKey: GStorage.getSetting(SettingsKeys.s3BackupSecretKey),
    prefix: GStorage.getSetting(SettingsKeys.s3BackupPrefix),
    allowInsecureHttp:
        GStorage.getSetting(SettingsKeys.s3BackupAllowHttp),
  );

  final String endpoint, bucket, region, accessKey, secretKey, prefix;

  /// B375 (#9): explicit opt-in for plain-HTTP endpoints.
  /// Default false: an http:// endpoint would send the
  /// signed request and the backup itself in cleartext.
  final bool allowInsecureHttp;

  bool get isInsecureHttp =>
      endpoint.trim().toLowerCase().startsWith('http://');

  /// Scheme is http/https and a host is present.
  bool get hasValidEndpoint {
    final uri = Uri.tryParse(normalizedEndpoint);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  bool get isConfigured =>
      endpoint.trim().isNotEmpty &&
      bucket.trim().isNotEmpty &&
      accessKey.trim().isNotEmpty &&
      secretKey.isNotEmpty;

  String get normalizedEndpoint {
    var value = endpoint.trim();
    if (!value.contains('://')) value = 'https://$value';
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  String get effectiveRegion =>
      region.trim().isEmpty ? 'us-east-1' : region.trim();
}

/// Prefix: no leading slash, trailing slash (empty stays empty).
String s3NormalizedPrefix(String prefix) {
  var value = prefix.trim().replaceFirst(RegExp(r'^/+'), '');
  if (value.isNotEmpty && !value.endsWith('/')) value = '$value/';
  return value;
}

/// Backup object key at [now]; zero-padded = chronological order.
/// B387 (#16): encrypted uploads carry `.zip.enc` so a
/// listing shows at a glance which objects are plain.
String s3ObjectKeyFor(String prefix, DateTime now, {bool encrypted = false}) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${s3NormalizedPrefix(prefix)}anikumo-backup-'
      '${now.year}${two(now.month)}${two(now.day)}'
      '-${two(now.hour)}${two(now.minute)}${two(now.second)}'
      '.zip${encrypted ? '.enc' : ''}';
}

/// All `<Key>` values in a ListBucketResult document.
List<String> parseS3ListKeys(String xml) {
  String unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
  return [
    for (final m in RegExp(r'<Key>(.*?)</Key>', dotAll: true).allMatches(xml))
      unescape(m.group(1)!.trim()),
  ];
}

/// B375 (#9): one ListObjectsV2 page: keys plus the
/// continuation state. Truncated listings MUST be
/// followed — keys sort ascending, so the newest backup
/// sits on the last page.
class S3ListPage {
  const S3ListPage({
    required this.keys,
    required this.isTruncated,
    required this.nextContinuationToken,
  });

  final List<String> keys;
  final bool isTruncated;
  final String? nextContinuationToken;
}

S3ListPage parseS3ListPage(String xml) {
  String? tag(String name) {
    final match = RegExp(
      '<$name>(.*?)</$name>',
      dotAll: true,
    ).firstMatch(xml);
    return match?.group(1)?.trim();
  }

  final token = tag('NextContinuationToken');
  return S3ListPage(
    keys: parseS3ListKeys(xml),
    isTruncated: tag('IsTruncated')?.toLowerCase() == 'true',
    nextContinuationToken:
        (token == null || token.isEmpty) ? null : token,
  );
}

/// B375 (#9): only this app's own backup objects count
/// as backups — `<prefix>anikumo-backup-YYYYMMDD-HHMMSS.zip`.
/// Any other .zip under the prefix (another tool's
/// file) is never offered as "the latest backup".
bool isS3BackupKey(String key, String prefix) {
  final normalized = s3NormalizedPrefix(prefix);
  if (!key.startsWith(normalized)) return false;
  final name = key.substring(normalized.length);
  return RegExp(r'^anikumo-backup-\d{8}-\d{6}\.zip(\.enc)?$')
      .hasMatch(name);
}

List<int> _hmac(List<int> key, String data) =>
    Hmac(sha256, key).convert(utf8.encode(data)).bytes;

/// SigV4 signing-key derivation, exposed for tests.
List<int> s3SigningKeyBytes({
  required String secretKey,
  required String dateStamp,
  required String region,
}) {
  var key = _hmac(utf8.encode('AWS4$secretKey'), dateStamp);
  key = _hmac(key, region);
  key = _hmac(key, 's3');
  return _hmac(key, 'aws4_request');
}

/// AWS-strict encoding: encodeComponent leaves [!*'()] raw.
String _awsEncode(String s) => Uri.encodeComponent(s).replaceAllMapped(
  RegExp(r"[!*'()]"),
  (m) => '%${m[0]!.codeUnitAt(0).toRadixString(16).toUpperCase()}',
);

String _encodePath(String path) => path.split('/').map(_awsEncode).join('/');

String _canonicalQuery(Map<String, String> query) {
  final keys = query.keys.toList()..sort();
  return [
    for (final k in keys)
      '${_awsEncode(k)}=${_awsEncode(query[k]!)}',
  ].join('&');
}

/// SigV4 headers for one path-style request (empty [objectKey]
/// is the bucket itself). Pure: fixed [nowUtc] => fixed signature.
Map<String, String> s3SignedHeaders({
  required S3Config config,
  required String method,
  required String objectKey,
  required String payloadHashHex,
  required DateTime nowUtc,
  Map<String, String> query = const {},
}) {
  final uri = Uri.parse(config.normalizedEndpoint);
  final host = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  String two(int v) => v.toString().padLeft(2, '0');
  final dateStamp = '${nowUtc.year}${two(nowUtc.month)}${two(nowUtc.day)}';
  final amzDate =
      '${dateStamp}T${two(nowUtc.hour)}${two(nowUtc.minute)}'
      '${two(nowUtc.second)}Z';
  final basePath = uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;
  final canonicalUri =
      '$basePath/${_awsEncode(config.bucket.trim())}'
      '${objectKey.isEmpty ? '' : '/${_encodePath(objectKey)}'}';
  const signedHeaders = 'host;x-amz-content-sha256;x-amz-date';
  final canonicalRequest = [
    method.toUpperCase(),
    canonicalUri,
    _canonicalQuery(query),
    'host:$host\nx-amz-content-sha256:$payloadHashHex\nx-amz-date:$amzDate\n',
    signedHeaders,
    payloadHashHex,
  ].join('\n');
  final scope = '$dateStamp/${config.effectiveRegion}/s3/aws4_request';
  final stringToSign = 'AWS4-HMAC-SHA256\n$amzDate\n$scope\n'
      '${sha256.convert(utf8.encode(canonicalRequest))}';
  final signingKey = s3SigningKeyBytes(
    secretKey: config.secretKey,
    dateStamp: dateStamp,
    region: config.effectiveRegion,
  );
  final signature =
      Hmac(sha256, signingKey).convert(utf8.encode(stringToSign)).toString();
  return {
    'host': host,
    'x-amz-date': amzDate,
    'x-amz-content-sha256': payloadHashHex,
    'Authorization':
        'AWS4-HMAC-SHA256 Credential=${config.accessKey.trim()}/$scope, '
        'SignedHeaders=$signedHeaders, Signature=$signature',
  };
}

enum S3Failure {
  notConfigured,
  httpStatus,
  network,
  insecureHttp,
  invalidEndpoint,

  /// B387 (#16): no cloud-backup password is set and
  /// the caller did not confirm a plaintext upload.
  plaintextNotConfirmed,
}

/// S3 outcome; failures say why via [failure]/[statusCode].
class S3Result<T> {
  const S3Result.ok(this.value) : failure = null, statusCode = null;
  const S3Result.fail(this.failure, {this.statusCode}) : value = null;

  final T? value;
  final S3Failure? failure;
  final int? statusCode;
  bool get ok => failure == null;
}

class S3BackupService {
  const S3BackupService({Dio? dio, S3Config? config})
    : _dio = dio,
      _config = config;

  final Dio? _dio;
  final S3Config? _config;
  S3Config get config => _config ?? S3Config.fromSettings();

  S3Result<T> _propagate<T>(S3Result<Object?> r) =>
      S3Result.fail(r.failure, statusCode: r.statusCode);

  Future<S3Result<void>> testConnection() async {
    final r = await _request<String>('GET', '',
        query: const {'list-type': '2', 'max-keys': '1'},
        responseType: ResponseType.plain);
    return r.ok ? const S3Result.ok(null) : _propagate(r);
  }

  /// B387 (#16): whether uploads are encrypted — the
  /// existing cloud-backup password (WebDAV lane) is
  /// reused, so one password covers both cloud lanes
  /// and the ordinary restore path decrypts either.
  bool get encryptionEnabled =>
      GStorage.getSetting(SettingsKeys.cloudBackupPassword).isNotEmpty;

  /// Uploads a fresh backup bundle; value is the object key.
  ///
  /// B387 (#16): with a cloud-backup password set the
  /// bundle is encrypted ([BackupCrypto.encryptBytes],
  /// `.zip.enc` key) before it leaves the device.
  /// Without one the upload is plaintext and refused
  /// unless the caller passed [allowPlaintext] after
  /// showing the user an explicit warning — S3 used to
  /// upload the full bundle unencrypted with no notice
  /// at all, unlike the WebDAV cloud lane.
  Future<S3Result<String>> uploadBackup({
    bool allowPlaintext = false,
  }) async {
    final cfg = config;
    if (!cfg.isConfigured) {
      return const S3Result.fail(S3Failure.notConfigured);
    }
    final password = GStorage.getSetting(SettingsKeys.cloudBackupPassword);
    if (password.isEmpty && !allowPlaintext) {
      return const S3Result.fail(S3Failure.plaintextNotConfirmed);
    }
    final List<int> bytes;
    try {
      final bundle = await LocalBackup.exportBundleBytes();
      bytes = password.isEmpty
          ? bundle
          : utf8.encode(BackupCrypto.encryptBytes(bundle, password));
    } catch (_) {
      return const S3Result.fail(S3Failure.network);
    }
    final key = s3ObjectKeyFor(
      cfg.prefix,
      DateTime.now(),
      encrypted: password.isNotEmpty,
    );
    final r = await _request<String>('PUT', key,
        data: Stream.fromIterable([bytes]),
        payloadHashHex: sha256.convert(bytes).toString(),
        contentLength: bytes.length,
        contentType:
            password.isEmpty ? 'application/zip' : 'application/octet-stream',
        timeout: const Duration(seconds: 120),
        responseType: ResponseType.plain);
    return r.ok ? S3Result.ok(key) : _propagate(r);
  }

  /// Backup keys under the prefix, newest first.
  /// B375 (#9): follows continuation tokens (capped at
  /// 20 pages) and keeps only this app's backup names.
  Future<S3Result<List<String>>> listBackups() async {
    final prefix = s3NormalizedPrefix(config.prefix);
    final keys = <String>[];
    String? continuationToken;
    for (var page = 0; page < 20; page++) {
      final r = await _request<String>('GET', '',
          query: {
            'list-type': '2',
            'max-keys': '1000',
            'prefix': prefix,
            if (continuationToken != null)
              'continuation-token': continuationToken,
          },
          responseType: ResponseType.plain);
      if (!r.ok) return _propagate(r);
      final parsed = parseS3ListPage(r.value ?? '');
      keys.addAll(parsed.keys.where((k) => isS3BackupKey(k, prefix)));
      if (!parsed.isTruncated ||
          parsed.nextContinuationToken == null ||
          parsed.nextContinuationToken == continuationToken) {
        break;
      }
      continuationToken = parsed.nextContinuationToken;
    }
    keys.sort((a, b) => b.compareTo(a));
    return S3Result.ok(keys);
  }

  Future<S3Result<List<int>>> downloadBackup(String key) async {
    final r = await _request<List<int>>('GET', key,
        timeout: const Duration(seconds: 120),
        responseType: ResponseType.bytes);
    return r.ok ? S3Result.ok(r.value ?? const []) : _propagate(r);
  }

  Future<S3Result<T>> _request<T>(
    String method,
    String objectKey, {
    Map<String, String> query = const {},
    Object? data,
    String? payloadHashHex,
    int? contentLength,
    String? contentType,
    Duration timeout = const Duration(seconds: 30),
    required ResponseType responseType,
  }) async {
    final cfg = config;
    if (!cfg.isConfigured) {
      return const S3Result.fail(S3Failure.notConfigured);
    }
    if (!cfg.hasValidEndpoint) {
      return const S3Result.fail(S3Failure.invalidEndpoint);
    }
    // B375 (#9): refuse cleartext by default; the user
    // must explicitly opt in (settings checkbox).
    if (cfg.isInsecureHttp && !cfg.allowInsecureHttp) {
      return const S3Result.fail(S3Failure.insecureHttp);
    }
    final headers = s3SignedHeaders(
      config: cfg,
      method: method,
      objectKey: objectKey,
      payloadHashHex: payloadHashHex ?? sha256.convert(const []).toString(),
      nowUtc: DateTime.now().toUtc(),
      query: query,
    )..remove('host'); // Dio derives Host from the URL.
    if (contentLength != null) {
      headers[Headers.contentLengthHeader] = '$contentLength';
    }
    final queryString = _canonicalQuery(query);
    final url =
        '${cfg.normalizedEndpoint}/${_awsEncode(cfg.bucket.trim())}'
        '${objectKey.isEmpty ? '' : '/${_encodePath(objectKey)}'}'
        '${queryString.isEmpty ? '' : '?$queryString'}';
    try {
      final response = await (_dio ?? Dio()).request<T>(
        url,
        data: data,
        options: Options(
          method: method,
          headers: headers,
          contentType: contentType,
          responseType: responseType,
          sendTimeout: timeout,
          receiveTimeout: timeout,
          validateStatus: (_) => true,
        ),
      );
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        AnikumoLogger().w('S3 backup: $method failed, status=$status');
        return S3Result.fail(S3Failure.httpStatus, statusCode: status);
      }
      return S3Result.ok(response.data);
    } on DioException catch (e) {
      // Status/type only: exception text may carry headers.
      AnikumoLogger().w('S3 backup: $method network error, '
          'type=${e.type.name} status=${e.response?.statusCode}');
      return const S3Result.fail(S3Failure.network);
    } catch (_) {
      AnikumoLogger().w('S3 backup: $method failed unexpectedly');
      return const S3Result.fail(S3Failure.network);
    }
  }
}
