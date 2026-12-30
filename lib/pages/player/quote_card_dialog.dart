import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/player/quote_card.dart';
import 'package:anikumo/services/player/screenshot_candidate.dart';
import 'package:anikumo/services/player/screenshot_export_service.dart';

/// B332 (#28): quote-card dialog from a screenshot.
/// OCR runs on open when supported; failure or an empty
/// result is stated and the line stays hand-editable.
Future<void> showQuoteCardDialog(
  BuildContext context, {
  required ScreenshotCandidate item,
}) => showDialog<void>(
  context: context,
  // B378: immersive dark dialog (colours/theme only).
  builder: (context) => Theme(
    data: immersiveHomeTheme(Theme.of(context)),
    child: _QuoteCardDialog(item: item),
  ),
);

class _QuoteCardDialog extends StatefulWidget {
  const _QuoteCardDialog({required this.item});

  final ScreenshotCandidate item;

  @override
  State<_QuoteCardDialog> createState() => _QuoteCardDialogState();
}

class _QuoteCardDialogState extends State<_QuoteCardDialog> {
  final _controller = TextEditingController();
  bool _ocrRunning = false;
  bool _saving = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _runOcr();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _runOcr() async {
    if (!quoteOcrSupported) {
      setState(() => _notice = S.t('当前平台不支持 OCR，请手填台词'));
      return;
    }
    setState(() {
      _ocrRunning = true;
      _notice = null;
    });
    try {
      final quote = await ocrQuoteFromBytes(widget.item.bytes);
      if (!mounted) return;
      setState(() {
        _ocrRunning = false;
        if (quote.isEmpty) {
          _notice = S.t('没识别出台词，请手填');
        } else {
          _controller.text = quote;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _ocrRunning = false;
        _notice = S.t('OCR 识别失败，请手填台词');
      });
    }
  }

  QuoteCardData get _data =>
      quoteCardFromCandidate(widget.item, quote: _controller.text.trim());

  Future<void> _saveCard() async {
    setState(() => _saving = true);
    try {
      const export = ScreenshotExportService();
      final destination = await export.chooseDestination();
      if (destination == null) return;
      final png = await renderQuoteCardPng(widget.item.bytes, _data);
      await export.write(
        ScreenshotCandidate(
          id: '${widget.item.id}-quote',
          bytes: png,
          title: widget.item.title,
          episode: widget.item.episode,
          position: widget.item.position,
        ),
        destination,
      );
      if (mounted) setState(() => _notice = S.t('台词卡已保存'));
    } catch (_) {
      if (mounted) setState(() => _notice = S.t('台词卡保存失败'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(S.t('台词卡')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(widget.item.bytes, fit: BoxFit.cover),
            ),
            const SizedBox(height: 12),
            if (_ocrRunning)
              Row(
                children: [
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(S.t('正在识别台词…')),
                ],
              ),
            TextField(
              controller: _controller,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: S.t('台词'),
                hintText: S.t('识别结果可修改，也可手填'),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${widget.item.title} ${widget.item.episode} · '
              '${widget.item.timeLabel}',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
            if (_notice != null) ...[
              const SizedBox(height: 8),
              Text(_notice!, style: TextStyle(color: colors.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _ocrRunning ? null : _runOcr,
          child: Text(S.t('重新识别')),
        ),
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: _data.caption));
            if (mounted) setState(() => _notice = S.t('台词已复制'));
          },
          child: Text(S.t('复制台词')),
        ),
        FilledButton(
          onPressed: _saving ? null : _saveCard,
          child: Text(S.t('保存台词卡')),
        ),
      ],
    );
  }
}
