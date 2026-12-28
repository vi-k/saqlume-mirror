import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, mapEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Where a widget over a [MdGridView]'s text stands by its source line.
enum MdOverSpot {
  /// On the blank lines kept under the line ([MdOver.rooms]), from the
  /// text's left edge to the view's right one.
  room,

  /// On the two cells between the line's number, or the sign of what it is
  /// in a file's changes, and its text.
  margin,

  /// On two cells after the line's last character, at the view's right edge
  /// at the furthest.
  end,

  /// In the text look, on the blank lines kept for a node's pictures
  /// (`MdLayout.pictureRows`), from the left of its text (task 517): the
  /// item's line is the node's number, and the widget is as large as it
  /// makes itself. The presses on it are the grid's ([RenderMdOver.covers]).
  picture,
}

/// A widget over the text, at source line [line], 0 for the first.
class MdOverItem {
  const MdOverItem({
    required this.line,
    required this.spot,
    required this.child,
    this.key,
  });

  final int line;
  final MdOverSpot spot;
  final Widget child;

  /// What it is, for its state to go with it as others come and go.
  final Key? key;
}

/// A widget on [MdOverSpot.margin] of the line [line] says, and nowhere while
/// it says none: the line under the pointer, which each step of a scroll
/// changes. The widget goes to another line by a paint alone.
typedef MdOverPointed = ({ValueListenable<int?> line, Widget child});

/// What the owner of a [MdGridView] lays over its text in the source look:
/// the comments on the lines of a file's changes (task 382).
class MdOver {
  const MdOver({
    this.rooms = const {},
    this.items = const [],
    this.pointed,
    this.picked,
  });

  /// How many blank lines are kept under each source line, by its number
  /// from 0 (`MdLayout.rooms`): they take no number, no ground and no copy.
  final Map<int, int> rooms;
  final List<MdOverItem> items;
  final MdOverPointed? pointed;

  /// The source lines, both ends taken in, marked by a strip at the view's
  /// left edge: the ones a comment is being written on.
  final ({int first, int last})? picked;
}

/// What a room is measured by before the text is laid out: the width of a
/// widget on it, and the height of a line.
typedef MdOverSpace = ({double width, double line});

/// The text's grid as [MdOverLayer] sees it, in its own coordinates.
abstract interface class MdOverGround {
  /// Where a widget at [line] on [spot] stands now, and how large it is;
  /// null while the line, or its room, is not laid out.
  Rect? overRect(int line, MdOverSpot spot);

  /// Told when the lines are laid out anew.
  set onMoved(VoidCallback? told);
}

/// A grid with the widgets of an [MdOver] over it, each where its line is
/// as the text scrolls: placed when painted, from the grid's own scroll, so
/// that none is a frame behind its line.
class MdOverLayer extends MultiChildRenderObjectWidget {
  MdOverLayer({
    super.key,
    required Widget grid,
    required this.scroll,
    required this.over,
    required this.space,
    required this.pixelRatio,
  }) : super(
         children: [
           grid,
           for (final item in over.items)
             _Spot(
               key: item.key,
               line: item.line,
               spot: item.spot,
               child: item.child,
             ),
           if (over.pointed case final pointed?)
             _Spot(
               key: const ValueKey('pointed'),
               line: null,
               spot: MdOverSpot.margin,
               child: pointed.child,
             ),
         ],
       );

  /// The scroll the grid is drawn by.
  final ViewportOffset scroll;
  final MdOver over;
  final MdOverSpace space;

  /// The screen's pixels a point: a picture is drawn on whole ones.
  final double pixelRatio;

  @override
  RenderMdOver createRenderObject(BuildContext context) => RenderMdOver(
    scroll: scroll,
    rooms: over.rooms,
    space: space,
    pixelRatio: pixelRatio,
    pointed: over.pointed?.line,
  );

  @override
  void updateRenderObject(BuildContext context, RenderMdOver renderObject) =>
      renderObject
        ..scroll = scroll
        ..rooms = over.rooms
        ..space = space
        ..pixelRatio = pixelRatio
        ..pointed = over.pointed?.line;
}

class _Spot extends ParentDataWidget<_SpotData> {
  const _Spot({
    super.key,
    required this.line,
    required this.spot,
    required super.child,
  });

  /// None for the widget that goes with the pointer ([MdOver.pointed]).
  final int? line;
  final MdOverSpot spot;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _SpotData;
    if (data.line == line && data.spot == spot) return;
    data
      ..line = line
      ..spot = spot;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => MdOverLayer;
}

class _SpotData extends ContainerBoxParentData<RenderBox> {
  int? line;
  MdOverSpot spot = MdOverSpot.room;
}

/// Draws [MdOverLayer]. Its first child is the grid, which it takes the
/// size of.
class RenderMdOver extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SpotData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SpotData> {
  RenderMdOver({
    required this._scroll,
    required this._rooms,
    required this._space,
    required this._pixelRatio,
    this._pointed,
  });

  ViewportOffset _scroll;
  set scroll(ViewportOffset value) {
    if (identical(value, _scroll)) return;
    if (attached) _scroll.removeListener(_moved);
    _scroll = value;
    if (attached) _scroll.addListener(_moved);
    _moved();
  }

  Map<int, int> _rooms;
  set rooms(Map<int, int> value) {
    if (mapEquals(value, _rooms)) return;
    _rooms = value;
    markNeedsLayout();
  }

  MdOverSpace _space;
  set space(MdOverSpace value) {
    if (value == _space) return;
    _space = value;
    markNeedsLayout();
  }

  double _pixelRatio;
  set pixelRatio(double value) {
    if (value == _pixelRatio) return;
    _pixelRatio = value;
    markNeedsPaint();
  }

  /// The line of the widget that goes with the pointer ([MdOver.pointed]).
  ValueListenable<int?>? _pointed;
  set pointed(ValueListenable<int?>? value) {
    if (identical(value, _pointed)) return;
    if (attached) _pointed?.removeListener(_moved);
    _pointed = value;
    if (attached) _pointed?.addListener(_moved);
    _moved();
  }

  MdOverGround? _ground;

  void _moved() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scroll.addListener(_moved);
    _pointed?.addListener(_moved);
  }

  @override
  void detach() {
    _scroll.removeListener(_moved);
    _pointed?.removeListener(_moved);
    _ground?.onMoved = null;
    _ground = null;
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SpotData) child.parentData = _SpotData();
  }

  @override
  void performLayout() {
    final grid = firstChild!;
    if (!identical(_ground, grid)) {
      _ground?.onMoved = null;
      _ground = grid as MdOverGround..onMoved = _moved;
    }
    grid.layout(constraints, parentUsesSize: true);
    size = grid.size;
    for (
      var child = childAfter(grid);
      child != null;
      child = childAfter(child)
    ) {
      final data = child.parentData! as _SpotData;
      // A picture's size is its own: its node may not be laid out yet, and
      // the grid lays more of them out without this layer.
      child.layout(switch (data.spot) {
        MdOverSpot.picture => const BoxConstraints(),
        MdOverSpot.room => BoxConstraints.tight(
          Size(_space.width, (_rooms[data.line] ?? 0) * _space.line),
        ),
        final spot => BoxConstraints.tight(
          _ground!.overRect(0, spot)?.size ?? Size.zero,
        ),
      }, parentUsesSize: true);
    }
  }

  /// Where the place of [child] is now; null while it has none laid out.
  Rect? _rectOf(RenderBox child) {
    final data = child.parentData! as _SpotData;
    final line = data.line ?? _pointed?.value;
    return line == null ? null : _ground?.overRect(line, data.spot);
  }

  /// Where [child] stands now; null when no part of it is in sight.
  Offset? _placeOf(RenderBox child) {
    final rect = _rectOf(child);
    if (rect == null || child.size.isEmpty) return null;
    if (rect.top >= size.height || rect.top + child.size.height <= 0) {
      return null;
    }
    return rect.topLeft;
  }

  /// Whether a widget over the text that takes its own presses is at
  /// [local]: any but a picture.
  bool covers(Offset local) {
    for (
      var child = childAfter(firstChild!);
      child != null;
      child = childAfter(child)
    ) {
      if ((child.parentData! as _SpotData).spot == MdOverSpot.picture) continue;
      final at = _placeOf(child);
      if (at != null && (at & child.size).contains(local)) return true;
    }
    return false;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final grid = firstChild!;
    context.paintChild(grid, offset);
    if (childCount == 1) return;
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) {
        for (
          var child = childAfter(grid);
          child != null;
          child = childAfter(child)
        ) {
          final at = _placeOf(child);
          if (at == null) continue;
          final place = offset + at;
          final data = child.parentData! as _SpotData;
          context.paintChild(
            child,
            data.spot == MdOverSpot.picture ? _onPixels(place) : place,
          );
        }
      },
      oldLayer: _clip.layer,
    );
  }

  /// [at] on whole pixels: between them, as a scroll or a list's indent
  /// leaves it, a picture at its own size is blurred.
  Offset _onPixels(Offset at) => Offset(
    (at.dx * _pixelRatio).roundToDouble() / _pixelRatio,
    (at.dy * _pixelRatio).roundToDouble() / _pixelRatio,
  );

  final _clip = LayerHandle<ClipRectLayer>();

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (
      var child = lastChild;
      child != null && child != firstChild;
      child = childBefore(child)
    ) {
      final at = _placeOf(child);
      if (at == null) continue;
      final box = child;
      if (result.addWithPaintOffset(
        offset: at,
        position: position,
        hitTest: (result, position) => box.hitTest(result, position: position),
      )) {
        return true;
      }
    }
    return firstChild!.hitTest(result, position: position);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (identical(child, firstChild)) return;
    final rect = _rectOf(child);
    // Out of what is laid out, it is far under the view, not at its top.
    final at = rect?.topLeft ?? Offset(0, math.max(1, size.height) * 2);
    transform.translateByDouble(at.dx, at.dy, 0, 1);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(firstChild!);
    for (
      var child = childAfter(firstChild!);
      child != null;
      child = childAfter(child)
    ) {
      if (_placeOf(child) != null) visitor(child);
    }
  }
}
