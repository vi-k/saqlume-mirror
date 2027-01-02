import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Which items leave a [StatusBarRow] too narrow for them all. It goes by the
/// item and not by its place, as the owner sets the order.
enum StatusBarLeave {
  /// Stands at any width.
  never,

  /// Leaves once those of [first] have.
  last,

  /// Leave first, the last of them before the one before it.
  first,
}

/// The line of the status bar and, against its right end, [items] each at its
/// own width, a [dot] between each two.
///
/// The items that never leave come out of the width first. Of what they leave,
/// the line keeps a third, where a longer one ends in its ellipsis, and the
/// others may take the rest, or all of it with no line: an item stands whole or
/// not at all, so more of them never push the bar past the window's edge.
///
/// Before one of [StatusBarLeave.first] leaves, each of them gives up what it
/// can do without, down to its least intrinsic width (`ShorterBeside`): a
/// forecast of one limit puts no other limit out of the bar (task 648).
///
/// One left out is laid out, as the row must measure it, but not painted
/// ([RenderObject.paintsChild] says so), not hit and not read by VoiceOver.
final class StatusBarRow extends MultiChildRenderObjectWidget {
  StatusBarRow({
    super.key,
    Widget? line,
    required List<({Widget child, StatusBarLeave leave})> items,
    required Widget Function() dot,
  }) : _hasLine = line != null,
       _leaves = [for (final item in items) item.leave],
       super(
         children: [
           line ?? const SizedBox.shrink(),
           for (final item in items) item.child,
           for (var i = 1; i < items.length; i++) dot(),
         ],
       );

  /// The room between the line and the first item.
  static const gap = 12.0;

  /// How much of what the items that never leave leave the others may take:
  /// «лимиты cluade показывать всегда» (the owner, 2026-12-08) puts them
  /// before the line.
  static const share = 2 / 3;

  final bool _hasLine;
  final List<StatusBarLeave> _leaves;

  @override
  RenderStatusBarRow createRenderObject(BuildContext context) =>
      RenderStatusBarRow(hasLine: _hasLine, leaves: _leaves);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderStatusBarRow renderObject,
  ) => renderObject.update(hasLine: _hasLine, leaves: _leaves);
}

/// The parent data of a child of [RenderStatusBarRow].
final class StatusBarRowParentData extends ContainerBoxParentData<RenderBox> {}

/// The render object of [StatusBarRow]: the line, the items, and a dot for
/// each but the first.
final class RenderStatusBarRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, StatusBarRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, StatusBarRowParentData> {
  RenderStatusBarRow({required this._hasLine, required this._leaves});

  bool _hasLine;
  List<StatusBarLeave> _leaves;

  void update({required bool hasLine, required List<StatusBarLeave> leaves}) {
    // Which child is which goes with them, so a new layout whatever they are.
    _hasLine = hasLine;
    _leaves = leaves;
    markNeedsLayout();
  }

  /// The children the last layout placed, from the left.
  List<RenderBox> _shown = const [];

  /// The items of the last layout that stand, by their places in the row.
  List<int> _standing = const [];

  /// How many items of [leave] the last layout showed.
  int shownOf(StatusBarLeave leave) =>
      _standing.where((index) => _leaves[index] == leave).length;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! StatusBarRowParentData) {
      child.parentData = StatusBarRowParentData();
    }
  }

  @override
  bool paintsChild(RenderBox child) => _shown.contains(child);

  @override
  void performLayout() {
    final children = getChildrenAsList();
    final line = children.first;
    final items = children.sublist(1, 1 + _leaves.length);
    final dots = children.sublist(1 + _leaves.length);
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    for (final child in [...items, ...dots]) {
      child.layout(loose, parentUsesSize: true);
    }
    final dot = dots.isEmpty ? 0.0 : dots.first.size.width;

    final stands = [for (final leave in _leaves) leave == StatusBarLeave.never];
    double width() {
      var width = 0.0;
      for (final (index, item) in items.indexed) {
        if (stands[index]) width += (width == 0 ? 0 : dot) + item.size.width;
      }
      return width;
    }

    final full = constraints.maxWidth;
    final always = width();
    final room = math.max<double>(0, full - always);
    final spare = _hasLine ? room * StatusBarRow.share : room;
    // Whether every item that may leave stands.
    bool fill() {
      var all = true;
      for (final leave in [StatusBarLeave.last, StatusBarLeave.first]) {
        for (final (index, of) in _leaves.indexed) {
          if (of == leave) stands[index] = false;
        }
      }
      for (final leave in [StatusBarLeave.last, StatusBarLeave.first]) {
        for (final (index, of) in _leaves.indexed) {
          if (of != leave) continue;
          stands[index] = true;
          if (StatusBarRow.gap + width() - always <= spare) continue;
          stands[index] = false;
          all = false;
          break;
        }
      }
      return all;
    }

    if (!fill()) {
      for (final (index, item) in items.indexed) {
        if (_leaves[index] != StatusBarLeave.first) continue;
        final least = item.getMinIntrinsicWidth(double.infinity);
        if (least >= item.size.width) continue;
        item.layout(loose.copyWith(maxWidth: least), parentUsesSize: true);
      }
      fill();
    }

    _standing = [
      for (final (index, stand) in stands.indexed)
        if (stand) index,
    ];
    final taken = _standing.isEmpty ? 0.0 : StatusBarRow.gap + width();
    line.layout(
      loose.tighten(width: math.max(0, full - taken)),
      parentUsesSize: true,
    );
    _shown = [
      line,
      for (final (place, index) in _standing.indexed) ...[
        if (place > 0) dots[place - 1],
        items[index],
      ],
    ];
    size = constraints.constrain(
      Size(full, _shown.map((child) => child.size.height).reduce(math.max)),
    );
    var x = 0.0;
    for (final child in _shown) {
      (child.parentData! as StatusBarRowParentData).offset = Offset(
        x,
        (size.height - child.size.height) / 2,
      );
      x += child.size.width;
      if (identical(child, line)) x += StatusBarRow.gap;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in _shown) {
      final data = child.parentData! as StatusBarRowParentData;
      context.paintChild(child, offset + data.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in _shown.reversed) {
      final data = child.parentData! as StatusBarRowParentData;
      final hit = result.addWithPaintOffset(
        offset: data.offset,
        position: position,
        hitTest: (result, transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) =>
      _shown.forEach(visitor);
}
