import 'package:flutter/material.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/services/ai/ai_text_client.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/novel/novel_character_cards.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 311 (#14): 角色卡 + AI 续写 for one novel.
/// Generation uses the user's own AI endpoint; without one
/// the page says so and cards stay hand-editable.
class NovelAiPage extends StatefulWidget {
  const NovelAiPage({super.key, required this.novel});

  final NovelItem novel;

  @override
  State<NovelAiPage> createState() => _NovelAiPageState();
}

class _NovelAiPageState extends State<NovelAiPage> {
  late List<NovelCharacterCard> _cards;
  late List<NovelContinuation> _continuations;
  final _paragraphController = TextEditingController();
  bool _generatingCards = false;
  bool _generatingContinuation = false;
  String _note = '';

  String get _bookKey => widget.novel.storageKey;

  @override
  void initState() {
    super.initState();
    _cards = NovelCharacterCardStore.cardsFor(_bookKey);
    _continuations = NovelContinuationStore.forBook(_bookKey);
  }

  @override
  void dispose() {
    _paragraphController.dispose();
    super.dispose();
  }

  Future<void> _generateCards() async {
    if (!AiTextClient.configured) {
      setState(
        () => _note = S.t(
          '未配置 AI 接口：先在详情页前情提要里填写接口，'
          '或手动添加角色卡',
        ),
      );
      return;
    }
    setState(() {
      _generatingCards = true;
      _note = '';
    });
    final cards = await NovelCharacterCardStore.generate(
      title: widget.novel.title,
      intro: widget.novel.intro,
    );
    if (!mounted) return;
    if (cards == null) {
      setState(() {
        _generatingCards = false;
        _note = S.t('生成失败或简介里提取不到角色，可手动添加');
      });
      return;
    }
    await NovelCharacterCardStore.saveCards(_bookKey, cards);
    if (!mounted) return;
    setState(() {
      _generatingCards = false;
      _cards = cards;
    });
  }

  Future<void> _editCard([NovelCharacterCard? existing]) async {
    final nameController = TextEditingController(text: existing?.name ?? '');
    final roleController = TextEditingController(text: existing?.role ?? '');
    final descController = TextEditingController(
      text: existing?.description ?? '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(existing == null ? S.t('添加角色卡') : S.t('编辑角色卡')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: InputDecoration(labelText: S.t('姓名')),
            ),
            TextField(
              controller: roleController,
              decoration: InputDecoration(labelText: S.t('身份/定位')),
            ),
            TextField(
              controller: descController,
              maxLines: 3,
              decoration: InputDecoration(labelText: S.t('一句话介绍')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (saved != true || nameController.text.trim().isEmpty) return;
    final card = NovelCharacterCard(
      name: nameController.text.trim(),
      role: roleController.text.trim(),
      description: descController.text.trim(),
    );
    final next = [..._cards];
    if (existing == null) {
      next.add(card);
    } else {
      final index = next.indexOf(existing);
      if (index >= 0) next[index] = card;
    }
    await NovelCharacterCardStore.saveCards(_bookKey, next);
    if (mounted) setState(() => _cards = next);
  }

  Future<void> _deleteCard(NovelCharacterCard card) async {
    final next = [
      for (final c in _cards)
        if (c != card) c,
    ];
    await NovelCharacterCardStore.saveCards(_bookKey, next);
    if (mounted) setState(() => _cards = next);
  }

  Future<void> _generateContinuation() async {
    final paragraph = _paragraphController.text.trim();
    if (paragraph.isEmpty) {
      setState(() => _note = S.t('先粘贴要续写的段落'));
      return;
    }
    if (!AiTextClient.configured) {
      setState(() => _note = S.t('未配置 AI 接口：先在详情页前情提要里填写接口'));
      return;
    }
    setState(() {
      _generatingContinuation = true;
      _note = '';
    });
    final text = await NovelContinuationStore.generate(
      title: widget.novel.title,
      paragraph: paragraph,
    );
    if (!mounted) return;
    if (text == null) {
      setState(() {
        _generatingContinuation = false;
        _note = S.t('续写失败，请检查接口后重试');
      });
      return;
    }
    final item = NovelContinuation(
      id: '${DateTime.now().millisecondsSinceEpoch}',
      bookKey: _bookKey,
      bookTitle: widget.novel.title,
      sourceText: paragraph,
      text: text,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await NovelContinuationStore.add(item);
    if (!mounted) return;
    setState(() {
      _generatingContinuation = false;
      _continuations = NovelContinuationStore.forBook(_bookKey);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: AppBar(title: Text(S.t('角色卡与续写'))),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.novel.title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_note, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    S.t('角色卡'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _generatingCards ? null : _generateCards,
                  icon: _generatingCards
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(AnikumoIcons.auto_awesome_rounded),
                  label: Text(S.t('AI 生成')),
                ),
                TextButton.icon(
                  onPressed: () => _editCard(),
                  icon: const Icon(AnikumoIcons.add_rounded),
                  label: Text(S.t('手动添加')),
                ),
              ],
            ),
            if (_cards.isEmpty)
              Text(S.t('还没有角色卡'), style: theme.textTheme.bodySmall)
            else
              for (final card in _cards)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        card.name.isEmpty ? '?' : card.name.characters.first,
                      ),
                    ),
                    title: Text(card.name),
                    subtitle: Text(
                      [
                        if (card.role.isNotEmpty) card.role,
                        if (card.description.isNotEmpty) card.description,
                      ].join('\n'),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: S.t('编辑'),
                          icon: const Icon(AnikumoIcons.edit_outlined),
                          onPressed: () => _editCard(card),
                        ),
                        IconButton(
                          tooltip: S.t('删除'),
                          icon: const Icon(AnikumoIcons.delete_outline_rounded),
                          onPressed: () => _deleteCard(card),
                        ),
                      ],
                    ),
                  ),
                ),
            const Divider(height: 40),
            Text(
              S.t('AI 续写'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _paragraphController,
              minLines: 3,
              maxLines: 6,
              decoration: InputDecoration(
                labelText: S.t('要续写的段落'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _generatingContinuation ? null : _generateContinuation,
              icon: _generatingContinuation
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(AnikumoIcons.auto_awesome_rounded),
              label: Text(S.t('生成续写并保存')),
            ),
            const SizedBox(height: 16),
            Text(
              S.t('续写本'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_continuations.isEmpty)
              Text(S.t('还没有续写'), style: theme.textTheme.bodySmall)
            else
              for (final item in _continuations)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          item.text,
                          style: theme.textTheme.bodyMedium,
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () async {
                              await NovelContinuationStore.remove(item.id);
                              if (mounted) {
                                setState(() {
                                  _continuations =
                                      NovelContinuationStore.forBook(_bookKey);
                                });
                              }
                            },
                            child: Text(S.t('删除')),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
