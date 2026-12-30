import 'package:flutter/widgets.dart';

/// B386 (#40): which edge band a horizontal drag started
/// in, or 0 for the middle (ordinary seek). The bands
/// start [edgeSwipeInnerInset] away from the physical
/// edge so the system back gesture keeps its own strip;
/// only inward swipes count (left band → right =
/// previous episode, right band → left = next).
const double edgeSwipeInnerInset = 16;
const double edgeSwipeBandWidth = 28;
const double edgeSwipeThreshold = 72;

/// B395 (#38): sensitivity multiplier clamped to the
/// slider range; higher = wider band, shorter swipe.
double clampEdgeSwipeSensitivity(double value) =>
    value.isFinite ? value.clamp(0.5, 2.0) : 1.0;

int edgeSwipeBand(double startX, double width, {double sensitivity = 1.0}) {
  final bandWidth = edgeSwipeBandWidth * clampEdgeSwipeSensitivity(sensitivity);
  if (startX >= edgeSwipeInnerInset &&
      startX < edgeSwipeInnerInset + bandWidth) {
    return -1;
  }
  if (startX <= width - edgeSwipeInnerInset &&
      startX > width - edgeSwipeInnerInset - bandWidth) {
    return 1;
  }
  return 0;
}

/// Episode direction for a finished edge drag, or 0
/// when it was too short or swiped outward.
int edgeSwipeDirection(int band, double totalDx, {double sensitivity = 1.0}) {
  final threshold = edgeSwipeThreshold / clampEdgeSwipeSensitivity(sensitivity);
  if (band == -1 && totalDx >= threshold) return -1;
  if (band == 1 && totalDx <= -threshold) return 1;
  return 0;
}

/// B389: a mapped horizontal swipe (左滑 / 右滑) shares
/// the seek drag. It only wins on release when the drag
/// was a fast swipe: at least [horizontalSwipeMinDistance]
/// logical px travelled and at least
/// [horizontalSwipeMinVelocity] px/s release velocity in
/// the same direction. Anything slower / shorter is the
/// ordinary seek drag, unchanged.
///
/// Degradation, by design: while dragging, the seek
/// preview (HUD + preview position) still shows; when a
/// fast mapped swipe triggers, the seek is cancelled on
/// release (preview rolled back, no native seek) and
/// only then the mapped action runs. Edge-band episode
/// swipes (B386) keep precedence where they start, and
/// an unmapped direction never intercepts the drag.
const double horizontalSwipeMinDistance = 64;
const double horizontalSwipeMinVelocity = 800;

/// Swipe direction for a finished horizontal drag:
/// -1 finger moved left, +1 right, 0 not a fast swipe.
int horizontalSwipeDirection(double totalDx, double velocity) {
  if (totalDx <= -horizontalSwipeMinDistance &&
      velocity <= -horizontalSwipeMinVelocity) {
    return -1;
  }
  if (totalDx >= horizontalSwipeMinDistance &&
      velocity >= horizontalSwipeMinVelocity) {
    return 1;
  }
  return 0;
}

class PlayerGestureDetector extends StatefulWidget {
  const PlayerGestureDetector({
    super.key,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
    this.edgeSwipeEnabled = false,
    this.edgeSwipeSensitivity = 1.0,
    this.onEdgeSwipe,
    this.isHorizontalSwipeMapped,
    this.onHorizontalSwipe,
  });

  final VoidCallback onSeekStart;
  final void Function(double delta, bool cancelPending) onSeekUpdate;
  final void Function(bool cancelled) onSeekEnd;
  final GestureDragUpdateCallback? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;
  final GestureDragCancelCallback? onVerticalDragCancel;

  /// B386 (#40): edge-band drags switch episodes
  /// instead of seeking. Off unless the user enabled it.
  final bool edgeSwipeEnabled;

  /// B395 (#38): sensitivity multiplier (0.5..2.0).
  final double edgeSwipeSensitivity;

  /// -1 previous episode, +1 next episode.
  final ValueChanged<int>? onEdgeSwipe;

  /// B389: whether a fast swipe in this direction
  /// (-1 left, +1 right) is mapped to a non-none action.
  /// Read on release so settings apply immediately;
  /// null / false keeps the plain seek drag.
  final bool Function(int direction)? isHorizontalSwipeMapped;

  /// B389: a fast mapped swipe finished. The seek has
  /// already been ended as cancelled before this runs
  /// (B396: from an edge band below the episode
  /// threshold no seek was started at all).
  /// -1 swiped left, +1 swiped right.
  final ValueChanged<int>? onHorizontalSwipe;

  @override
  State<PlayerGestureDetector> createState() => _PlayerGestureDetectorState();
}

class _PlayerGestureDetectorState extends State<PlayerGestureDetector> {
  bool? _cancelPending;
  int _edgeBand = 0;
  double _edgeDx = 0;

  /// B396 (#15): seek travel buffered during an edge
  /// drag (physical-edge deltas suppressed, mirroring
  /// the ordinary seek path), replayed on release when
  /// the swipe does not reach the episode threshold.
  double _edgeSeekDx = 0;
  bool _edgeCancelPending = false;
  double _dragDx = 0;

  void _endSeek({bool cancelled = false, double? velocity}) {
    if (_edgeBand != 0) {
      final band = _edgeBand;
      final dx = _edgeDx;
      final seekDx = _edgeSeekDx;
      _edgeBand = 0;
      _edgeDx = 0;
      _edgeSeekDx = 0;
      _edgeCancelPending = false;
      _dragDx = 0;
      if (cancelled) return;
      final direction = edgeSwipeDirection(
        band,
        dx,
        sensitivity: widget.edgeSwipeSensitivity,
      );
      if (direction != 0) {
        widget.onEdgeSwipe?.call(direction);
        return;
      }
      // B396 (#15): below the episode threshold the
      // drag is an ordinary player gesture again — a
      // fast mapped swipe wins, otherwise the buffered
      // travel replays as the seek it would have been
      // outside the edge band. Nothing is swallowed.
      if (velocity != null && widget.onHorizontalSwipe != null) {
        final swipe = horizontalSwipeDirection(dx, velocity);
        if (swipe != 0 &&
            (widget.isHorizontalSwipeMapped?.call(swipe) ?? false)) {
          widget.onHorizontalSwipe!.call(swipe);
          return;
        }
      }
      widget.onSeekStart();
      if (seekDx != 0) widget.onSeekUpdate(seekDx, false);
      widget.onSeekEnd(false);
      return;
    }
    final cancelPending = _cancelPending;
    if (cancelPending == null) return;
    _cancelPending = null;
    final totalDx = _dragDx;
    _dragDx = 0;
    // B389: fast mapped swipe wins over the seek; the
    // seek preview is cancelled (rolled back) first.
    if (!cancelled && velocity != null && widget.onHorizontalSwipe != null) {
      final direction = horizontalSwipeDirection(totalDx, velocity);
      if (direction != 0 &&
          (widget.isHorizontalSwipeMapped?.call(direction) ?? false)) {
        widget.onSeekEnd(true);
        widget.onHorizontalSwipe!.call(direction);
        return;
      }
    }
    widget.onSeekEnd(cancelled || cancelPending);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        bool isAtEdge(Offset position) =>
            position.dx <= 0 ||
            position.dy <= 0 ||
            position.dx >= constraints.maxWidth ||
            position.dy >= constraints.maxHeight;

        return Listener(
          behavior: HitTestBehavior.translucent,
          // Flutter reports pointer cancellation as onEnd for accepted drags.
          onPointerCancel: (_) => _endSeek(cancelled: true),
          child: GestureDetector(
            onHorizontalDragStart: (details) {
              if (widget.edgeSwipeEnabled && widget.onEdgeSwipe != null) {
                _edgeBand = edgeSwipeBand(
                  details.localPosition.dx,
                  constraints.maxWidth,
                  sensitivity: widget.edgeSwipeSensitivity,
                );
                _edgeDx = 0;
                _edgeSeekDx = 0;
                _edgeCancelPending = isAtEdge(details.localPosition);
                if (_edgeBand != 0) return;
              }
              _cancelPending = isAtEdge(details.localPosition);
              _dragDx = 0;
              widget.onSeekStart();
            },
            onHorizontalDragUpdate: (details) {
              if (_edgeBand != 0) {
                _edgeDx += details.delta.dx;
                // B396 (#15): buffer the seek travel the
                // ordinary path would have applied.
                final cancelPending = isAtEdge(details.localPosition);
                if (!cancelPending && !_edgeCancelPending) {
                  _edgeSeekDx += details.delta.dx;
                }
                _edgeCancelPending = cancelPending;
                return;
              }
              final wasCancelPending = _cancelPending;
              if (wasCancelPending == null) return;
              // Raw travel for the B389 swipe threshold,
              // even while the seek delta is suppressed.
              _dragDx += details.delta.dx;
              final cancelPending = isAtEdge(details.localPosition);
              final delta = cancelPending || wasCancelPending
                  ? 0.0
                  : details.delta.dx;
              _cancelPending = cancelPending;
              widget.onSeekUpdate(delta, cancelPending);
            },
            onHorizontalDragEnd: (details) =>
                _endSeek(velocity: details.primaryVelocity),
            onVerticalDragUpdate: widget.onVerticalDragUpdate,
            onVerticalDragEnd: widget.onVerticalDragEnd,
            onVerticalDragCancel: widget.onVerticalDragCancel,
          ),
        );
      },
    );
  }
}
