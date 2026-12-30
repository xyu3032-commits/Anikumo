import 'package:flutter/material.dart';

import 'package:anikumo/modules/characters/character_item.dart';
import 'package:anikumo/pages/info/character_page.dart';
import 'package:anikumo/pages/info/person_page.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/anime/character_graph.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 333 (#29): 角色关系图 — zoomable node graph of a
/// subject's characters and their voice actors. Tapping a
/// character node opens its character page. When the
/// source has no actor data the page says the graph
/// degraded to a character ring.
class CharacterGraphPage extends StatefulWidget {
  const CharacterGraphPage({
    super.key,
    required this.subjectTitle,
    required this.characters,
  });

  final String subjectTitle;
  final List<CharacterItem> characters;

  @override
  State<CharacterGraphPage> createState() => _CharacterGraphPageState();
}

class _CharacterGraphPageState extends State<CharacterGraphPage> {
  static const double _canvas = 900;

  /// B377: collapsed graphs show the top characters by
  /// relation priority; expanding reveals the rest.
  static const int _collapsedLimit = 12;
  bool _expanded = false;

  final TransformationController _transform = TransformationController();
  String _fittedSignature = '';

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _resetView(Size viewport) {
    final fit = characterGraphFit(
      canvas: _canvas,
      viewportWidth: viewport.width,
      viewportHeight: viewport.height,
    );
    _transform.value = Matrix4.identity()
      ..translateByDouble(fit.tx, fit.ty, 0, 1)
      ..scaleByDouble(fit.scale, fit.scale, 1, 1);
  }

  // B371 (#19): actor layer can be hidden for a clean
  // character-only ring; choice persists.
  bool _showActors = readSettingOrDefault(
    SettingsKeys.characterGraphShowActors,
  );

  @override
  Widget build(BuildContext context) {
    final full = buildCharacterGraph(
      subjectTitle: widget.subjectTitle,
      characters: widget.characters,
      maxCharacters: _expanded ? 24 : _collapsedLimit,
    );
    final graph = _showActors
        ? full
        : CharacterGraph(
            nodes: [
              for (final n in full.nodes)
                if (n.kind != GraphNodeKind.actor) n,
            ],
            edges: [
              for (final e in full.edges)
                if (e.from == 'subject') e,
            ],
            hasActorEdges: false,
          );
    final layout = layoutCharacterGraphDetailed(graph, size: _canvas);
    final byId = {for (final c in widget.characters) c.id: c};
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
                    child: Row(
                      children: [
                        _legendDot(ImmersivePalette.accent, S.t('作品')),
                        _legendDot(const Color(0xFF8FA8C8), S.t('角色')),
                        if (_showActors)
                          _legendDot(const Color(0xFF9DBE9C), S.t('声优')),
                        const Spacer(),
                        if (widget.characters.length > _collapsedLimit)
                          TextButton(
                            onPressed: () =>
                                setState(() => _expanded = !_expanded),
                            child: Text(
                              _expanded
                                  ? S.t('收起')
                                  : '${S.t('展开')} (${widget.characters.length > 24 ? 24 : widget.characters.length})',
                            ),
                          ),
                        Text(
                          S.t('声优层'),
                          style: const TextStyle(
                            color: ImmersivePalette.muted,
                            fontSize: 12,
                          ),
                        ),
                        Switch(
                          value: _showActors,
                          onChanged: (v) {
                            setState(() => _showActors = v);
                            GStorage.putSetting(
                              SettingsKeys.characterGraphShowActors,
                              v,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final viewport = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        // B377: open fitted to the whole
                        // canvas (subject centered) instead
                        // of scale-1 top-left crop; refit
                        // when the node set changes.
                        final signature =
                            '${graph.nodes.length}|$_showActors|$_expanded|${viewport.width.round()}x${viewport.height.round()}';
                        if (signature != _fittedSignature) {
                          _fittedSignature = signature;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _resetView(viewport);
                          });
                        }
                        final fitScale = characterGraphFit(
                          canvas: _canvas,
                          viewportWidth: viewport.width,
                          viewportHeight: viewport.height,
                        ).scale;
                        return GestureDetector(
                          onDoubleTap: () => _resetView(viewport),
                          child: InteractiveViewer(
                            transformationController: _transform,
                            minScale: fitScale * 0.6,
                            maxScale: 3,
                            boundaryMargin: const EdgeInsets.all(160),
                            child: SizedBox(
                              width: _canvas,
                              height: _canvas,
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: CustomPaint(
                                      painter: _EdgePainter(
                                        graph,
                                        layout.positions,
                                      ),
                                    ),
                                  ),
                                  for (final node in graph.nodes)
                                    _nodeWidget(context, node, layout, byId),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.35),
              border: Border.all(color: color),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(color: ImmersivePalette.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _nodeWidget(
    BuildContext context,
    GraphNode node,
    CharacterGraphLayout layout,
    Map<int, CharacterItem> byId,
  ) {
    final (x, y) = layout.positions[node.id] ?? (_canvas / 2, _canvas / 2);
    final diameter = layout.diameters[node.id] ?? 64;
    final labelWidth = layout.labelWidths[node.id] ?? diameter;
    final color = switch (node.kind) {
      GraphNodeKind.subject => ImmersivePalette.accent,
      GraphNodeKind.character => const Color(0xFF8FA8C8),
      GraphNodeKind.actor => const Color(0xFF9DBE9C),
    };
    return Positioned(
      left: x - labelWidth / 2,
      top: y - diameter * 0.31,
      width: labelWidth,
      child: GestureDetector(
        onTap: node.kind == GraphNodeKind.actor && node.actorId > 0
            ? () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PersonPage(
                    personId: node.actorId,
                    personName: node.label,
                  ),
                ),
              )
            : node.kind == GraphNodeKind.character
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
                        // B376: node avatars display at
                        // diameter*0.62 (<=60dp); decode at
                        // 2x that instead of full size.
                        image: ResizeImage(
                          NetworkImage(node.imageUrl),
                          width: (diameter * 0.62 * 2).round(),
                        ),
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
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
