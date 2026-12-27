import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/notes/watch_notes.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 313 (#21): all watch/read notes, grouped by
/// work, searchable, exportable as plain text. Tapping
/// a playback note only shows its locator here — the
/// jump-back happens in the player sheet where the
/// seek target exists.
class WatchNotesPage extends StatefulWidget {
  const WatchNotesPage({super.key});

  @override
  State<WatchNotesPage> createState() => _WatchNotesPageState();
}

class _WatchNotesPageState extends State<WatchNotesPage> {
  String _query = '';

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('观看笔记'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final notes = WatchNotes.sorted(
      WatchNotes.search(WatchNotes.all(), _query),
    );
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: theme.scaffoldBackgroundColor,
            appBar: AppBar(
              title: Text(S.t('观看笔记')),
              actions: [
                IconButton(
                  tooltip: S.t('导出笔记'),
                  icon: const Icon(AnikumoIcons.ios_share_rounded),
                  onPressed: notes.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(
                            ClipboardData(
                              text: WatchNotes.exportText(WatchNotes.all()),
                            ),
                          );
                          if (context.mounted) {
                            AnikumoDialog.showToast(
                              message: S.t('笔记已复制，可粘贴到任意地方'),
                            );
                          }
                        },
                ),
              ],
            ),
            body: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: SearchBar(
                    hintText: S.t('搜索笔记'),
                    leading: const Icon(AnikumoIcons.search_rounded),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
                Expanded(
                  child: notes.isEmpty
                      ? Center(
                          child: Text(
                            S.t('还没有笔记，播放时点笔记按钮记一条'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                          itemCount: notes.length,
                          itemBuilder: (context, index) {
                            final note = notes[index];
                            final showHeader = index == 0 ||
                                notes[index - 1].workKey != note.workKey;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (showHeader)
                                  Padding(
                                    padding:
                                        const EdgeInsets.fromLTRB(2, 14, 2, 6),
                                    child: Text(
                                      note.workTitle,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                Card(
                                  elevation: 0,
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    leading: Icon(
                                      note.zone == 'manga' ||
                                              note.zone == 'novel'
                                          ? AnikumoIcons
                                              .auto_stories_rounded
                                          : AnikumoIcons
                                              .play_circle_outline_rounded,
                                    ),
                                    title: Text(note.text),
                                    subtitle: Text(
                                      '${note.episodeLabel} · ${note.positionLabel}',
                                    ),
                                    trailing: IconButton(
                                      tooltip: S.t('删除'),
                                      icon: const Icon(
                                        AnikumoIcons.delete_outline_rounded,
                                      ),
                                      onPressed: () async {
                                        await WatchNotes.remove(note.id);
                                        if (mounted) setState(() {});
                                      },
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
