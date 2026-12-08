import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps its child at the height it had when [held] came on, for as long as
/// it stays on: a child grown meanwhile is cut at the bottom edge, a shrunk one
/// leaves air under it. Nothing below moves either way.
///
/// Around every block of a side but the one the pointer is on, while it is
/// there: the side holds the rows of its lists ([SideFit]), and this holds
/// the rest — a block whose heading changes its shape, as the incidents'
/// does when the first one opens. With no frost: the block goes on live
/// inside its height, by the owner's word of 2026-11-09.
///
/// The same element whether held or not, so that the child keeps its state —
/// a row under a card, a list held already — across the change.
class HeightHold extends SingleChildRenderObjectWidget {
  const HeightHold({super.key, required this.held, super.child});

  final bool held;

  @override
  RenderHeightHold createRenderObject(BuildContext context) =>
      RenderHeightHold(held);

  @override
  void updateRenderObject(BuildContext context, RenderHeightHold renderObject) {
    renderObject.held = held;
  }
}

class RenderHeightHold extends RenderProxyBox {
  RenderHeightHold(this._held);

  bool _held;

  /// The height kept, once the hold has seen one: the box's own height at the
  /// layout before the hold came on.
  double? _kept;

  bool get held => _held;

  set held(bool value) {
    if (value == _held) return;
    _held = value;
    // The height the box has now is the one the owner sees, and the one to
    // keep. A box not laid out yet keeps the first height it gets.
    _kept = value && hasSize ? size.height : null;
    markNeedsLayout();
  }

  /// Whether the child is taller than the kept height and is cut.
  bool get _cut =>
      child != null && _kept != null && child!.size.height > _kept!;

  @override
  void performLayout() {
    final child = this.child;
    if (!_held) {
      super.performLayout();
      return;
    }
    if (child == null) {
      size = constraints.constrain(Size(constraints.maxWidth, _kept ?? 0));
      _kept ??= size.height;
      return;
    }
    // The child as tall as it likes; the box as tall as it was.
    child.layout(
      constraints.copyWith(minHeight: 0, maxHeight: double.infinity),
      parentUsesSize: true,
    );
    final kept = _kept ??= child.size.height;
    size = constraints.constrain(Size(child.size.width, kept));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    // What is cut off is not there to press.
    if (!size.contains(position)) return false;
    return super.hitTest(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_cut) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      super.paint,
      oldLayer: layer as ClipRectLayer?,
    );
  }

  @override
  void dispose() {
    layer = null;
    super.dispose();
  }
}
