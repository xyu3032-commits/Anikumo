import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/pages/novel/novel_widgets.dart';
import 'package:anikumo/services/novel/novel_cabinets.dart';
import 'package:anikumo/bean/widget/offline_mode_banner.dart';
import 'package:anikumo/services/download/offline_mode.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/novel/novel_downloads.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/novel/novel_shelf_tags.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// Batch 124: the novel 书柜 tab — the novel-zone counterpart
/// of the manga cabinets. The user's collected and in-progress
/// novels live here, organized into cabinets they can name
/// and add; long-press a book to move it between cabinets.
class NovelCabinetsTab extends StatefulWidget {
  const NovelCabinetsTab({super.key});

  @override
  State<NovelCabinetsTab> createState() => _NovelCabinetsTabState();
}

class _NovelCabinetsTabState extends State<NovelCabinetsTab> {
  // B356 (#31): genre/status/tag filters + batch tagging.
  String? _genreFilter;
  NovelShelfStatus? _statusFilter;
  String? _tagFilter;
  bool _selecting = false;
  final Set<String> _selected = {};
  Set<String> _downloadedBooks = const {};

  @override
  void initState() {
    super.initState();
    NovelCabinets.revision.addListener(_refresh);
    NovelLibraryStore.revision.addListener(_refresh);
    NovelShelfTags.revision.addListener(_refresh);
    PrivacySpace.revision.addListener(_refresh);
    PrivacyGate.guestRevision.addListener(_refresh);
    NovelDownloadStore.loadIndex().then((entries) {
      if (mounted) {
        setState(() => _downloadedBooks = {
          for (final e in entries) '${e.source}::${e.bookUrl}',
        });
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
    NovelCabinets.revision.removeListener(_refresh);
    NovelLibraryStore.revision.removeListener(_refresh);
    NovelShelfTags.revision.removeListener(_refresh);
    PrivacySpace.revision.removeListener(_refresh);
    PrivacyGate.guestRevision.removeListener(_refresh);
    super.dispose();
  }

  String _statusLabel(NovelShelfStatus status) => S.t(switch (status) {
    NovelShelfStatus.reading => '在读',
    NovelShelfStatus.wantToRead => '想读',
    NovelShelfStatus.finished => '已完结',
    NovelShelfStatus.serializing => '连载中',
  });

  List<NovelItem> _filtered(List<NovelItem> books) {
    if (_genreFilter == null && _statusFilter == null && _tagFilter == null) {
      return books;
    }
    final progressKeys = {
      for (final p in NovelLibraryStore.loadProgressList()) p.item.storageKey,
    };
    final favoriteKeys = {
      for (final f in NovelLibraryStore.loadFavorites()) f.storageKey,
    };
    final tags = NovelShelfTags.load();
    return [
      for (final book in books)
        if (shelfBookMatches(
          book,
          genre: _genreFilter,
          status: _statusFilter,
          tag: _tagFilter,
          hasProgress: progressKeys.contains(book.storageKey),
          isFavorite: favoriteKeys.contains(book.storageKey),
          bookTags: tags[book.storageKey] ?? const [],
        ))
          book,
    ];
  }

  Future<void> _batchTag({required bool remove}) async {
    if (_selected.isEmpty) return;
    final controller = TextEditingController();
    final tag = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(remove ? S.t('批量移除标签') : S.t('批量打标签')),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: novelShelfMaxTagLength,
          decoration: InputDecoration(hintText: S.t('标签名')),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(S.t('确定')),
          ),
        ],
      ),
    );
    if (tag == null || tag.trim().isEmpty) return;
    if (remove) {
      await NovelShelfTags.removeFrom(_selected, tag);
    } else {
      await NovelShelfTags.applyTo(_selected, tag);
    }
    if (mounted) {
      AnikumoDialog.showToast(
        message: S.f('已处理 {} 本书的标签「{}」（{}）', [
          _selected.length,
          tag.trim(),
          remove ? S.t('移除') : S.t('打上'),
        ]),
      );
      setState(() {
        _selecting = false;
        _selected.clear();
      });
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  List<NovelItem> _universe() {
    // B375: progress books were leaking hidden novels
    // back in; guest mode empties the cabinet entirely.
    if (PrivacyGate.guestMode) return const [];
    final hidden = PrivacySpace.hiddenChecker();
    final books = NovelCabinets.universe(
      favorites: NovelLibraryStore.loadFavorites()
          .where((n) => !hidden('novel:${n.storageKey}'))
          .toList(),
      progressBooks: [
        for (final progress in NovelLibraryStore.loadProgressList())
          if (!hidden('novel:${progress.item.storageKey}')) progress.item,
      ],
    );
    return [
      for (final book in books)
        if (OfflineMode.visible(
          offline: OfflineMode.enabled,
          downloaded: _downloadedBooks.contains(book.storageKey),
        ))
          book,
    ];
  }

  Future<String?> _nameDialog({
    required String title,
    String initial = '',
    required String confirmLabel,
  }) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 20,
          decoration: InputDecoration(hintText: S.t('柜子名称')),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  Future<void> _createCabinet() async {
    final name = await _nameDialog(title: S.t('新建柜子'), confirmLabel: S.t('创建'));
    if (name == null) return;
    await NovelCabinets.create(name);
    if (mounted) {
      AnikumoDialog.showToast(message: S.t('已创建柜子'));
    }
  }

  Future<void> _renameCabinet(NovelCabinet cabinet) async {
    final name = await _nameDialog(
      title: S.t('重命名柜子'),
      initial: cabinet.name,
      confirmLabel: S.t('保存'),
    );
    if (name == null) return;
    await NovelCabinets.rename(cabinet.id, name);
  }

  Future<void> _deleteCabinet(NovelCabinet cabinet) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('删除柜子')),
        content: Text(S.f('确定要删除《{}》吗？柜子里的小说会回到默认柜子，不会被删除。', [cabinet.name])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await NovelCabinets.delete(cabinet.id);
  }

  Future<void> _moveBook(NovelItem book) async {
    final current = NovelCabinets.cabinetIdOf(book.storageKey);
    final target = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    S.f('把《{}》移动到', [book.title]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                for (final cabinet in NovelCabinets.cabinets())
                  ListTile(
                    leading: Icon(
                      cabinet.id == current
                          ? AnikumoIcons.check_circle_rounded
                          : AnikumoIcons.library_books_outlined,
                    ),
                    title: Text(
                      cabinet.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(sheetContext, cabinet.id),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (target == null || target == current) return;
    await NovelCabinets.assign(book.storageKey, target);
    if (mounted) {
      AnikumoDialog.showToast(message: S.t('已移动'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allBooks = _universe();
    final books = _filtered(allBooks);
    final cabinets = NovelCabinets.cabinets();
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OfflineModeBanner(onChanged: () => setState(() {})),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(S.t('书柜'), style: theme.textTheme.headlineSmall),
                Text(
                  S.t('我的小说'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (allBooks.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() {
                      _selecting = !_selecting;
                      _selected.clear();
                    }),
                    child: Text(_selecting ? S.t('完成') : S.t('批量标签')),
                  ),
                FilledButton.icon(
                  onPressed: _createCabinet,
                  icon: const Icon(AnikumoIcons.add_rounded, size: 18),
                  label: Text(S.t('新建柜子')),
                ),
              ],
            ),
          ),
          if (allBooks.isNotEmpty) _buildFilterChips(context, allBooks),
          Expanded(
            child: allBooks.isEmpty
                ? _buildEmpty(context)
                : books.isEmpty
                ? Center(child: Text(S.t('没有符合筛选的小说')))
                : ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      for (final cabinet in cabinets)
                        _buildSection(context, cabinet, books),
                    ],
                  ),
          ),
          if (_selecting)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(S.f('已选 {} 本', [_selected.length])),
                    TextButton(
                      onPressed: _selected.isEmpty
                          ? null
                          : () => _batchTag(remove: true),
                      child: Text(S.t('移除标签')),
                    ),
                    FilledButton(
                      onPressed: _selected.isEmpty
                          ? null
                          : () => _batchTag(remove: false),
                      child: Text(S.t('打标签')),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterChips(BuildContext context, List<NovelItem> allBooks) {
    final genres = shelfGenres(allBooks);
    final tags = NovelShelfTags.allTags();
    Widget chip(String label, bool selected, VoidCallback onTap) {
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: FilterChip(
          label: Text(label),
          selected: selected,
          onSelected: (_) => onTap(),
        ),
      );
    }

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          chip(
            S.t('全部'),
            _genreFilter == null && _statusFilter == null && _tagFilter == null,
            () => setState(() {
              _genreFilter = null;
              _statusFilter = null;
              _tagFilter = null;
            }),
          ),
          for (final status in NovelShelfStatus.values)
            chip(_statusLabel(status), _statusFilter == status, () {
              setState(
                () => _statusFilter = _statusFilter == status ? null : status,
              );
            }),
          for (final genre in genres)
            chip(genre, _genreFilter == genre, () {
              setState(
                () => _genreFilter = _genreFilter == genre ? null : genre,
              );
            }),
          for (final tag in tags)
            chip('#$tag', _tagFilter == tag, () {
              setState(() => _tagFilter = _tagFilter == tag ? null : tag);
            }),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AnikumoIcons.library_books_outlined,
              size: 56,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(S.t('书柜还是空的')),
            const SizedBox(height: 8),
            Text(
              S.t('收藏或开始阅读的小说会自动放进默认柜子，\n你也可以新建柜子，把书分类放好。'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection(
    BuildContext context,
    NovelCabinet cabinet,
    List<NovelItem> allBooks,
  ) {
    final theme = Theme.of(context);
    final books = NovelCabinets.booksIn(cabinet.id, allBooks);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 8, 6),
          child: Row(
            children: [
              Icon(
                AnikumoIcons.shelves,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  cabinet.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                S.f('{} 本', [books.length]),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (cabinet.id != NovelCabinets.defaultId)
                PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'rename') {
                      _renameCabinet(cabinet);
                    } else if (value == 'delete') {
                      _deleteCabinet(cabinet);
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(value: 'rename', child: Text(S.t('重命名'))),
                    PopupMenuItem(value: 'delete', child: Text(S.t('删除柜子'))),
                  ],
                ),
            ],
          ),
        ),
        if (books.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              S.t('这个柜子还是空的 — 长按任意一本小说可以把它移动到这里。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final book in books)
            ListTile(
              onTap: () {
                if (_selecting) {
                  setState(() {
                    if (!_selected.remove(book.storageKey)) {
                      _selected.add(book.storageKey);
                    }
                  });
                } else {
                  openNovelDetail(context, book);
                }
              },
              onLongPress: _selecting ? null : () => _moveBook(book),
              leading: _selecting
                  ? Checkbox(
                      value: _selected.contains(book.storageKey),
                      onChanged: (_) => setState(() {
                        if (!_selected.remove(book.storageKey)) {
                          _selected.add(book.storageKey);
                        }
                      }),
                    )
                  : NovelCover(
                      url: book.coverUrl,
                      width: 42,
                      height: 56,
                      repairKey: 'novel:${book.storageKey}',
                      repairTitle: book.title,
                    ),
              title: Text(
                book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (book.author.isNotEmpty) book.author,
                  if (book.lastChapter.isNotEmpty) book.lastChapter,
                  for (final tag in NovelShelfTags.tagsOf(book.storageKey))
                    '#$tag',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(
                AnikumoIcons.chevron_right_rounded,
                size: 18,
              ),
            ),
      ],
    );
  }
}
