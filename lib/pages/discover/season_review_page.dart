import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/anime/season_review.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B364 (#63): AI season reviews for finished works.
/// Generation is user-triggered (the launch hook only
/// prompts); saved reviews can be copied or exported.
class SeasonReviewPage extends StatefulWidget {
  const SeasonReviewPage({super.key});

  @override
  State<SeasonReviewPage> createState() => _SeasonReviewPageState();
}

class _SeasonReviewPageState extends State<SeasonReviewPage> {
  List<SeasonReviewInput> _watched = const [];
  int? _generatingId;
  String _preview = '';

  @override
  void initState() {
    super.initState();
    _watched = SeasonReviewStore.watchedInputs();
  }

  Future<void> _generate(SeasonReviewInput input) async {
    // B367: single-flight — a second tap (same or another
    // work) used to run concurrently, cross-wiring the
    // shared _preview/_generatingId and burning quota.
    if (_generatingId != null) return;
    setState(() {
      _generatingId = input.subjectId;
      _preview = '';
    });
    try {
      await SeasonReviewStore.generate(
        input,
        onPreview: (preview) {
          if (mounted) setState(() => _preview = preview);
        },
      );
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('生成失败，请稍后再试'));
      }
    }
    if (mounted && _generatingId == input.subjectId) {
      setState(() {
        _generatingId = null;
        _preview = '';
      });
    }
  }

  Future<void> _export(SeasonReview review) async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: S.t('导出整季回顾'),
      fileName: 'anikumo-review-${review.subjectId}.txt',
      type: FileType.custom,
      allowedExtensions: ['txt'],
      bytes: utf8.encode(review.text),
    );
    if (!mounted) return;
    AnikumoDialog.showToast(
      message: path == null ? S.t('已取消导出') : S.t('回顾已导出'),
    );
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('整季回顾'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('整季回顾')),
            ),
            body: SafeArea(
              child: _watched.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          S.t('还没有标记为「看过」的作品。看完一季后，这里可以生成整季回顾。'),
                          style: theme.textTheme.bodyLarge,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      itemCount: _watched.length,
                      itemBuilder: (context, index) {
                        final input = _watched[index];
                        final review = SeasonReviewStore.reviewFor(
                          input.subjectId,
                        );
                        final generating = _generatingId == input.subjectId;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  input.title,
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  S.f('看过 {} 集 · 约 {} 分钟{}', [
                                    input.watchedEpisodes,
                                    input.watchedMinutes,
                                    input.ratingScore > 0
                                        ? S.f(' · 评分 {}', [
                                            input.ratingScore.toStringAsFixed(
                                              1,
                                            ),
                                          ])
                                        : '',
                                  ]),
                                  style: theme.textTheme.bodySmall,
                                ),
                                if (generating && _preview.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(_preview),
                                ] else if (review != null) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    review.aiGenerated
                                        ? S.t('AI 生成（超出依据处已标推测）')
                                        : S.t('本地整理，非 AI 生成'),
                                    style: theme.textTheme.labelSmall,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(review.text),
                                ],
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    FilledButton(
                                      // Disabled for every row while
                                      // any generation runs.
                                      onPressed: _generatingId != null
                                          ? null
                                          : () => _generate(input),
                                      child: Text(
                                        generating
                                            ? S.t('生成中…')
                                            : review == null
                                            ? S.t('生成回顾')
                                            : S.t('重新生成'),
                                      ),
                                    ),
                                    if (review != null) ...[
                                      OutlinedButton(
                                        onPressed: () async {
                                          await Clipboard.setData(
                                            ClipboardData(text: review.text),
                                          );
                                          if (context.mounted) {
                                            AnikumoDialog.showToast(
                                              message: S.t('回顾已复制'),
                                            );
                                          }
                                        },
                                        child: Text(S.t('复制')),
                                      ),
                                      OutlinedButton(
                                        onPressed: () => _export(review),
                                        child: Text(S.t('导出')),
                                      ),
                                      OutlinedButton(
                                        onPressed: () async {
                                          await SeasonReviewStore.delete(
                                            input.subjectId,
                                          );
                                          if (mounted) setState(() {});
                                        },
                                        child: Text(S.t('删除')),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          );
        },
      ),
    );
  }
}
