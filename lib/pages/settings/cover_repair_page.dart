import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/pages/manga/manga_widgets.dart';
import 'package:anikumo/pages/novel/novel_widgets.dart';
import 'package:anikumo/services/ai/ai_text_client.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/library/cover_repair.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import '../../utils/error_message.dart';

/// B356 (#32): AI cover repair. Candidates are collected
/// novels/manga whose cover is missing or a placeholder
/// (plus anything already repaired, for reverting). With
/// no AI endpoint configured the local placeholder cover
/// is generated instead and labelled as such.
class _Candidate {
  const _Candidate({
    required this.key,
    required this.title,
    required this.coverUrl,
    required this.isNovel,
    this.author = '',
    this.kind = '',
  });

  final String key;
  final String title;
  final String coverUrl;
  final bool isNovel;
  final String author;
  final String kind;
}

class CoverRepairPage extends StatefulWidget {
  const CoverRepairPage({super.key});

  @override
  State<CoverRepairPage> createState() => _CoverRepairPageState();
}

class _CoverRepairPageState extends State<CoverRepairPage> {
  final Set<String> _busy = {};

  List<_Candidate> _candidates() {
    final repaired = CoverRepairStore.load();
    final seen = <String>{};
    final out = <_Candidate>[];
    void add(_Candidate candidate) {
      if (!seen.add(candidate.key)) return;
      if (coverNeedsRepair(candidate.coverUrl) ||
          repaired.containsKey(candidate.key)) {
        out.add(candidate);
      }
    }

    for (final book in [
      ...NovelLibraryStore.loadFavorites(),
      for (final p in NovelLibraryStore.loadProgressList()) p.item,
    ]) {
      if (book.title.isEmpty) continue;
      add(
        _Candidate(
          key: 'novel:${book.storageKey}',
          title: book.title,
          coverUrl: book.coverUrl,
          isNovel: true,
          author: book.author,
          kind: book.kind,
        ),
      );
    }
    for (final fav in MangaLibraryStore.loadFavorites()) {
      add(
        _Candidate(
          key: 'manga:${fav.source}:${fav.id}',
          title: fav.title,
          coverUrl: fav.coverUrl,
          isNovel: false,
        ),
      );
    }
    for (final progress in MangaLibraryStore.loadProgressList()) {
      add(
        _Candidate(
          key: 'manga:${progress.mangaSource}:${progress.mangaId}',
          title: progress.mangaTitle,
          coverUrl: progress.coverUrl,
          isNovel: false,
        ),
      );
    }
    return out;
  }

  Future<void> _repair(_Candidate candidate) async {
    setState(() => _busy.add(candidate.key));
    try {
      final entry = await CoverRepairStore.repair(
        key: candidate.key,
        title: candidate.title,
        author: candidate.author,
        kind: candidate.kind,
      );
      if (mounted) {
        AnikumoDialog.showToast(
          message: entry.source == CoverRepairSource.ai
              ? S.t('AI 封面已生成并缓存')
              : S.t('未配置 AI 生图，已生成本地占位封面'),
        );
      }
    } catch (e) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.f('封面修复失败：{}', [friendlyError(e)]));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(candidate.key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final candidates = _candidates();
    return SettingsDetailScaffold(
      title: Text(S.t('AI 封面修复')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              AiTextClient.configured
                  ? S.t('无封面或占位封面的作品可用你配置的 AI 接口生成替代封面，本地缓存，不覆盖原数据，可随时换回。')
                  : S.t(
                      '尚未配置 AI 接口：将生成本地占位封面（渐变+书名），配置 AI 后可重新生成。原数据不覆盖，可随时换回。',
                    ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (candidates.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 48, 16, 16),
              child: Text(
                S.t('收藏的小说与漫画封面都正常，没有需要修复的'),
                textAlign: TextAlign.center,
              ),
            ),
          for (final candidate in candidates) _row(context, candidate),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, _Candidate candidate) {
    final entry = CoverRepairStore.entryOf(candidate.key);
    final busy = _busy.contains(candidate.key);
    return ListTile(
      leading: candidate.isNovel
          ? NovelCover(
              url: candidate.coverUrl,
              width: 42,
              height: 56,
              repairKey: candidate.key,
              repairTitle: candidate.title,
            )
          : MangaCover(
              url: candidate.coverUrl,
              width: 42,
              height: 56,
              repairKey: candidate.key,
            ),
      title: Text(
        candidate.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        entry == null
            ? S.t('封面缺失或为占位图')
            : entry.source == CoverRepairSource.ai
            ? S.t('已修复：AI 生成封面（本地缓存）')
            : S.t('已修复：本地占位封面'),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entry != null)
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      await CoverRepairStore.revert(candidate.key);
                      if (mounted) setState(() {});
                    },
              child: Text(S.t('换回原图')),
            ),
          FilledButton(
            onPressed: busy ? null : () => _repair(candidate),
            child: busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(entry == null ? S.t('修复封面') : S.t('重新生成')),
          ),
        ],
      ),
    );
  }
}
