import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 309: the floating capsule nav can be long-press
/// dragged to any screen edge (user request). Left/right
/// dock as a vertical capsule hugging that side; top/
/// bottom stay horizontal. The docked edge persists and
/// applies to all four zone shells; the content area
/// reserves space on the docked side so nothing hides
/// under the capsule. The wide side-rail shell does not
/// use this host, so dragging never fights the rail.

enum CapsuleDockEdge { bottom, left, right, top }

extension CapsuleDockEdgeX on CapsuleDockEdge {
  bool get isVertical =>
      this == CapsuleDockEdge.left || this == CapsuleDockEdge.right;

  String get storageValue => name;
}

/// Parses a persisted edge; unknown values dock bottom
/// (the pre-B309 layout). Pure.
CapsuleDockEdge capsuleDockEdgeFromStorage(String? raw) {
  for (final edge in CapsuleDockEdge.values) {
    if (edge.name == raw) return edge;
  }
  return CapsuleDockEdge.bottom;
}

/// The edge a drag ending at [center] (global logical
/// pixels) snaps to: nearest edge by normalized distance,
/// so a tall phone does not bias toward left/right just
/// because the screen is narrow. Pure.
CapsuleDockEdge capsuleNearestEdge(Offset center, Size screen) {
  if (screen.width <= 0 || screen.height <= 0) {
    return CapsuleDockEdge.bottom;
  }
  final distances = <CapsuleDockEdge, double>{
    CapsuleDockEdge.left: center.dx / screen.width,
    CapsuleDockEdge.right: (screen.width - center.dx) / screen.width,
    CapsuleDockEdge.top: center.dy / screen.height,
    CapsuleDockEdge.bottom: (screen.height - center.dy) / screen.height,
  };
  var best = CapsuleDockEdge.bottom;
  var bestDistance = double.infinity;
  distances.forEach((edge, distance) {
    if (distance < bestDistance) {
      best = edge;
      bestDistance = distance;
    }
  });
  return best;
}

/// Vertical capsule width (icon + tiny label column).
const double kCapsuleVerticalWidth = 64;

/// One vertical capsule entry's height.
const double kCapsuleVerticalItemHeight = 56;

/// Content reserve insets for a docked capsule: the
/// capsule's own size plus its margins on the docked
/// side, safe-area aware. Pure.
EdgeInsets capsuleDockReserve(
  CapsuleDockEdge edge, {
  required EdgeInsets viewPadding,
}) {
  switch (edge) {
    case CapsuleDockEdge.bottom:
      return EdgeInsets.only(
        bottom: kCapsuleHeight + kCapsuleBottomMargin + viewPadding.bottom,
      );
    case CapsuleDockEdge.top:
      return EdgeInsets.only(
        top: kCapsuleHeight + kCapsuleBottomMargin + viewPadding.top,
      );
    case CapsuleDockEdge.left:
      return EdgeInsets.only(
        left: kCapsuleVerticalWidth + kCapsuleSideMargin + viewPadding.left,
      );
    case CapsuleDockEdge.right:
      return EdgeInsets.only(
        right: kCapsuleVerticalWidth + kCapsuleSideMargin + viewPadding.right,
      );
  }
}

/// Global dock state shared by the four zone shells.
abstract final class CapsuleDock {
  static final ValueNotifier<CapsuleDockEdge> edge = ValueNotifier(
    CapsuleDockEdge.bottom,
  );
  static bool _loaded = false;

  static CapsuleDockEdge get current {
    if (!_loaded) {
      _loaded = true;
      try {
        edge.value = capsuleDockEdgeFromStorage(
          GStorage.getSetting(SettingsKeys.capsuleDockEdge),
        );
      } catch (_) {
        edge.value = CapsuleDockEdge.bottom;
      }
    }
    return edge.value;
  }

  static Future<void> setEdge(CapsuleDockEdge next) async {
    _loaded = true;
    edge.value = next;
    try {
      await GStorage.putSetting(
        SettingsKeys.capsuleDockEdge,
        next.storageValue,
      );
    } catch (_) {
      // Persistence is best-effort; the in-memory edge
      // still applies for this session.
    }
  }
}

/// One capsule entry. [icon] receives the selected state
/// so zones keep their outline/filled glyph pairs.
class CapsuleDockItem {
  const CapsuleDockItem({required this.label, required this.icon});

  final String label;
  final Widget Function(bool selected) icon;
}

/// Wraps a zone shell's [child] content: reserves space
/// on the docked side and floats the capsule there.
/// Long-press drags the capsule (it follows the finger,
/// previewing the orientation of the nearest edge);
/// release snaps with an animation and persists the edge.
/// Plain taps still switch entries.
class CapsuleDockHost extends StatefulWidget {
  const CapsuleDockHost({
    super.key,
    required this.child,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.itemBuilder,
  });

  final Widget child;
  final List<CapsuleDockItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Optional per-entry override (the anime shell keeps
  /// its focus ring + semantics item). Receives the
  /// entry index, selected state and orientation.
  final Widget Function(
    BuildContext context,
    int index,
    bool selected,
    bool vertical,
  )?
  itemBuilder;

  @override
  State<CapsuleDockHost> createState() => _CapsuleDockHostState();
}

class _CapsuleDockHostState extends State<CapsuleDockHost> {
  Offset? _dragCenter;
  bool _dragging = false;

  CapsuleDockEdge get _edge => CapsuleDock.current;

  void _onLongPressStart(LongPressStartDetails details) {
    HapticFeedback.mediumImpact();
    setState(() {
      _dragging = true;
      _dragCenter = details.globalPosition;
    });
  }

  void _onLongPressMove(LongPressMoveUpdateDetails details) {
    setState(() => _dragCenter = details.globalPosition);
  }

  void _onLongPressEnd(LongPressEndDetails details) {
    final screen = MediaQuery.sizeOf(context);
    final center = _dragCenter ?? details.globalPosition;
    final next = capsuleNearestEdge(center, screen);
    setState(() {
      _dragging = false;
      _dragCenter = null;
    });
    if (next != _edge) {
      HapticFeedback.selectionClick();
      CapsuleDock.setEdge(next);
    }
  }

  void _onLongPressCancel() {
    setState(() {
      _dragging = false;
      _dragCenter = null;
    });
  }

  Widget _entry(BuildContext context, int index, bool vertical) {
    final selected = index == widget.selectedIndex;
    final custom = widget.itemBuilder;
    if (custom != null) return custom(context, index, selected, vertical);
    final item = widget.items[index];
    final color = selected
        ? ImmersivePalette.accent
        : Colors.white.withValues(alpha: 0.62);
    return Semantics(
      button: true,
      selected: selected,
      label: S.t(item.label),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => widget.onSelected(index),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 1),
          decoration: BoxDecoration(
            color: selected
                ? ImmersivePalette.accent.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              item.icon(selected),
              const SizedBox(height: 2),
              Text(
                S.t(item.label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _capsule(BuildContext context, {required bool vertical}) {
    final entries = [
      for (var i = 0; i < widget.items.length; i++)
        vertical
            ? SizedBox(
                height: kCapsuleVerticalItemHeight,
                child: _entry(context, i, true),
              )
            : Expanded(child: _entry(context, i, false)),
    ];
    final radius = BorderRadius.circular(
      (vertical ? kCapsuleVerticalWidth : kCapsuleHeight) / 2,
    );
    return GestureDetector(
      onLongPressStart: _onLongPressStart,
      onLongPressMoveUpdate: _onLongPressMove,
      onLongPressEnd: _onLongPressEnd,
      onLongPressCancel: _onLongPressCancel,
      child: ClipRRect(
        borderRadius: radius,
        // During the snap animation the frame interpolates
        // between horizontal and vertical sizes while the
        // entries already wear the target orientation;
        // OverflowBox lets them lay out at natural size
        // and the clip above paints the morph.
        child: OverflowBox(
          alignment: Alignment.center,
          minWidth: 0,
          minHeight: 0,
          maxWidth: vertical
              ? kCapsuleVerticalWidth
              : MediaQuery.sizeOf(context).width - kCapsuleSideMargin * 2,
          maxHeight: vertical ? double.infinity : kCapsuleHeight,
          // B416: no BackdropFilter — it re-blurred the
          // scrolling feed under the capsule every frame
          // (same lesson as Batch 47 elsewhere). Alpha
          // raised 0.86 -> 0.94 to keep legibility.
          child: Container(
              width: vertical ? kCapsuleVerticalWidth : null,
              height: vertical ? null : kCapsuleHeight,
              decoration: BoxDecoration(
                color: ImmersivePalette.capsule.withValues(
                  alpha: _dragging ? 0.98 : 0.94,
                ),
                border: Border.all(
                  color: _dragging
                      ? ImmersivePalette.accent.withValues(alpha: 0.65)
                      : Colors.white.withValues(alpha: 0.09),
                ),
                borderRadius: radius,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x59000000),
                    blurRadius: 24,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              padding: vertical
                  ? const EdgeInsets.symmetric(vertical: 6)
                  : const EdgeInsets.symmetric(horizontal: 6),
              child: vertical
                  ? Column(mainAxisSize: MainAxisSize.min, children: entries)
                  : Row(children: entries),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CapsuleDockEdge>(
      valueListenable: CapsuleDock.edge,
      builder: (context, edge, _) {
        // Touch the lazy loader so a persisted edge
        // applies on first frame.
        final docked = CapsuleDock.current;
        final media = MediaQuery.of(context);
        final screen = media.size;
        final viewPadding = media.viewPadding;

        // While dragging, the capsule follows the finger
        // and previews the nearest edge's orientation.
        final dragCenter = _dragging ? _dragCenter : null;
        final previewEdge = dragCenter == null
            ? docked
            : capsuleNearestEdge(dragCenter, screen);
        final vertical = previewEdge.isVertical;

        final capsuleWidth = vertical
            ? kCapsuleVerticalWidth
            : screen.width - kCapsuleSideMargin * 2;
        final capsuleHeight = vertical
            ? widget.items.length * kCapsuleVerticalItemHeight + 12
            : kCapsuleHeight;

        double left;
        double top;
        if (dragCenter != null) {
          left = (dragCenter.dx - capsuleWidth / 2)
              .clamp(4.0, screen.width - capsuleWidth - 4)
              .toDouble();
          top = (dragCenter.dy - capsuleHeight / 2)
              .clamp(4.0, screen.height - capsuleHeight - 4)
              .toDouble();
        } else {
          switch (docked) {
            case CapsuleDockEdge.bottom:
              left = kCapsuleSideMargin;
              top =
                  screen.height -
                  viewPadding.bottom -
                  kCapsuleBottomMargin -
                  kCapsuleHeight;
            case CapsuleDockEdge.top:
              left = kCapsuleSideMargin;
              top = viewPadding.top + kCapsuleBottomMargin;
            case CapsuleDockEdge.left:
              left = viewPadding.left + kCapsuleSideMargin;
              top = (screen.height - capsuleHeight) / 2;
            case CapsuleDockEdge.right:
              left =
                  screen.width -
                  viewPadding.right -
                  kCapsuleSideMargin -
                  kCapsuleVerticalWidth;
              top = (screen.height - capsuleHeight) / 2;
          }
        }

        return Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: capsuleDockReserve(docked, viewPadding: viewPadding),
                child: widget.child,
              ),
            ),
            AnimatedPositioned(
              duration: _dragging
                  ? Duration.zero
                  : const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              left: left,
              top: top,
              width: capsuleWidth,
              height: capsuleHeight,
              // The capsule floats beside the shell's
              // Scaffold, so it needs its own Material
              // ancestor for the entry InkWells.
              child: Material(
                type: MaterialType.transparency,
                child: _capsule(context, vertical: vertical),
              ),
            ),
          ],
        );
      },
    );
  }
}
