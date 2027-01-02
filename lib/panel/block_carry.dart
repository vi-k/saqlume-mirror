import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../window/panel_tab.dart';
import 'block_arrangement.dart';
import 'compact_block.dart';
import 'side_fit.dart';

/// Where a block carried by the mouse is put down on a side: over or under
/// the block [beside], or, with none, last on the side.
typedef BlockLanding = ({CompactBlockKind? beside, bool before});

/// A side that takes blocks carried by the mouse: the owner's word of
/// 2026-11-01, «перенос блоков панели мышкой». A block is carried by its
/// heading, as a section of the agents is ([CompactBlock]), and put down over
/// or under a block of either side, under the agents, or last on a side.
final class BlockCarry {
  const BlockCarry({required this.onDrop, required this.fits});

  /// [carried] was put down at [at] on this side.
  final void Function(CarriedBlock carried, BlockLanding at) onDrop;

  /// Whether [carried] put down at [at] would stand anywhere else than it
  /// stands: where it would not, no copy of it shows.
  final bool Function(CarriedBlock carried, BlockLanding at) fits;
}

/// What a carried heading holds: which block it is, the panel it is taken
/// [from], and its heading as it would stand where it is put down. The panel
/// goes with the carry: the tab under the hand may change as it goes, and the
/// block may stand on others too (task 662).
final class CarriedBlock {
  CarriedBlock(this.kind, {required this.from, required this.placed});

  final CompactBlockKind kind;

  /// The left side is null.
  final SidePanel? from;
  final Widget placed;

  /// How tall the heading carried is, measured as the carry starts: a block
  /// takes it over its upper half or under its lower one by the heading's
  /// middle.
  double height = 0;
}

/// A block's heading carried by the mouse: the open hand over it until the
/// button goes down, the closed one from then until it comes up, as over a
/// section's heading (the owner's words of 2026-10-23). A press that does
/// not move still opens what the heading opens.
class BlockCarriedHeading extends StatefulWidget {
  const BlockCarriedHeading({
    super.key,
    required this.data,
    required this.heading,
    required this.feedback,
  });

  final CarriedBlock data;

  /// The heading under the pointer [cursor] gives it.
  final Widget Function(MouseCursor cursor) heading;

  /// What is carried, as wide as the heading.
  final Widget feedback;

  @override
  State<BlockCarriedHeading> createState() => _BlockCarriedHeadingState();
}

class _BlockCarriedHeadingState extends State<BlockCarriedHeading> {
  bool _held = false;

  /// The press is the heading's to the end, gone or not: a tab sprung open
  /// under the carry takes the heading away while the button is still down,
  /// and the button coming up is told to it all the same.
  void _hold(bool held) {
    if (mounted && held != _held) setState(() => _held = held);
  }

  @override
  Widget build(BuildContext context) {
    final heading = widget.heading(
      _held ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
    );
    return Listener(
      onPointerDown: (event) {
        _hold(event.buttons & kPrimaryButton != 0);
      },
      onPointerUp: (_) => _hold(false),
      onPointerCancel: (_) => _hold(false),
      child: LayoutBuilder(
        builder: (context, box) => Draggable<CarriedBlock>(
          data: widget.data,
          // Free in both directions: a block goes to the other side too.
          onDragStarted: () {
            final size = context.size;
            if (size != null) widget.data.height = size.height;
          },
          ignoringFeedbackPointer: false,
          feedback: MouseRegion(
            cursor: SystemMouseCursors.grabbing,
            opaque: false,
            hitTestBehavior: HitTestBehavior.translucent,
            child: IgnorePointer(
              child: SizedBox(width: box.maxWidth, child: widget.feedback),
            ),
          ),
          childWhenDragging: Opacity(opacity: carriedFade, child: heading),
          child: heading,
        ),
      ),
    );
  }
}

/// A block, or the agents at the top of the left side, that takes a block
/// carried onto it and shows where it would go: a copy of the carried
/// heading opens room over the block while the heading's middle is over the
/// block's upper half, and under it over the lower half, as a section of the
/// agents does. With [landing] given, the copy stands under the child
/// wherever over it the heading is, and the block goes there.
///
/// A drop that leaves the block where it stands shows no copy
/// ([BlockCarry.fits]), and the block's own heading over itself is one.
class BlockDrop extends StatefulWidget {
  const BlockDrop({
    super.key,
    required this.carry,
    required this.kind,
    required this.child,
    this.landing,
  });

  final BlockCarry carry;

  /// The block this is, when it is one: the carried block goes over or under
  /// it.
  final CompactBlockKind? kind;

  /// Where the carried block goes wherever over the child it is let go: the
  /// agents' — first under them.
  final BlockLanding? landing;
  final Widget child;

  @override
  State<BlockDrop> createState() => _BlockDropState();
}

class _BlockDropState extends State<BlockDrop> {
  /// Where the carried heading would go, while one is over the block.
  BlockLanding? _at;

  /// The block itself, without the copy beside it.
  final _block = GlobalKey();

  void _aim(CarriedBlock carried, Offset feedback) {
    final fixed = widget.landing;
    if (fixed != null) {
      if (_at != fixed) setState(() => _at = fixed);
      return;
    }
    final box = _block.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final middle = box.globalToLocal(feedback).dy + carried.height / 2;
    final at = (beside: widget.kind, before: middle < box.size.height / 2);
    if (at != _at) setState(() => _at = at);
  }

  @override
  Widget build(BuildContext context) => DragTarget<CarriedBlock>(
    onMove: (details) => _aim(details.data, details.offset),
    onLeave: (_) => setState(() => _at = null),
    onAcceptWithDetails: (details) {
      final at = _at;
      setState(() => _at = null);
      if (at != null && widget.carry.fits(details.data, at)) {
        act(
          Act(
            OwnerAction.blockMove,
            by: ActBy.drag,
            what: details.data.kind,
            to: at.beside,
          ),
        );
        widget.carry.onDrop(details.data, at);
      }
    },
    builder: (context, candidates, _) {
      final carried = candidates.firstOrNull;
      final at = _at;
      final shown =
          carried != null && at != null && widget.carry.fits(carried, at)
          ? at
          : null;
      final over = shown != null && widget.landing == null && shown.before;
      final under = shown != null && !over;
      // Under the agents, when it is not a block's own.
      final name = (widget.kind ?? CompactBlockKind.agents).name;
      Widget copy() => IgnorePointer(
        key: ValueKey('block-copy-$name'),
        child: carried!.placed,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (over) copy(),
          // Keyed, so that the copy opening over it leaves it its element.
          KeyedSubtree(
            key: const ValueKey('block-drop-body'),
            child: KeyedSubtree(key: _block, child: widget.child),
          ),
          if (under) copy(),
        ],
      );
    },
  );
}

/// The whole of a side, which takes a carried block let go where no block
/// takes it — below the last, or on a side with none — and puts it last:
/// [builder] draws the side with the copy at its end while one is over it.
///
/// The side does not scroll ([SideFit]), so nothing scrolls by itself near
/// its edge any more: every block of it is in sight.
class BlockEndDrop extends StatelessWidget {
  const BlockEndDrop({super.key, required this.carry, required this.builder});

  static const BlockLanding _last = (beside: null, before: false);

  final BlockCarry carry;
  final Widget Function(Widget? copy) builder;

  @override
  Widget build(BuildContext context) => DragTarget<CarriedBlock>(
    onAcceptWithDetails: (details) {
      if (carry.fits(details.data, _last)) {
        act(
          Act(OwnerAction.blockMove, by: ActBy.drag, what: details.data.kind),
        );
        carry.onDrop(details.data, _last);
      }
    },
    builder: (context, candidates, _) {
      final carried = candidates.firstOrNull;
      return builder(
        carried != null && carry.fits(carried, _last)
            ? IgnorePointer(
                key: const ValueKey('block-copy-end'),
                child: carried.placed,
              )
            : null,
      );
    },
  );
}
