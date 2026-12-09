import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// [children] in a row, each at its own width and centred across, as many
/// from the first as fit whole in the width the row is given, between `lead`
/// and `tail`, such as the room after the line before and a dot before the
/// next item; neither a child cut in two nor `lead` and `tail` around
/// nothing. With none of the children fitting, the row shows `empty`
/// alone, such as the room the line still needs there.
///
/// A child left out is laid out, as the row must measure it, but not
/// painted ([RenderObject.paintsChild] says so), not hit and not read by
/// VoiceOver.
final class WholeItemsRow extends MultiChildRenderObjectWidget {
  WholeItemsRow({
    super.key,
    required List<Widget> children,
    Widget lead = const SizedBox.shrink(),
    Widget tail = const SizedBox.shrink(),
    Widget empty = const SizedBox.shrink(),
  }) : super(children: [...children, lead, tail, empty]);

  @override
  RenderWholeItemsRow createRenderObject(BuildContext context) =>
      RenderWholeItemsRow();
}

/// The parent data of a child of [RenderWholeItemsRow].
final class WholeItemsRowParentData extends ContainerBoxParentData<RenderBox> {}

/// The render object of [WholeItemsRow]: its last three children are the
/// lead, the tail and what stands when nothing fits.
final class RenderWholeItemsRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, WholeItemsRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, WholeItemsRowParentData> {
  /// The children laid out to be seen at the last layout, in their order:
  /// the lead, the items that fit and the tail, or the empty one alone.
  List<RenderBox> _shown = const [];

  /// How many of the items, the lead, the tail and the empty one not
  /// counted, the last layout showed.
  int get shownCount => _shownItems;
  var _shownItems = 0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! WholeItemsRowParentData) {
      child.parentData = WholeItemsRowParentData();
    }
  }

  ({List<RenderBox> items, RenderBox lead, RenderBox tail, RenderBox empty})
  get _parts {
    final all = getChildrenAsList();
    final n = all.length;
    return (
      items: all.sublist(0, n - 3),
      lead: all[n - 3],
      tail: all[n - 2],
      empty: all[n - 1],
    );
  }

  @override
  bool paintsChild(RenderBox child) => _shown.contains(child);

  @override
  double computeMinIntrinsicWidth(double height) =>
      _parts.empty.getMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) {
    final parts = _parts;
    if (parts.items.isEmpty) return parts.empty.getMaxIntrinsicWidth(height);
    var width =
        parts.lead.getMaxIntrinsicWidth(height) +
        parts.tail.getMaxIntrinsicWidth(height);
    for (final item in parts.items) {
      width += item.getMaxIntrinsicWidth(height);
    }
    return width;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _intrinsicHeight(width, (child) => child.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _intrinsicHeight(width, (child) => child.getMaxIntrinsicHeight(width));

  /// The height of the children that fit [width] at their widest, each high
  /// as [height] says.
  double _intrinsicHeight(
    double width,
    double Function(RenderBox child) height,
  ) => _fit(
    BoxConstraints(maxWidth: width),
    (child, _) =>
        Size(child.getMaxIntrinsicWidth(double.infinity), height(child)),
  ).size.height;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _fit(constraints, (child, loose) => child.getDryLayout(loose)).size;

  /// The children of the row that fit [constraints], in their order, how
  /// many items among them, and the row's size, each child measured by
  /// [measure].
  ({List<RenderBox> shown, int items, Size size}) _fit(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints loose) measure,
  ) {
    final parts = _parts;
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    final lead = measure(parts.lead, loose);
    final tail = measure(parts.tail, loose);
    final empty = measure(parts.empty, loose);
    var width = lead.width + tail.width;
    var height = math.max(lead.height, tail.height);
    final shown = <RenderBox>[];
    for (final item in parts.items) {
      final size = measure(item, loose);
      if (width + size.width > constraints.maxWidth) break;
      width += size.width;
      height = math.max(height, size.height);
      shown.add(item);
    }
    if (shown.isEmpty) {
      return (
        shown: [parts.empty],
        items: 0,
        size: constraints.constrain(empty),
      );
    }
    return (
      shown: [parts.lead, ...shown, parts.tail],
      items: shown.length,
      size: constraints.constrain(Size(width, height)),
    );
  }

  @override
  void performLayout() {
    final (:shown, :items, :size) = _fit(constraints, (child, loose) {
      child.layout(loose, parentUsesSize: true);
      return child.size;
    });
    _shown = shown;
    _shownItems = items;
    this.size = size;
    var x = 0.0;
    for (final child in shown) {
      (child.parentData! as WholeItemsRowParentData).offset = Offset(
        x,
        (size.height - child.size.height) / 2,
      );
      x += child.size.width;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in _shown) {
      final data = child.parentData! as WholeItemsRowParentData;
      context.paintChild(child, offset + data.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in _shown.reversed) {
      final data = child.parentData! as WholeItemsRowParentData;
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
