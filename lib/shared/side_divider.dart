import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// The line between two areas, five points wide to be caught by the pointer,
/// one drawn. Dragged, it moves the side's edge; let go, the width is written.
///
/// The line stands at the console's edge, not in the middle: the four points
/// beside it are the window's ground, the panel's, and on the console's side
/// they were a strip of the panel's colour past the line. By the owner's word
/// of 2026-10-21, «я бы лучше просто сдвинул яркую полосу к краю».
class SideDivider extends StatefulWidget {
  const SideDivider({
    super.key,
    required this.width,
    required this.widensRightward,
    required this.onResize,
    required this.onEnd,
  });

  /// The side's width as drawn now.
  final double width;

  /// True for the left side's divider: dragged to the right, the side grows.
  final bool widensRightward;

  /// The width the drag has brought the side to.
  final ValueChanged<double> onResize;
  final VoidCallback onEnd;

  @override
  State<SideDivider> createState() => _DividerState();
}

class _DividerState extends State<SideDivider> {
  /// Counted from where the drag began rather than added to the width of the
  /// last frame: two moves can come between two frames, and the second one
  /// added to a width the first had not yet redrawn would undo the first. And
  /// a side held at its limit follows the pointer back only once the pointer
  /// is back, as an edge does.
  double _from = 0;
  double _moved = 0;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      // From the point pressed, not from where the drag was recognised: the
      // edge must not lag the pointer by the slop.
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (_) {
        _from = widget.width;
        _moved = 0;
      },
      onHorizontalDragUpdate: (details) {
        _moved += details.delta.dx;
        widget.onResize(_from + (widget.widensRightward ? _moved : -_moved));
      },
      onHorizontalDragEnd: (_) => widget.onEnd(),
      child: const SizedBox.expand(),
    ),
  );
}
