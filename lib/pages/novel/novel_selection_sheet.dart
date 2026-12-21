import 'package:flutter/material.dart';

import '../../bean/dialog/dialog.dart';
import '../../services/i18n/app_strings.dart';
import 'novel_dict_sheet.dart';

/// Only the long-pressed paragraph owns a selection overlay. The chapter
/// remains cheap plain rich text, preserving the existing scrolling behavior.
class NovelSelectionSheet extends StatefulWidget {
  const NovelSelectionSheet({
    super.key,
    required this.text,
    required this.onHighlight,
    this.onAddVocabulary,
  });
  final String text;
  final Future<void> Function(int start, int end) onHighlight;

  /// B323 (#9): returns true when the word was newly added.
  final Future<bool> Function(int start, int end)? onAddVocabulary;

  @override
  State<NovelSelectionSheet> createState() => _NovelSelectionSheetState();
}

class _NovelSelectionSheetState extends State<NovelSelectionSheet> {
  TextSelection? _selection;
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    final valid =
        selection != null &&
        selection.isValid &&
        !selection.isCollapsed &&
        selection.start >= 0 &&
        selection.end <= widget.text.length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              S.t('长按选文后划线'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: SelectableText(
                  widget.text,
                  onSelectionChanged: (value, _) =>
                      setState(() => _selection = value),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // B346: Wrap — 3 fixed buttons overflowed narrow /
            // 1.3x-font / long-translation widths.
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: () => showNovelDictSheet(
                    context,
                    valid
                        ? widget.text.substring(selection.start, selection.end)
                        : widget.text,
                  ),
                  child: Text(S.t('查词')),
                ),
                if (widget.onAddVocabulary != null)
                  TextButton(
                    onPressed: !valid || _saving
                        ? null
                        : () async {
                            setState(() => _saving = true);
                            try {
                              final added = await widget.onAddVocabulary!(
                                selection.start,
                                selection.end,
                              );
                              if (context.mounted) {
                                AnikumoDialog.showToast(
                                  message: S.t(added ? '已加入生词本' : '生词本里已有这个词'),
                                );
                                Navigator.pop(context);
                              }
                            } catch (_) {
                              if (mounted) {
                                setState(() => _saving = false);
                                AnikumoDialog.showToast(message: S.t('操作失败'));
                              }
                            }
                          },
                    child: Text(S.t('加入生词本')),
                  ),
                FilledButton(
                  onPressed: !valid || _saving
                      ? null
                      : () async {
                          setState(() => _saving = true);
                          try {
                            await widget.onHighlight(
                              selection.start,
                              selection.end,
                            );
                            if (context.mounted) Navigator.pop(context);
                          } catch (_) {
                            if (mounted) {
                              setState(() => _saving = false);
                              AnikumoDialog.showToast(message: S.t('操作失败'));
                            }
                          }
                        },
                  child: Text(S.t('划线高亮')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
