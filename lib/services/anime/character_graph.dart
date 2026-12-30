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
  // B377: leads first so a capped / collapsed graph keeps
  // the characters that matter (stable within a rank).
  final ordered = [...characters]
    ..sort((a, b) {
      final byRank = characterRelationRank(
        a.relation,
      ).compareTo(characterRelationRank(b.relation));
      return byRank != 0
          ? byRank
          : characters.indexOf(a).compareTo(characters.indexOf(b));
    });
  for (final character in ordered.take(maxCharacters)) {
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

/// Relation priority: leads ring closest / survive caps.
int characterRelationRank(String relation) => switch (relation.trim()) {
  '主角' => 0,
  '配角' => 1,
  '客串' => 3,
  _ => 2,
};

/// B377 layout result: positions plus per-node box sizes so
/// the page renders exactly the geometry the layout spaced
/// for (labels included), instead of fixed diameters that
/// overflowed the canvas edge.
class CharacterGraphLayout {
  const CharacterGraphLayout({
    required this.positions,
    required this.diameters,
    required this.labelWidths,
    required this.size,
  });

  final Map<String, (double, double)> positions;

  /// Node box diameter (avatar is drawn inside it).
  final Map<String, double> diameters;

  /// Label box width; labels ellipsize inside it.
  final Map<String, double> labelWidths;
  final double size;
}

/// Initial fit for the graph canvas inside a viewport:
/// uniform [scale] showing the whole canvas, translated so
/// the subject sits at the viewport center. B377: the page
/// previously opened at scale 1 on a 900px canvas, so on a
/// phone only the top-left crop showed and the center
/// subject was off-screen right.
({double scale, double tx, double ty}) characterGraphFit({
  required double canvas,
  required double viewportWidth,
  required double viewportHeight,
}) {
  if (canvas <= 0 || viewportWidth <= 0 || viewportHeight <= 0) {
    return (scale: 1, tx: 0, ty: 0);
  }
  final scale = math.min(viewportWidth, viewportHeight) / canvas * 0.98;
  return (
    scale: scale,
    tx: (viewportWidth - canvas * scale) / 2,
    ty: (viewportHeight - canvas * scale) / 2,
  );
}

double _ringDiameter(double radius, int count, double min, double max) {
  if (count <= 1) return max;
  final arc = 2 * math.pi * radius / count;
  return (arc * 0.72).clamp(min, max);
}

/// Spreads desired angles (radians, any range) so neighbours
/// keep at least [minGap], preserving circular order. Works
/// in the frame starting at the largest existing gap so the
/// wrap-around seam is where there is room.
List<double> _spreadAngles(List<double> desired, double minGap) {
  final n = desired.length;
  if (n <= 1) return [...desired];
  final order = [for (var i = 0; i < n; i++) i]
    ..sort((a, b) => desired[a].compareTo(desired[b]));
  final sorted = [for (final i in order) desired[i] % (2 * math.pi)];
  // Rotate so the largest gap is the seam.
  var seam = 0;
  var largest = -1.0;
  for (var i = 0; i < n; i++) {
    final gap = (sorted[(i + 1) % n] - sorted[i]) % (2 * math.pi);
    if (gap > largest) {
      largest = gap;
      seam = (i + 1) % n;
    }
  }
  final frame = [
    for (var k = 0; k < n; k++)
      sorted[(seam + k) % n] + ((seam + k) ~/ n) * 2 * math.pi,
  ];
  final origin = frame.first;
  for (var k = 1; k < n; k++) {
    if (frame[k] < frame[k - 1] + minGap) frame[k] = frame[k - 1] + minGap;
  }
  // If the spread overflowed the circle, compress evenly
  // around the same origin (order preserved).
  if (frame.last - origin > 2 * math.pi - minGap) {
    final step = 2 * math.pi / n;
    for (var k = 0; k < n; k++) {
      frame[k] = origin + step * k;
    }
  }
  final result = List<double>.filled(n, 0);
  for (var k = 0; k < n; k++) {
    result[order[(seam + k) % n]] = frame[k];
  }
  return result;
}

/// Deterministic concentric layout in a [size]×[size]
/// canvas (B377 rework): subject dead center, characters on
/// one or two rings by count (leads innermost), actors on
/// the outer ring(s) near the mean angle of the characters
/// they voice. Ring radii leave room for the widest label
/// box, so no node or label crosses the canvas edge, and
/// node diameters shrink as rings get crowded.
CharacterGraphLayout layoutCharacterGraphDetailed(
  CharacterGraph graph, {
  double size = 900,
}) {
  final center = size / 2;
  // Widest label box is 96; keep its half plus slack inside.
  final maxRadius = center - 64;
  final positions = <String, (double, double)>{'subject': (center, center)};
  final diameters = <String, double>{'subject': 104};
  final labelWidths = <String, double>{'subject': 112};

  final characters =
      [
        for (final node in graph.nodes)
          if (node.kind == GraphNodeKind.character) node,
      ]..sort(
        (a, b) => characterRelationRank(
          a.relation,
        ).compareTo(characterRelationRank(b.relation)),
      );
  final actors = [
    for (final node in graph.nodes)
      if (node.kind == GraphNodeKind.actor) node,
  ];
  final hasActors = actors.isNotEmpty;

  // Character rings: split into two once one ring would be
  // crowded; inner ring holds the higher-priority share.
  final twoCharRings = characters.length > 12;
  final innerCount = twoCharRings
      ? (characters.length * 0.42).ceil()
      : characters.length;
  final charRings = <(List<GraphNode>, double)>[
    if (twoCharRings) ...[
      (
        characters.sublist(0, innerCount),
        maxRadius * (hasActors ? 0.40 : 0.56),
      ),
      (characters.sublist(innerCount), maxRadius * (hasActors ? 0.68 : 0.97)),
    ] else
      (
        characters,
        maxRadius *
            switch (characters.length) {
              <= 4 => 0.42,
              <= 8 => hasActors ? 0.60 : 0.72,
              _ => hasActors ? 0.68 : 0.97,
            },
      ),
  ];

  final angles = <String, double>{};
  for (var ring = 0; ring < charRings.length; ring++) {
    final (nodes, radius) = charRings[ring];
    final diameter = _ringDiameter(radius, nodes.length, 46, 88);
    for (var i = 0; i < nodes.length; i++) {
      // Outer ring staggered half a step against the inner.
      final angle =
          -math.pi / 2 +
          2 * math.pi * (i + (ring == 1 ? 0.5 : 0)) / nodes.length;
      angles[nodes[i].id] = angle;
      positions[nodes[i].id] = (
        center + math.cos(angle) * radius,
        center + math.sin(angle) * radius,
      );
      diameters[nodes[i].id] = diameter;
      labelWidths[nodes[i].id] = (diameter * 1.3).clamp(68, 96);
    }
  }

  if (hasActors) {
    // Desired angle = circular mean of voiced characters.
    final desired = <double>[];
    for (final actor in actors) {
      var sinSum = 0.0;
      var cosSum = 0.0;
      for (final edge in graph.edges) {
        if (edge.to != actor.id) continue;
        final angle = angles[edge.from];
        if (angle == null) continue;
        sinSum += math.sin(angle);
        cosSum += math.cos(angle);
      }
      desired.add(math.atan2(sinSum, cosSum));
    }
    // Two actor rings once one ring crowds; alternate by
    // sorted angle so neighbours sit on different rings.
    final twoActorRings = actors.length > 16;
    final spread = _spreadAngles(
      desired,
      twoActorRings
          ? math.pi / actors.length
          : 2 * math.pi / actors.length * 0.92,
    );
    final sortedIdx = [for (var i = 0; i < actors.length; i++) i]
      ..sort((a, b) => spread[a].compareTo(spread[b]));
    final ringOf = List<int>.filled(actors.length, 0);
    if (twoActorRings) {
      for (var k = 0; k < sortedIdx.length; k++) {
        ringOf[sortedIdx[k]] = k % 2;
      }
    }
    for (var i = 0; i < actors.length; i++) {
      final radius = maxRadius * (ringOf[i] == 0 ? 0.97 : 0.83);
      final perRing = twoActorRings
          ? (actors.length / 2).ceil()
          : actors.length;
      final diameter = _ringDiameter(radius, perRing, 42, 66);
      positions[actors[i].id] = (
        center + math.cos(spread[i]) * radius,
        center + math.sin(spread[i]) * radius,
      );
      diameters[actors[i].id] = diameter;
      labelWidths[actors[i].id] = (diameter * 1.35).clamp(64, 88);
    }
  }

  return CharacterGraphLayout(
    positions: positions,
    diameters: diameters,
    labelWidths: labelWidths,
    size: size,
  );
}

/// Positions-only view kept for existing callers/tests.
Map<String, (double, double)> layoutCharacterGraph(
  CharacterGraph graph, {
  double size = 900,
}) => layoutCharacterGraphDetailed(graph, size: size).positions;
