import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// [child] at its own width, or [shorter] where the room given is less: words
/// that leave their last part out whole rather than cut it with an ellipsis.
///
/// It says both widths to a row that asks: [child]'s as the most it wants,
/// [shorter]'s as the least it does with. The other of the two is laid out
/// but not painted, not hit and not read by VoiceOver.
final class ShorterBeside extends MultiChildRenderObjectWidget {
  ShorterBeside({super.key, required Widget child, Widget? shorter})
    : super(children: [child, ?shorter]);

  @override
  RenderShorterBeside createRenderObject(BuildContext context) =>
      RenderShorterBeside();
}

final class _ShorterParentData extends ContainerBoxParentData<RenderBox> {}

/// The render object of [ShorterBeside].
final class RenderShorterBeside extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ShorterParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ShorterParentData> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ShorterParentData) {
      child.parentData = _ShorterParentData();
    }
  }

  /// The child the last layout shows.
  RenderBox? _shown;

  /// The one that stands in [width]: the whole while it fits. A hundredth
  /// over is a width rounded on its way, not a lack of room.
  RenderBox _fitting(double width, double whole) =>
      whole <= width + 0.01 ? firstChild! : lastChild!;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      firstChild!.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicWidth(double height) =>
      lastChild!.getMaxIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicHeight(double width) => math.max(
    firstChild!.getMaxIntrinsicHeight(double.infinity),
    lastChild!.getMaxIntrinsicHeight(double.infinity),
  );

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeMaxIntrinsicHeight(width);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _shown?.getDistanceToActualBaseline(baseline);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    final whole = firstChild!.getDryLayout(loose);
    return constraints.constrain(
      _fitting(constraints.maxWidth, whole.width).getDryLayout(loose),
    );
  }

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    final whole = firstChild!.getDryLayout(loose);
    return _fitting(
      constraints.maxWidth,
      whole.width,
    ).getDryBaseline(loose, baseline);
  }

  @override
  void performLayout() {
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    for (final child in getChildrenAsList()) {
      child.layout(loose, parentUsesSize: true);
    }
    final shown = _fitting(constraints.maxWidth, firstChild!.size.width);
    _shown = shown;
    size = constraints.constrain(shown.size);
  }

  @override
  bool paintsChild(RenderBox child) => identical(child, _shown);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_shown case final shown?) context.paintChild(shown, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      _shown?.hitTest(result, position: position) ?? false;

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_shown case final shown?) visitor(shown);
  }
}
