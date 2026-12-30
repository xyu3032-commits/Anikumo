import 'package:flutter/material.dart';

import 'package:anikumo/bean/glass/glass_surface.dart';
import 'package:anikumo/services/backup/s3_backup.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/constants.dart';

/// B374 (#34): settings + actions for backing up to the
/// user's own S3-compatible storage. The stored secret key
/// is never echoed: its field always starts empty, and an
/// empty field on save means "keep the stored one".
class S3BackupSection extends StatefulWidget {
  const S3BackupSection({
    super.key,
    required this.onRestoreBytes,
    this.externalBusy = false,
    this.onBusyChanged,
  });

  /// Restores [bytes]; returns whether the restore was
  /// actually applied (false = user cancelled / invalid,
  /// which must not be reported as a failure or success).
  final Future<bool> Function(List<int> bytes) onRestoreBytes;

  /// B375 (#9): the backup page's own busy state — S3
  /// actions and page actions exclude each other.
  final bool externalBusy;
  final void Function(bool busy)? onBusyChanged;

  @override
  State<S3BackupSection> createState() => _S3BackupSectionState();
}

class _S3BackupSectionState extends State<S3BackupSection> {
  static const _service = S3BackupService();

  final _endpoint = TextEditingController(
    text: readSettingOrDefault(SettingsKeys.s3BackupEndpoint),
  );
  final _bucket = TextEditingController(
    text: readSettingOrDefault(SettingsKeys.s3BackupBucket),
  );
  final _region = TextEditingController(
    text: readSettingOrDefault(SettingsKeys.s3BackupRegion),
  );
  final _accessKey = TextEditingController(
    text: readSettingOrDefault(SettingsKeys.s3BackupAccessKey),
  );
  final _secretKey = TextEditingController();
  final _prefix = TextEditingController(
    text: readSettingOrDefault(SettingsKeys.s3BackupPrefix),
  );

  bool _busy = false;
  bool _allowHttp = readSettingOrDefault(SettingsKeys.s3BackupAllowHttp);

  bool get _effectiveBusy => _busy || widget.externalBusy;
  bool get _endpointIsHttp =>
      _endpoint.text.trim().toLowerCase().startsWith('http://');
  bool _hasSavedSecret = readSettingOrDefault(
    SettingsKeys.s3BackupSecretKey,
  ).isNotEmpty;
  String? _status;

  @override
  void initState() {
    super.initState();
    // Rebuild so the HTTP warning tracks the endpoint
    // text as it is typed.
    _endpoint.addListener(_onEndpointChanged);
  }

  void _onEndpointChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _endpoint.removeListener(_onEndpointChanged);
    for (final c in [
      _endpoint,
      _bucket,
      _region,
      _accessKey,
      _secretKey,
      _prefix,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Persists the fields; empty secret keeps the stored one.
  Future<void> _saveFields() async {
    final region = _region.text.trim();
    await GStorage.putSetting(
      SettingsKeys.s3BackupEndpoint,
      _endpoint.text.trim(),
    );
    await GStorage.putSetting(SettingsKeys.s3BackupBucket, _bucket.text.trim());
    await GStorage.putSetting(
      SettingsKeys.s3BackupRegion,
      region.isEmpty ? 'us-east-1' : region,
    );
    await GStorage.putSetting(
      SettingsKeys.s3BackupAccessKey,
      _accessKey.text.trim(),
    );
    await GStorage.putSetting(SettingsKeys.s3BackupPrefix, _prefix.text.trim());
    await GStorage.putSetting(SettingsKeys.s3BackupAllowHttp, _allowHttp);
    if (_secretKey.text.trim().isNotEmpty) {
      await GStorage.putSetting(
        SettingsKeys.s3BackupSecretKey,
        _secretKey.text.trim(),
      );
      _secretKey.clear();
      _hasSavedSecret = true;
    }
  }

  String _reason(S3Result<Object?> result) => switch (result.failure) {
    S3Failure.notConfigured => S.t('请先填写 S3 设置'),
    S3Failure.httpStatus => 'HTTP ${result.statusCode}',
    S3Failure.insecureHttp =>
      S.t('Endpoint 为不安全的 HTTP，已拒绝连接；如确需使用请勾选下方允许选项'),
    S3Failure.invalidEndpoint => S.t('Endpoint 地址无效，请检查'),
    S3Failure.plaintextNotConfirmed => S.t('请先设置云备份密码'),
    S3Failure.network || null => S.t('网络连接错误'),
  };

  String _failureText(String template, S3Result<Object?> result) =>
      result.failure == S3Failure.notConfigured ||
              result.failure == S3Failure.insecureHttp ||
              result.failure == S3Failure.invalidEndpoint ||
              result.failure == S3Failure.plaintextNotConfirmed
          ? _reason(result)
          : S.f(template, [_reason(result)]);

  /// Runs [action] with the busy guard; actions first save
  /// the fields so they act on what is on screen.
  /// B375 (#9): busy is mutual with the backup page and
  /// always resets via finally.
  Future<void> _run(Future<String> Function() action) async {
    if (_effectiveBusy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    widget.onBusyChanged?.call(true);
    String status;
    try {
      await _saveFields();
      status = await action();
    } catch (_) {
      status = S.t('网络连接错误');
    } finally {
      widget.onBusyChanged?.call(false);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status;
    });
  }

  /// B375 (#9): clears the stored access/secret keys
  /// (the secret field alone could never remove them).
  Future<void> _clearKeys() async {
    if (_effectiveBusy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('清除 S3 密钥？')),
        content: Text(S.t('将删除本机保存的 Access Key 与 Secret Key，Endpoint 等其他设置保留。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('清除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await GStorage.putSetting(SettingsKeys.s3BackupAccessKey, '');
    await GStorage.putSetting(SettingsKeys.s3BackupSecretKey, '');
    if (!mounted) return;
    setState(() {
      _accessKey.clear();
      _secretKey.clear();
      _hasSavedSecret = false;
      _status = S.t('S3 密钥已清除');
    });
  }

  Future<void> _save() => _run(() async => S.t('S3 设置已保存'));

  Future<void> _test() => _run(() async {
    final result = await _service.testConnection();
    return result.ok
        ? S.t('S3 连接成功')
        : _failureText('S3 连接失败：{}', result);
  });

  /// B387 (#16): encrypted when a cloud-backup
  /// password is set; otherwise the plaintext upload
  /// needs an explicit warning confirmation first.
  Future<void> _upload() async {
    var allowPlaintext = false;
    if (!_service.encryptionEnabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(S.t('上传备份到 S3')),
          content: Text(
            S.t('未设置云备份密码，备份将以未加密的明文上传到 S3，能访问该存储的人可直接读取内容。可在下方云备份区设置密码后加密上传。'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(S.t('仍然继续')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      allowPlaintext = true;
    }
    await _run(() async {
      final result = await _service.uploadBackup(
        allowPlaintext: allowPlaintext,
      );
      return result.ok
          ? S.t('备份已上传到 S3')
          : _failureText('S3 上传失败：{}', result);
    });
  }

  Future<void> _downloadLatest() => _run(() async {
    final listed = await _service.listBackups();
    if (!listed.ok) return _failureText('S3 下载失败：{}', listed);
    final keys = listed.value ?? const [];
    if (keys.isEmpty) return S.t('S3 上还没有备份');
    final downloaded = await _service.downloadBackup(keys.first);
    if (!downloaded.ok) return _failureText('S3 下载失败：{}', downloaded);
    final bool applied;
    try {
      applied = await widget.onRestoreBytes(downloaded.value ?? const []);
    } catch (_) {
      return S.t('导入失败，请稍后重试');
    }
    // B375 (#9): cancelling the restore confirmation is
    // neither a failure nor a success.
    return applied
        ? S.f('已从 S3 恢复备份：{}', [keys.first])
        : S.t('未恢复备份');
  });

  Widget _field(
    TextEditingController controller,
    String label, {
    bool obscure = false,
    String? hint,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        enabled: !_effectiveBusy,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return GlassSurface(
      padding: const EdgeInsets.all(StyleString.pagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.t('S3 备份（自填）'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(S.t('备份上传到你自己的 S3 兼容存储，密钥只存在本机'), style: small),
          const SizedBox(height: 4),
          Text(
            _service.encryptionEnabled
                ? S.t('已设置云备份密码，上传到 S3 的备份会先加密，恢复时需输入该密码。')
                : S.t('未设置云备份密码，备份将以未加密的明文上传到 S3，能访问该存储的人可直接读取内容。可在下方云备份区设置密码后加密上传。'),
            style: _service.encryptionEnabled
                ? small
                : theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
          ),
          const SizedBox(height: 12),
          _field(_endpoint, 'Endpoint'),
          if (_endpointIsHttp) ...[
            Text(
              S.t('警告：HTTP 连接不加密，密钥签名与备份内容将明文传输，默认已拒绝连接'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _allowHttp,
              onChanged: _effectiveBusy
                  ? null
                  : (value) =>
                        setState(() => _allowHttp = value ?? false),
              title: Text(S.t('我了解风险，允许不安全 HTTP 连接')),
            ),
          ],
          _field(_bucket, 'Bucket'),
          _field(_region, 'Region'),
          _field(_accessKey, 'Access Key'),
          _field(
            _secretKey,
            'Secret Key',
            obscure: true,
            hint: _hasSavedSecret ? S.t('已保存，留空不改') : null,
          ),
          _field(_prefix, S.t('对象前缀')),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton(
                onPressed: _effectiveBusy ? null : _save,
                child: Text(S.t('保存 S3 设置')),
              ),
              OutlinedButton(
                onPressed: _effectiveBusy ? null : _test,
                child: Text(S.t('测试连接')),
              ),
              OutlinedButton(
                onPressed: _effectiveBusy ? null : _upload,
                child: Text(S.t('上传备份到 S3')),
              ),
              OutlinedButton(
                onPressed: _effectiveBusy ? null : _downloadLatest,
                child: Text(S.t('从 S3 下载最新备份')),
              ),
              if (_hasSavedSecret || _accessKey.text.isNotEmpty)
                OutlinedButton(
                  onPressed: _effectiveBusy ? null : _clearKeys,
                  child: Text(S.t('清除已保存密钥')),
                ),
            ],
          ),
          if (_effectiveBusy) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          if (_status != null) ...[
            const SizedBox(height: 8),
            Text(_status!, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}
