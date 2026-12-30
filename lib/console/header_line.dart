import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import 'drawer_line.dart' show DrawerLine, drawerPressDevices;
import 'held_plates.dart' show HeldMeasures;

/// What a drag of a line of a Conversation's header does to the plates at
/// its top: the frame round the agent's, whichever line is dragged.
typedef HeaderLineHold = ({
  /// How far below the plates' line the one dragged stands.
  void Function({double below}) onStart,

  /// How far down the pointer has gone since the drag began.
  ValueChanged<double> onMove,

  /// The same, when the pointer lets go.
  ValueChanged<double> onEnd,

  /// The line went from under the pointer with the drag not over.
  VoidCallback onCancel,

  /// Two presses.
  VoidCallback onReset,
});

/// Hands the page under the plates their [hold], for the line under the
/// summary stuck over it to be dragged as theirs is: «пользователь скорее
/// будет пробовать тянуть полосу у сводки. сложно догадаться тянуть за
/// внутреннюю полосу», then «за любую из двух полос» (the owner, 2026-12-30,
/// task 629).
final class HeaderLineScope extends InheritedWidget {
  const HeaderLineScope({super.key, required this.hold, required super.child});

  /// None, there are no plates to give more or less room, and the line is
  /// not taken hold of.
  final HeaderLineHold? hold;

  static HeaderLineHold? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HeaderLineScope>()?.hold;

  @override
  bool updateShouldNotify(HeaderLineScope old) => old.hold != hold;
}

/// What takes hold of a line of a Conversation's header, the one under the
/// plates or the one under the summary, laid over the line and a little over
/// it: dragged, it makes the plates' room higher or lower, with the resizing
/// arrows the bottom terminal's line has. «хочу, что бы можно было менять
/// размер шапки в Беседе, как сейчас у Терминала» (the owner's task 629,
/// 2026-12-30).
///
/// Unlike the terminal's it has no handle, and a press does nothing: the
/// plates are never put away. Two presses give them the height they need
/// again.
final class HeaderLineGrip extends StatefulWidget {
  const HeaderLineGrip({super.key, required this.hold});

  /// How far from the line's foot it is taken hold of: the line and the air
  /// under the plates, as much of the summary's last row. Not a point under
  /// the line, where the filters hang over the page.
  static final double reach = DrawerLine.thickness + HeldMeasures.inset.top;

  final HeaderLineHold hold;

  @override
  State<HeaderLineGrip> createState() => _HeaderLineGripState();
}

final class _HeaderLineGripState extends State<HeaderLineGrip> {
  /// Counted from where the drag began: two moves between two frames must
  /// not undo each other.
  double _moved = 0;
  var _dragged = false;

  @override
  void dispose() {
    // The tree is locked now, and those told build anew.
    if (_dragged) {
      final cancel = widget.hold.onCancel;
      WidgetsBinding.instance.addPostFrameCallback((_) => cancel());
    }
    super.dispose();
  }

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
      onDoubleTap: widget.hold.onReset,
      onVerticalDragStart: (_) {
        _moved = 0;
        _dragged = true;
        widget.hold.onStart();
      },
      onVerticalDragUpdate: (details) {
        _moved += details.delta.dy;
        widget.hold.onMove(_moved);
      },
      onVerticalDragEnd: (_) {
        _dragged = false;
        widget.hold.onEnd(_moved);
      },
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

  /// The most they take with no limit of the owner's.
  double? shared;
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
      // Rows kept in a large type may be less than a plate in a small one.
      final kept = limit < least ? least : limit;
      final most = left(foot);
      header = laid(HistoryPart.header, (kept < most ? kept : most) + line);
    } else {
      header = laid(HistoryPart.header, size.height * share + line);
      foot = laid(HistoryPart.foot, size.height - header);
    }
    room
      ..most = left(foot)
      ..shared = size.height * share;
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
