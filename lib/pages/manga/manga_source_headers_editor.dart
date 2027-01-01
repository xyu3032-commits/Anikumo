import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/manga/manga_header_presets.dart';
import 'package:anikumo/services/manga/manga_header_strategies.dart';
import 'package:anikumo/services/manga/manga_header_probe.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';

/// B398-C: the 请求头 section of a source's settings
/// panel — edit this source's custom request headers
/// (User-Agent / Referer / Cookie / anything) as key-value
/// rows, or let 自动寻找头 probe combinations against a
/// real image URL and save the one that works. Saved
/// headers apply to page/cover image loads in the reader,
/// detail and downloads.
class MangaSourceHeadersEditor extends StatefulWidget {
  const MangaSourceHeadersEditor({
    super.key,
    required this.sourceId,
    this.sourceRoot,
    required this.probeTargets,
  });

  final String sourceId;

  /// The source's declared site URL (Referer candidate).
  final String? sourceRoot;

  /// Image URLs to probe against (popular covers), loaded
  /// on demand so expanding the panel stays cheap.
  final Future<List<String>> Function() probeTargets;

  @override
  State<MangaSourceHeadersEditor> createState() =>
      _MangaSourceHeadersEditorState();
}

class _MangaSourceHeadersEditorState extends State<MangaSourceHeadersEditor> {
  late Map<String, String> _headers = MangaSourceHeaders.forSource(
    widget.sourceId,
  );
  bool _probing = false;
  String _probeStatus = '';

  Future<void> _persist() async {
    await MangaSourceHeaders.save(widget.sourceId, _headers);
    if (!mounted) return;
    setState(() => _headers = MangaSourceHeaders.forSource(widget.sourceId));
    AnikumoDialog.showToast(message: S.t('已保存'));
  }

  Future<void> _edit({String? existingKey}) async {
    final keyController = TextEditingController(text: existingKey ?? '');
    final valueController = TextEditingController(
      text: existingKey == null ? '' : (_headers[existingKey] ?? ''),
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('自定义请求头')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: keyController,
              decoration: InputDecoration(
                labelText: S.t('请求头名称'),
                hintText: 'User-Agent / Referer / Cookie',
              ),
            ),
            TextField(
              controller: valueController,
              maxLines: 3,
              decoration: InputDecoration(labelText: S.t('请求头值')),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final preset in const [
                  'User-Agent',
                  'Referer',
                  'Cookie',
                  'Accept-Language',
                ])
                  ActionChip(
                    label: Text(preset),
                    onPressed: () => keyController.text = preset,
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    // B420: dialog controllers were leaked per edit.
    final keyText = keyController.text;
    final valueText = valueController.text;
    keyController.dispose();
    valueController.dispose();
    if (saved != true) return;
    final key = keyText.trim();
    final value = valueText.trim();
    if (key.isEmpty || value.isEmpty) return;
    setState(() {
      if (existingKey != null && existingKey != key) {
        _headers.remove(existingKey);
      }
      _headers[key] = value;
    });
    await _persist();
  }

  Future<void> _autoProbe() async {
    setState(() {
      _probing = true;
      _probeStatus = S.t('正在自动寻找可用请求头…');
    });
    try {
      final targets = await widget.probeTargets().timeout(
        const Duration(seconds: 25),
      );
      final result = await MangaHeaderProbe.probe(
        sourceId: widget.sourceId,
        targetUrls: targets,
        sourceRoot: widget.sourceRoot,
        onProgress: (tried, total) {
          if (mounted) {
            setState(
              () => _probeStatus = S.f('正在自动寻找可用请求头…（{}/{}）', [tried, total]),
            );
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _headers = MangaSourceHeaders.forSource(widget.sourceId);
        _probeStatus = result.ok
            ? S.f('已找到可用请求头并保存（试了 {} 组）', [result.tried])
            : result.error == 'no-target'
            ? S.t('没拿到可测试的图片地址，无法自动寻找')
            : S.f('自动寻找失败：试了 {} 组都没通（最后 {}），可手动填写请求头或先网页登录', [
                result.tried,
                result.error,
              ]);
      });
    } catch (_) {
      if (mounted) {
        setState(() => _probeStatus = S.t('没拿到可测试的图片地址，无法自动寻找'));
      }
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 20),
        Row(
          children: [
            Expanded(
              child: Text(S.t('自定义请求头'), style: theme.textTheme.titleSmall),
            ),
            TextButton.icon(
              onPressed: _probing ? null : _autoProbe,
              icon: _probing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_fix_high, size: 18),
              label: Text(S.t('自动寻找头')),
            ),
          ],
        ),
        Text(
          S.t('源打不开或漫画黑屏时，给这个源单独设置请求头；阅读和页图加载都会带上。'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (_probeStatus.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_probeStatus, style: theme.textTheme.bodySmall),
          ),
        if (_headers.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(S.t('尚未设置，使用默认请求头'), style: theme.textTheme.bodySmall),
          )
        else
          for (final entry in _headers.entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(entry.key),
              subtitle: Text(
                entry.value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: () => _edit(existingKey: entry.key),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () async {
                      setState(() => _headers.remove(entry.key));
                      await _persist();
                    },
                  ),
                ],
              ),
            ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            S.t('预设模板（一键套用，保留已有 Cookie）'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in [...mangaHeaderPresets, ...mangaHeaderPresetsExtra])
                ActionChip(
                  label: Text(S.t(preset.labelKey)),
                  onPressed: _probing
                      ? null
                      : () async {
                          final cookie = _headers.entries
                              .where(
                                (e) => e.key.toLowerCase() == 'cookie',
                              )
                              .firstOrNull;
                          setState(() {
                            _headers = preset.resolve(
                              widget.sourceRoot ?? '',
                            );
                            if (cookie != null) {
                              _headers[cookie.key] = cookie.value;
                            }
                            _headers.removeWhere(
                              (k, v) => v.trim().isEmpty,
                            );
                          });
                          await _persist();
                        },
                ),
            ],
          ),
        ),
        Row(
          children: [
            TextButton.icon(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add, size: 18),
              label: Text(S.t('添加请求头')),
            ),
            if (_headers.isNotEmpty)
              TextButton(
                onPressed: () async {
                  setState(() => _headers = {});
                  await _persist();
                },
                child: Text(S.t('清除全部')),
              ),
          ],
        ),
      ],
    );
  }
}
