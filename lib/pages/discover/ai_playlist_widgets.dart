import 'package:flutter/material.dart';

import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_playlist.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// B336 (#35): playlist card rows / section for the AI
/// playlist page. Cards are real-source verified; tapping
/// opens that zone's detail page (wired by the page).
class PlaylistCardRow extends StatelessWidget {
  const PlaylistCardRow({
    super.key,
    required this.card,
    required this.index,
    required this.onTap,
  });

  final AiCard card;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: card.coverUrl.isEmpty
          ? CircleAvatar(child: Text('${index + 1}'))
          : ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.network(
                card.coverUrl,
                width: 40,
                height: 56,
                // B348b: display-size decode for list thumbs.
                cacheWidth: (40 * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                fit: BoxFit.cover,
                // B347: themed placeholder, no white flash.
                loadingBuilder: (context, child, progress) => progress == null
                    ? child
                    : Container(
                        width: 40,
                        height: 56,
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                      ),
                errorBuilder: (_, _, _) =>
                    CircleAvatar(child: Text('${index + 1}')),
              ),
            ),
      title: Text(card.title),
      subtitle: Text(
        [
          S.t(card.zone.label),
          if ((card.score ?? 0) > 0) card.score!.toStringAsFixed(1),
          if (card.reason.isNotEmpty) card.reason,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
      onTap: onTap,
    );
  }
}

class PlaylistSection extends StatelessWidget {
  const PlaylistSection({
    super.key,
    required this.playlist,
    required this.onOpenCard,
    required this.onExport,
    this.onPoster,
    this.onSave,
    this.onDelete,
  });

  final AiPlaylist playlist;
  final void Function(AiCard card) onOpenCard;
  final VoidCallback onExport;
  final VoidCallback? onPoster;
  final VoidCallback? onSave;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                playlist.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (onSave != null)
              IconButton(
                tooltip: S.t('保存片单'),
                onPressed: onSave,
                icon: const Icon(Icons.bookmark_add_outlined),
              ),
            if (onPoster != null)
              IconButton(
                tooltip: S.t('生成分享海报'),
                onPressed: onPoster,
                icon: const Icon(Icons.image_outlined),
              ),
            IconButton(
              tooltip: S.t('导出片单'),
              onPressed: onExport,
              icon: const Icon(Icons.ios_share_outlined),
            ),
            if (onDelete != null)
              IconButton(
                tooltip: S.t('删除片单'),
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        if (playlist.note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(playlist.note),
          ),
        for (var i = 0; i < playlist.cards.length; i++)
          PlaylistCardRow(
            card: playlist.cards[i],
            index: i,
            onTap: () => onOpenCard(playlist.cards[i]),
          ),
      ],
    );
  }
}
