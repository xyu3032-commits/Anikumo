import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/settings/local_model_add_sheet.dart';
import 'package:anikumo/services/ai/local_inference_engine.dart';
import 'package:anikumo/services/ai/local_model.dart';
import 'package:anikumo/services/ai/local_model_downloader.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/utils/format.dart';

/// B399-A: local model downloads; no engine bundled yet, page says so.
class LocalModelPage extends StatefulWidget {
  const LocalModelPage({super.key});
  @override
  State<LocalModelPage> createState() => _LocalModelPageState();
}

class _LocalModelPageState extends State<LocalModelPage> {
  List<LocalModel> _models = const [];
  final Map<String, LocalModelDownloadProgress> _progress = {};
  final Map<String, int> _partialBytes = {};
  final Set<String> _missing = {};
  int _totalBytes = 0;
  bool _loading = true; // until first _reload lands
  bool get _guest => LocalModelStore.guestBlocked;
  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final models = LocalModelStore.load();
    final partials = <String, int>{};
    final missing = <String>{};
    for (final model in models) {
      partials[model.id] = await LocalModelStore.partialBytes(model);
      final file = await LocalModelStore.fileFor(model);
      if (model.isReady && !await file.exists()) missing.add(model.id);
    }
    final total = await LocalModelStore.totalBytesOnDisk(models);
    if (!mounted) return;
    setState(() {
      _models = models;
      _partialBytes
        ..clear()
        ..addAll(partials);
      _missing
        ..clear()
        ..addAll(missing);
      _totalBytes = total;
      _loading = false;
    });
  }

  void _toast(String m) =>
      AnikumoDialog.showToast(context: context, message: m);
  bool _guestToast() {
    if (!_guest) return false;
    _toast(S.t('访客模式下不能下载或修改本地模型'));
    return true;
  }

  Future<void> _add() async {
    if (_guestToast()) return;
    final model = await showLocalModelAddSheet(context);
    if (model == null || !mounted) return;
    await LocalModelStore.saveAll([..._models, model]);
    await _reload();
    if (mounted) unawaited(_startDownload(model));
  }

  Future<void> _startDownload(LocalModel model) async {
    if (_guestToast()) return;
    try {
      await LocalModelDownloader.download(
        model,
        onProgress: (progress) {
          if (mounted) setState(() => _progress[model.id] = progress);
        },
      );
      if (mounted) _toast(S.t('模型已下载并通过校验'));
    } on LocalModelDownloadCancelled {
      if (mounted) _toast(S.t('下载已取消，未完成部分已保留'));
    } on LocalModelDownloadException catch (e) {
      if (mounted) {
        final detail = e.detail.isEmpty ? '' : ' (${e.detail})';
        _toast('${S.f(e.messageKey, e.args)}$detail');
      }
    } finally {
      _progress.remove(model.id);
      await _reload();
    }
  }

  Future<void> _delete(LocalModel model) async {
    if (_guestToast()) return;
    final confirmed = await AnikumoDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(AnikumoIcons.delete_outline_rounded),
        title: Text(S.t('删除这个模型？')),
        content: Text('${model.name}\n\n${S.t('将删除模型文件与未完成的部分，之后需重新下载。')}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    LocalModelDownloader.cancel(model.id);
    await LocalModelStore.deleteFiles(model);
    await LocalModelStore.saveAll([
      for (final m in _models)
        if (m.id != model.id) m,
    ]);
    if (LocalModelStore.currentId == model.id) {
      await LocalModelStore.setCurrent('');
    }
    await _reload();
  }

  String _statusText(LocalModel model) {
    final progress = _progress[model.id];
    if (progress != null) {
      if (progress.verifying) return S.t('校验中…');
      final total = progress.totalBytes > 0
          ? formatBytes(progress.totalBytes)
          : S.t('未知大小');
      return '${S.t('下载中')} ${formatBytes(progress.receivedBytes)} / $total';
    }
    if (_missing.contains(model.id)) return S.t('文件缺失，请重新下载');
    if (model.isReady) return formatBytes(model.sizeBytes);
    final partial = _partialBytes[model.id] ?? 0;
    if (model.status == LocalModelStatus.failed) {
      final detail = model.errorDetail.isEmpty ? '' : ' (${model.errorDetail})';
      return '${S.t('下载失败，可重试断点续传')}$detail';
    }
    if (partial > 0) return S.f('部分已下载 {}', [formatBytes(partial)]);
    return S.t('未下载');
  }

  Widget _noticeCard(IconData icon, String title, String body) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: ListTile(
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(body, style: Theme.of(context).textTheme.bodySmall),
      ),
    );
  }

  Widget _modelTile(LocalModel model) {
    final isCurrent = LocalModelStore.currentId == model.id;
    final active = _progress.containsKey(model.id);
    final progress = _progress[model.id];
    final partial = _partialBytes[model.id] ?? 0;
    return ListTile(
      leading: Icon(
        isCurrent
            ? AnikumoIcons.check_circle_rounded
            : AnikumoIcons.memory_rounded,
      ),
      title: Text(model.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_statusText(model)),
          if (isCurrent) Text(S.t('当前模型')),
          if (active) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress?.fraction),
          ],
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (active && progress?.verifying != true)
            IconButton(
              tooltip: S.t('取消'),
              icon: const Icon(AnikumoIcons.close_rounded),
              onPressed: () => LocalModelDownloader.cancel(model.id),
            )
          else if (!model.isReady || _missing.contains(model.id))
            IconButton(
              tooltip: partial > 0 ? S.t('继续下载') : S.t('开始下载'),
              icon: const Icon(AnikumoIcons.download_rounded),
              onPressed: _guest ? null : () => _startDownload(model),
            )
          else if (!isCurrent)
            TextButton(
              onPressed: _guest
                  ? null
                  : () async {
                      await LocalModelStore.setCurrent(model.id);
                      if (mounted) setState(() {});
                    },
              child: Text(S.t('设为当前')),
            ),
          IconButton(
            tooltip: S.t('删除'),
            icon: const Icon(AnikumoIcons.delete_outline_rounded),
            onPressed: _guest || active ? null : () => _delete(model),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final engine = LocalInferenceEngines.current;
    return SettingsDetailScaffold(
      title: Text(S.t('本地 AI 模型')),
      actions: [
        IconButton(
          tooltip: S.t('添加本地模型'),
          icon: const Icon(AnikumoIcons.add_rounded),
          onPressed: _guest ? null : _add,
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                if (_guest)
                  _noticeCard(
                    AnikumoIcons.info_outline_rounded,
                    S.t('访客模式下不能下载或修改本地模型'),
                    S.t('退出访客模式后可添加、下载与切换本地模型。'),
                  ),
                if (!engine.isAvailable)
                  _noticeCard(
                    AnikumoIcons.warning_amber_rounded,
                    S.t('推理引擎未内置'),
                    S.t(
                      '当前版本未内置 llama/GGUF、ONNX 或 TFLite 推理引擎：模型可以下载和管理，但还不能在应用内运行推理，也不会用云端结果冒充本地回复。接入引擎插件后，设为当前的模型即可被调用。',
                    ),
                  ),
                _noticeCard(
                  AnikumoIcons.info_outline_rounded,
                  S.t('本地推理的限制'),
                  S.t(
                    '模型文件通常数百 MB 到数 GB，会占用同等存储；运行时内存占用通常高于文件大小，低内存设备可能被系统杀掉；手机上生成速度明显慢于云端且更耗电、发热。下载前请确认剩余空间与流量。',
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    S.f('共占用 {}，已下载 {} 个模型', [
                      formatBytes(_totalBytes),
                      _models.where((m) => m.isReady).length,
                    ]),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (_models.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Text(S.t('还没有本地模型')),
                        const SizedBox(height: 6),
                        Text(
                          S.t('点右上角添加，填入你自己的模型文件地址。'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  )
                else
                  for (final model in _models) _modelTile(model),
              ],
            ),
    );
  }
}
