import 'package:flutter/material.dart';

import '../../services/i18n/app_strings.dart';
import '../../services/ui/immersive_home.dart';
import '../../services/novel/novel_vocabulary.dart';
import '../../services/novel/vocab_srs.dart';

/// B368 (#3): SRS review session — due words one at a
/// time, reveal the context, grade 认识/模糊/忘了 and the
/// scheduler sets the next due date.
class VocabReviewPage extends StatefulWidget {
  const VocabReviewPage({super.key});

  @override
  State<VocabReviewPage> createState() => _VocabReviewPageState();
}

class _VocabReviewPageState extends State<VocabReviewPage> {
  late List<NovelVocabularyEntry> _queue;
  int _done = 0;
  bool _revealed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _queue = srsDueEntries(
      NovelVocabulary.all(),
      VocabSrs.all(),
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<void> _grade(SrsGrade grade) async {
    if (_busy || _queue.isEmpty) return;
    setState(() => _busy = true);
    try {
      await VocabSrs.grade(_queue.first.dedupeKey, grade);
    } catch (_) {
      // B424: do not advance/count a grade that never saved.
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(S.t('操作失败'))));
      return;
    }
    if (!mounted) return;
    setState(() {
      _queue = _queue.sublist(1);
      _done++;
      _revealed = false;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: immersiveHomeTheme(Theme.of(context)),
    child: Builder(builder: _buildPage),
  );

  Widget _buildPage(BuildContext context) {
    final theme = Theme.of(context);
    final current = _queue.isEmpty ? null : _queue.first;
    return Scaffold(
      appBar: AppBar(title: Text(S.t('生词复习'))),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: current == null
            ? Center(
                child: Text(
                  _done == 0 ? S.t('今天没有待复习的生词') : S.f('复习完成，共 {} 个', [_done]),
                  style: theme.textTheme.titleMedium,
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    S.f('待复习 {} 个 · 已完成 {} 个', [_queue.length, _done]),
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 32),
                  Text(
                    current.word,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.displaySmall,
                  ),
                  const SizedBox(height: 24),
                  if (_revealed) ...[
                    if (current.context.isNotEmpty)
                      Text(
                        current.context,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge,
                      ),
                    if (current.bookTitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '— ${current.bookTitle} ${current.chapterTitle}'
                              .trim(),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ] else
                    Center(
                      child: FilledButton(
                        onPressed: () => setState(() => _revealed = true),
                        child: Text(S.t('显示答案')),
                      ),
                    ),
                  const Spacer(),
                  if (_revealed)
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _busy
                                ? null
                                : () => _grade(SrsGrade.forgot),
                            child: Text(S.t('忘了')),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _busy
                                ? null
                                : () => _grade(SrsGrade.fuzzy),
                            child: Text(S.t('模糊')),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            onPressed: _busy
                                ? null
                                : () => _grade(SrsGrade.known),
                            child: Text(S.t('认识')),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
      ),
    );
  }
}
