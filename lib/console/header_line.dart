import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import 'drawer_line.dart' show DrawerLine, drawerPressDevices;
import 'held_plates.dart' show HeldMeasures;

/// What takes hold of the line under the plates at the top of a
/// Conversation, laid over the line and the air over it: dragged, it makes
/// the plates' room higher or lower, with the resizing arrows the bottom
/// terminal's line has. «хочу, что бы можно было менять размер шапки
/// в Беседе, как сейчас у Терминала» (the owner's task 629, 2026-12-30).
///
/// Unlike the terminal's it has no handle, and a press does nothing: the
/// plates are never put away. Two presses give them the height they need
/// again.
final class HeaderLineGrip extends StatefulWidget {
  const HeaderLineGrip({
    super.key,
    required this.onDragStart,
    required this.onDrag,
    required this.onDragEnd,
    required this.onReset,
  });

  /// How far from the line's foot it is taken hold of: the line and the air
  /// under the plates. Not a point under the line, where the filters hang
  /// over the page.
  static final double reach = DrawerLine.thickness + HeldMeasures.inset.top;

  final VoidCallback onDragStart;

  /// How far down the pointer has gone since the drag began.
  final ValueChanged<double> onDrag;

  /// The same, when the pointer lets go.
  final ValueChanged<double> onDragEnd;

  final VoidCallback onReset;

  @override
  State<HeaderLineGrip> createState() => _HeaderLineGripState();
}

final class _HeaderLineGripState extends State<HeaderLineGrip> {
  /// Counted from where the drag began: two moves between two frames must
  /// not undo each other.
  double _moved = 0;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeUpDown,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      // The button's drag, never the trackpad's pan, which scrolls the
      // plates.
      supportedDevices: drawerPressDevices,
      // From the point pressed: the line must not lag the pointer by the
      // slop.
      dragStartBehavior: DragStartBehavior.down,
      onDoubleTap: widget.onReset,
      onVerticalDragStart: (_) {
        _moved = 0;
        widget.onDragStart();
      },
      onVerticalDragUpdate: (details) {
        _moved += details.delta.dy;
        widget.onDrag(_moved);
      },
      onVerticalDragEnd: (_) => widget.onDragEnd(_moved),
      child: const SizedBox.expand(),
    ),
  );
}

/// The parts of History over the whole agent, from its top: the plates of
/// the tasks held with the line under them, its page, and what stands at its
/// foot.
enum HistoryPart { header, page, foot }

/// How much room the plates have, as they were last laid out
/// ([HistoryColumn]).
final class HeaderRoom {
  /// The most they could take: what the foot and the least of the page
  /// leave. None before the first layout.
  double? most;
}

/// Lays History over the whole agent out, its parts one under another.
///
/// With no [limit] of the owner's the plates take what they need, [share]
/// of the height at most, the foot what they leave, and the page the rest.
///
/// With one, the plates take [limit] at most and give way to the foot, whose
/// prompt the owner types in, and to [leastPage] of the page: a height kept
/// from a higher window, or a prompt grown long, must not push either out.
/// Never under [least], one plate.
final class HistoryColumn extends MultiChildLayoutDelegate {
  HistoryColumn({
    required this.limit,
    required this.share,
    required this.least,
    required this.leastPage,
    required this.line,
    required this.room,
  });

  final double? limit;
  final double share;
  final double least;
  final double leastPage;

  /// How thick the line under the plates is, over what they take.
  final double line;

  /// Told the plates' room.
  final HeaderRoom room;

  @override
  void performLayout(Size size) {
    double laid(HistoryPart part, double most) => layoutChild(
      part,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: most < 0 ? 0 : most,
      ),
    ).height;
    double left(double foot) {
      final left = size.height - foot - leastPage - line;
      return left < least ? least : left;
    }

    final double header;
    final double foot;
    if (limit case final limit?) {
      foot = laid(HistoryPart.foot, size.height - least - line);
      final most = left(foot);
      header = laid(HistoryPart.header, (limit < most ? limit : most) + line);
    } else {
      header = laid(HistoryPart.header, size.height * share + line);
      foot = laid(HistoryPart.foot, size.height - header);
    }
    room.most = left(foot);
    final page = size.height - header - foot;
    layoutChild(
      HistoryPart.page,
      BoxConstraints.tight(Size(size.width, page < 0 ? 0 : page)),
    );
    positionChild(HistoryPart.header, Offset.zero);
    positionChild(HistoryPart.page, Offset(0, header));
    positionChild(HistoryPart.foot, Offset(0, size.height - foot));
  }

  @override
  bool shouldRelayout(HistoryColumn old) =>
      old.limit != limit ||
      old.share != share ||
      old.least != least ||
      old.leastPage != leastPage ||
      old.line != line ||
      old.room != room;
}
