import 'dart:math' as math;

import 'package:anikumo/modules/characters/character_item.dart';

/// Batch 333 (#29): 角色关系图 data assembly + layout.
///
/// Bangumi exposes a character's relation to the subject
/// （主角/配角/…) and its voice actors, but no direct
/// character↔character relation edges. The graph therefore
/// shows what is real: subject → character (relation
/// label), character → voice actor （配音）, and shared
/// actors naturally bridge characters. When no character
/// has actor data the graph degrades to a plain character
/// ring and the page says so.

enum GraphNodeKind { subject, character, actor }

class GraphNode {
  const GraphNode({
    required this.id,
    required this.label,
    required this.kind,
    this.characterId = 0,
    this.actorId = 0,
    this.relation = '',
    this.imageUrl = '',
  });

  final String id;
  final String label;
  final GraphNodeKind kind;
  final int characterId;

  /// Bangumi person id for actor nodes (0 = unknown).
  final int actorId;
  final String relation;
  final String imageUrl;
}

class GraphEdge {
  const GraphEdge({required this.from, required this.to, this.label = ''});

  final String from;
  final String to;
  final String label;
}

class CharacterGraph {
  const CharacterGraph({
    required this.nodes,
    required this.edges,
    required this.hasActorEdges,
  });

  final List<GraphNode> nodes;
  final List<GraphEdge> edges;

  /// False when no character carries actor data — the page
  /// then notes the degradation instead of inventing links.
  final bool hasActorEdges;

  bool get isEmpty => nodes.length <= 1;
}

/// Builds the graph for one subject. Characters are capped
/// at [maxCharacters] so the canvas stays readable; actors
/// are deduplicated by id (falling back to name).
CharacterGraph buildCharacterGraph({
  required String subjectTitle,
  required List<CharacterItem> characters,
  int maxCharacters = 24,
}) {
  final nodes = <GraphNode>[
    GraphNode(id: 'subject', label: subjectTitle, kind: GraphNodeKind.subject),
  ];
  final edges = <GraphEdge>[];
  final seenActors = <String>{};
  var hasActorEdges = false;
  for (final character in characters.take(maxCharacters)) {
    final nodeId = 'c${character.id}';
    final nameCn = character.info.nameCn;
    nodes.add(
      GraphNode(
        id: nodeId,
        label: nameCn.isNotEmpty ? nameCn : character.name,
        kind: GraphNodeKind.character,
        characterId: character.id,
        relation: character.relation,
        imageUrl: character.avator.grid,
      ),
    );
    edges.add(
      GraphEdge(from: 'subject', to: nodeId, label: character.relation),
    );
    for (final actor in character.actorList) {
      final actorKey = actor.id != 0 ? 'a${actor.id}' : 'an:${actor.name}';
      if (seenActors.add(actorKey)) {
        nodes.add(
          GraphNode(
            id: actorKey,
            label: actor.name,
            kind: GraphNodeKind.actor,
            actorId: actor.id,
            imageUrl: actor.avator.grid,
          ),
        );
      }
      edges.add(GraphEdge(from: nodeId, to: actorKey, label: '配音'));
      hasActorEdges = true;
    }
  }
  return CharacterGraph(
    nodes: nodes,
    edges: edges,
    hasActorEdges: hasActorEdges,
  );
}

/// Deterministic radial layout in a [size]×[size] canvas:
/// subject at the center, characters on the inner ring,
/// actors on the outer ring (each actor placed at the mean
/// angle of the characters it voices, nudged apart when
/// angles collide). Returns node id → (x, y).
Map<String, (double, double)> layoutCharacterGraph(
  CharacterGraph graph, {
  double size = 900,
}) {
  final center = size / 2;
  final positions = <String, (double, double)>{'subject': (center, center)};
  final characters = [
    for (final node in graph.nodes)
      if (node.kind == GraphNodeKind.character) node,
  ];
  final angles = <String, double>{};
  for (var i = 0; i < characters.length; i++) {
    final angle = -math.pi / 2 + 2 * math.pi * i / characters.length;
    angles[characters[i].id] = angle;
    positions[characters[i].id] = (
      center + math.cos(angle) * size * 0.30,
      center + math.sin(angle) * size * 0.30,
    );
  }
  // Actor angle = circular mean of its characters' angles.
  final actorAngles = <String, List<double>>{};
  for (final edge in graph.edges) {
    final angle = angles[edge.from];
    if (angle != null && edge.to != 'subject') {
      actorAngles.putIfAbsent(edge.to, () => []).add(angle);
    }
  }
  final placed = <double>[];
  for (final node in graph.nodes) {
    if (node.kind != GraphNodeKind.actor) continue;
    final list = actorAngles[node.id] ?? const [0.0];
    var sinSum = 0.0;
    var cosSum = 0.0;
    for (final angle in list) {
      sinSum += math.sin(angle);
      cosSum += math.cos(angle);
    }
    var angle = math.atan2(sinSum, cosSum);
    // Nudge away from already-placed actors.
    var guard = 0;
    while (placed.any((p) => (p - angle).abs() < 0.16) && guard++ < 40) {
      angle += 0.16;
    }
    placed.add(angle);
    positions[node.id] = (
      center + math.cos(angle) * size * 0.46,
      center + math.sin(angle) * size * 0.46,
    );
  }
  return positions;
}
