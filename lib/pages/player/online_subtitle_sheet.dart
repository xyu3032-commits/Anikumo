import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/subtitle/custom_subtitle_source.dart';
import 'package:anikumo/services/subtitle/online_subtitle_service.dart';

/// Batch 278: the online subtitle search sheet.
///
/// Searches by the playing work's name + episode (both
/// editable before searching), lists hits with their
/// language / format / download count, and on tap
/// downloads + stages the file, popping with its path
/// so the subtitle sheet can mount it through the
/// player's normal external-subtitle path. All failures
/// stay inside the sheet as inline text or a toast —
/// nothing here can break playback.
Future<String?> showOnlineSubtitleSheet(
  BuildContext context, {
  required String initialQuery,
  required int episode,
}) async {
  return showModalBottomSheet<String>(
    context: context,
    // B378: player sheets wear the immersive dark theme
    // (colours/theme only; scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _OnlineSubtitleSheet(initialQuery: initialQuery, episode: episode),
    ),
  );
}

class _OnlineSubtitleSheet extends StatefulWidget {
  const _OnlineSubtitleSheet({
    required this.initialQuery,
    required this.episode,
  });

  final String initialQuery;
  final int episode;

  @override
  State<_OnlineSubtitleSheet> createState() => _OnlineSubtitleSheetState();
}

class _OnlineSubtitleSheetState extends State<_OnlineSubtitleSheet> {
  late final TextEditingController _queryController = TextEditingController(
    text: widget.initialQuery,
  );
  List<OnlineSubtitleResult> _results = const [];
  List<CustomSubtitleHit> _customResults = const [];
  int? _downloadingCustomIndex;
  bool _searching = false;
  bool _searched = false;
  String? _error;
  int? _downloadingFileId;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _queryController.text.trim();
    if (query.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    // B353 (#17): the user-filled source and the key
    // service search side by side; either one failing
    // only empties its own list, both failing is the
    // error state. Nothing is built in.
    var failures = 0;
    var attempted = 0;
    var custom = const <CustomSubtitleHit>[];
    var keyed = const <OnlineSubtitleResult>[];
    if (CustomSubtitleSource.hasSource) {
      attempted++;
      try {
        custom = await CustomSubtitleSource.search(
          query: query,
          episode: widget.episode > 0 ? widget.episode : null,
        );
      } catch (e) {
        failures++;
        AnikumoLogger().w('CustomSubtitle: search failed', error: e);
      }
    }
    if (OnlineSubtitleService.hasKey) {
      attempted++;
      try {
        keyed = await OnlineSubtitleService.search(
          query: query,
          episode: widget.episode > 0 ? widget.episode : null,
        );
      } catch (e) {
        failures++;
        AnikumoLogger().w('OnlineSubtitle: search failed', error: e);
      }
    }
    if (!mounted) return;
    setState(() {
      _customResults = custom;
      _results = keyed;
      _searched = true;
      _searching = false;
      _error = attempted > 0 && failures == attempted
          ? S.t('搜索失败，请检查网络后重试')
          : null;
    });
  }

  Future<void> _downloadCustom(int index, CustomSubtitleHit hit) async {
    if (_downloadingCustomIndex != null || _downloadingFileId != null) {
      return;
    }
    setState(() => _downloadingCustomIndex = index);
    try {
      final dir = await getTemporaryDirectory();
      final file = await CustomSubtitleSource.download(hit, dir: dir);
      if (!mounted) return;
      Navigator.of(context).pop(file.path);
    } catch (e) {
      AnikumoLogger().w('CustomSubtitle: download failed', error: e);
      if (!mounted) return;
      AnikumoDialog.showToast(message: S.t('字幕下载失败，请稍后重试'));
    } finally {
      if (mounted) setState(() => _downloadingCustomIndex = null);
    }
  }

  Future<void> _download(OnlineSubtitleResult result) async {
    if (_downloadingFileId != null) return;
    setState(() => _downloadingFileId = result.fileId);
    try {
      final dir = await getTemporaryDirectory();
      final file = await OnlineSubtitleService.download(result, dir: dir);
      if (!mounted) return;
      Navigator.of(context).pop(file.path);
    } catch (e) {
      AnikumoLogger().w('OnlineSubtitle: download failed', error: e);
      if (!mounted) return;
      AnikumoDialog.showToast(message: S.t('字幕下载失败，请稍后重试'));
    } finally {
      if (mounted) setState(() => _downloadingFileId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.t('在线字幕'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _queryController,
                    decoration: InputDecoration(
                      hintText: S.t('输入作品名搜索字幕'),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _searching ? null : _search,
                  child: Text(S.t('搜索')),
                ),
              ],
            ),
            if (widget.episode > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  S.f('按第 {} 集搜索', [widget.episode]),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            if (_searching)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(_error!),
              )
            else if (_searched && _results.isEmpty && _customResults.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  S.t('没有找到字幕，换个关键词试试'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (var i = 0; i < _customResults.length; i++)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.subtitles_outlined),
                        title: Text(
                          _customResults[i].title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            S.t('自填字幕源'),
                            if (_customResults[i].language.isNotEmpty)
                              _customResults[i].language,
                            _customResults[i].effectiveFormat,
                          ].join(' · '),
                        ),
                        trailing: _downloadingCustomIndex == i
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download_outlined),
                        onTap: () => _downloadCustom(i, _customResults[i]),
                      ),
                    for (final result in _results)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.subtitles_outlined),
                        title: Text(
                          result.release.isNotEmpty
                              ? result.release
                              : result.fileName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            if (result.language.isNotEmpty) result.language,
                            result.effectiveFormat,
                            S.f('下载 {} 次', [result.downloadCount]),
                          ].join(' · '),
                        ),
                        trailing: _downloadingFileId == result.fileId
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download_outlined),
                        onTap: () => _download(result),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
