import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/bean/widget/error_widget.dart';
import 'package:anikumo/bean/widget/loading_indicator.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:file_picker/file_picker.dart';
import 'package:anikumo/services/build_info.dart';
import 'package:anikumo/services/diagnostics/crash_log_export.dart';
import 'package:anikumo/services/diagnostics/diagnostics_export.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import '../../utils/error_message.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({super.key});

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  final List<String> _logLines = [];
  final ScrollController _scrollController = ScrollController();

  bool _isLoading = true;
  bool _hasError = false;
  String _fullContent = '';

  static const int _initialLoadCount = 50;
  static const int _loadMoreCount = 100;
  int _displayedLines = 0;
  List<String> _allLines = [];

  @override
  void initState() {
    super.initState();
    _loadLogs();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!mounted || _displayedLines >= _allLines.length) {
      return;
    }

    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    final threshold = maxScroll * 0.8;

    if (currentScroll >= threshold) {
      _loadMoreLines();
    }
  }

  Future<void> _loadLogs() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    try {
      final file = await _getLogsFile();
      if (!mounted) return;

      if (await file.exists()) {
        final content = await file.readAsString();
        if (!mounted) return;

        _allLines = content.split('\n');
        _fullContent = content;

        final initialCount = _allLines.length < _initialLoadCount
            ? _allLines.length
            : _initialLoadCount;

        setState(() {
          _logLines.clear();
          _logLines.addAll(_allLines.take(initialCount));
          _displayedLines = initialCount;
          _isLoading = false;
        });
      } else {
        if (!mounted) return;
        setState(() {
          _isLoading = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasError = true;
        _isLoading = false;
      });
    }
  }

  void _loadMoreLines() {
    if (_displayedLines >= _allLines.length) {
      return;
    }

    Future.microtask(() {
      if (!mounted) return;

      final remainingLines = _allLines.length - _displayedLines;
      final linesToLoad =
          remainingLines < _loadMoreCount ? remainingLines : _loadMoreCount;

      final newLines = _allLines.skip(_displayedLines).take(linesToLoad);

      setState(() {
        _logLines.addAll(newLines);
        _displayedLines += linesToLoad;
      });
    });
  }

  Future<File> _getLogsFile() async {
    final directory = await getApplicationSupportDirectory();
    final path = directory.path;
    return File('$path/logs/anikumo_logs.log');
  }

  Future<void> _clearLogs() async {
    try {
      final file = await _getLogsFile();
      await file.writeAsString('');
      if (!mounted) return;

      setState(() {
        _logLines.clear();
        _allLines.clear();
        _fullContent = '';
        _displayedLines = 0;
      });
    } catch (e) {
      if (!mounted) return;
      AnikumoDialog.showToast(message: S.f('清空失败: {}', [friendlyError(e)]));
    }
  }

  Future<void> _copyLogs() async {
    try {
      await Clipboard.setData(ClipboardData(text: _fullContent));
      if (!mounted) return;
      AnikumoDialog.showToast(message: S.t('已复制到剪贴板'));
    } catch (e) {
      if (!mounted) return;
      AnikumoDialog.showToast(message: S.f('复制失败: {}', [friendlyError(e)]));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('日志')),
      body: _buildBody(),
      floatingActionButton: _buildFloatingButtons(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: LoadingIndicator(),
      );
    }

    if (_hasError) {
      return GeneralErrorWidget(
        title: S.t('无法读取日志'),
        errMsg: S.t('请稍后重新加载。'),
        icon: AnikumoIcons.receipt_long_rounded,
        onRetry: _loadLogs,
      );
    }

    if (_logLines.isEmpty) {
      return GeneralEmptyState(
        icon: AnikumoIcons.receipt_long_rounded,
        title: S.t('还没有日志记录'),
      );
    }

    return SelectionArea(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: MediaQuery.of(context).size.width.clamp(600, double.infinity),
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.all(16.0),
            shrinkWrap: false,
            itemCount: _logLines.length,
            itemBuilder: (context, index) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 4.0),
                child: Text(
                  _logLines[index],
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildFloatingButtons() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        FloatingActionButton(
          heroTag: null,
          onPressed: _clearLogs,
          tooltip: S.t('清空日志'),
          child: const Icon(AnikumoIcons.clear_all),
        ),
        const SizedBox(width: 15),
        FloatingActionButton(
          heroTag: null,
          onPressed: _copyLogs,
          tooltip: S.t('复制日志'),
          child: const Icon(AnikumoIcons.copy),
        ),
        const SizedBox(width: 15),
        // Batch 276 (#64): one-tap diagnostics bundle.
        FloatingActionButton(
          heroTag: null,
          onPressed: _exportDiagnostics,
          tooltip: S.t('导出诊断包'),
          child: const Icon(AnikumoIcons.bug_report),
        ),
        const SizedBox(width: 15),
        // Batch 297 (#10): crash/error log only, redacted.
        FloatingActionButton(
          heroTag: null,
          onPressed: _exportCrashLog,
          tooltip: S.t('导出崩溃日志'),
          child: const Icon(AnikumoIcons.receipt_long_rounded),
        ),
      ],
    );
  }

  /// Batch 297 (#10): exports only ERROR/FATAL entries
  /// (secrets redacted) as a text file for bug reports.
  Future<void> _exportCrashLog() async {
    try {
      final file = await _getLogsFile();
      final logText = await file.exists() ? await file.readAsString() : '';
      final now = DateTime.now();
      final document = buildCrashLogExport(
        logText: logText,
        appVersion: 'Anikumo',
        buildStamp: kAnikumoBuildStamp,
        platform:
            '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
        generatedAt: now,
      );
      if (!mounted) return;
      if (document == null) {
        AnikumoDialog.showToast(message: S.t('暂无崩溃日志'));
        return;
      }
      String pad(int v) => v.toString().padLeft(2, '0');
      final stamp = '${now.year}${pad(now.month)}${pad(now.day)}-'
          '${pad(now.hour)}${pad(now.minute)}';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('保存崩溃日志'),
        fileName: 'anikumo-crash-log-$stamp.txt',
        type: FileType.custom,
        allowedExtensions: const ['txt'],
        bytes: utf8.encode(document),
      );
      if (!mounted) return;
      AnikumoDialog.showToast(
        message: path == null ? S.t('已取消导出') : S.t('崩溃日志已保存'),
      );
    } catch (e) {
      if (!mounted) return;
      AnikumoDialog.showToast(message: S.f('导出失败: {}', [friendlyError(e)]));
    }
  }

  Future<void> _exportDiagnostics() async {
    try {
      final bytes = await DiagnosticsExport.buildBundle();
      final now = DateTime.now();
      String pad(int v) => v.toString().padLeft(2, '0');
      final stamp = '${now.year}${pad(now.month)}${pad(now.day)}-'
          '${pad(now.hour)}${pad(now.minute)}';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('保存诊断包'),
        fileName: 'anikumo-diagnostics-$stamp.zip',
        type: FileType.custom,
        allowedExtensions: const ['zip'],
        bytes: bytes,
      );
      if (!mounted) return;
      AnikumoDialog.showToast(
        message: path == null ? S.t('已取消导出') : S.t('诊断包已保存'),
      );
    } catch (e) {
      if (!mounted) return;
      AnikumoDialog.showToast(message: S.f('导出失败: {}', [friendlyError(e)]));
    }
  }
}
