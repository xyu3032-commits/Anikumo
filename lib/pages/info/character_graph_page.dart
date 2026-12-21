import 'package:flutter/material.dart';

import 'package:anikumo/modules/characters/character_item.dart';
import 'package:anikumo/pages/info/character_page.dart';
import 'package:anikumo/services/anime/character_graph.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 333 (#29): 角色关系图 — zoomable node graph of a
/// subject's characters and their voice actors. Tapping a
/// character node opens its character page. When the
/// source has no actor data the page says the graph
/// degraded to a character ring.
class CharacterGraphPage extends StatelessWidget {
  const CharacterGraphPage({
    super.key,
    required this.subjectTitle,
    required this.characters,
  });

  final String subjectTitle;
  final List<CharacterItem> characters;

  static const double _canvas = 900;

  @override
  Widget build(BuildContext context) {
    final graph = buildCharacterGraph(
      subjectTitle: subjectTitle,
      characters: characters,
    );
    final positions = layoutCharacterGraph(graph, size: _canvas);
    final byId = {for (final c in characters) c.id: c};
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: ImmersivePalette.ink,
          title: Text(S.t('角色关系图')),
        ),
        body: graph.isEmpty
            ? Center(
                child: Text(
                  S.t('暂无角色信息'),
                  style: const TextStyle(color: ImmersivePalette.muted),
                ),
              )
            : Column(
                children: [
                  if (!graph.hasActorEdges)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Text(
                        S.t('暂无声优关联数据，仅显示角色与作品的关系'),
                        style: const TextStyle(
                          color: ImmersivePalette.muted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  Expanded(
                    child: InteractiveViewer(
                      minScale: 0.4,
                      maxScale: 3,
                      boundaryMargin: const EdgeInsets.all(120),
                      child: SizedBox(
                        width: _canvas,
                        height: _canvas,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _EdgePainter(graph, positions),
                              ),
                            ),
                            for (final node in graph.nodes)
                              _nodeWidget(context, node, positions, byId),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _nodeWidget(
    BuildContext context,
    GraphNode node,
    Map<String, (double, double)> positions,
    Map<int, CharacterItem> byId,
  ) {
    final (x, y) = positions[node.id] ?? (_canvas / 2, _canvas / 2);
    final diameter = switch (node.kind) {
      GraphNodeKind.subject => 96.0,
      GraphNodeKind.character => 72.0,
      GraphNodeKind.actor => 52.0,
    };
    final color = switch (node.kind) {
      GraphNodeKind.subject => ImmersivePalette.accent,
      GraphNodeKind.character => const Color(0xFF8FA8C8),
      GraphNodeKind.actor => const Color(0xFF9DBE9C),
    };
    return Positioned(
      left: x - diameter / 2,
      top: y - diameter / 2,
      width: diameter,
      child: GestureDetector(
        onTap: node.kind == GraphNodeKind.character
            ? () {
                final character = byId[node.characterId];
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CharacterPage(
                      characterID: node.characterId,
                      characterName: node.label,
                      characterRelation: node.relation,
                      actors: character?.actorList ?? const [],
                    ),
                  ),
                );
              }
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: diameter * 0.62,
              height: diameter * 0.62,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.22),
                border: Border.all(color: color, width: 1.6),
                image: node.imageUrl.isNotEmpty
                    ? DecorationImage(
                        image: NetworkImage(node.imageUrl),
                        fit: BoxFit.cover,
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              node.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: ImmersivePalette.ink,
                fontSize: node.kind == GraphNodeKind.actor ? 10 : 11,
              ),
            ),
            if (node.relation.isNotEmpty)
              Text(
                node.relation,
                style: const TextStyle(
                  color: ImmersivePalette.muted,
                  fontSize: 9,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EdgePainter extends CustomPainter {
  _EdgePainter(this.graph, this.positions);

  final CharacterGraph graph;
  final Map<String, (double, double)> positions;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ImmersivePalette.muted.withValues(alpha: 0.35)
      ..strokeWidth = 1.2;
    for (final edge in graph.edges) {
      final from = positions[edge.from];
      final to = positions[edge.to];
      if (from == null || to == null) continue;
      canvas.drawLine(Offset(from.$1, from.$2), Offset(to.$1, to.$2), paint);
    }
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.graph != graph || old.positions != positions;
}
