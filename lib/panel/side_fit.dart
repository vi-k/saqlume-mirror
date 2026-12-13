import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// How a block of a side takes its part of the side's height. The side
/// never scrolls: the owner's word of 2026-11-09, «панель не должна
/// скроллиться. длинные блоки ограничиваются и скороллятся внутри». See
/// `docs/records/2026-11-09-panel-fit-design.md`.
enum FitRole {
  /// As tall as it is, always: the Sleep line, the charts.
  rigid,

  /// All it needs, sharing the side with none but the rigid ones: the
  /// agents. The owner's word of 2026-11-09, «агенты - исключение. забирают
  /// всегда всё, что нужно. не делятся ни с кем, кроме жёстких».
  greedy,

  /// What the rest leave, shared evenly among the lists and never more than
  /// a list needs.
  shared,
}

/// What a block asks of the side: [natural] is all of it, [head] all of it
/// but its rows.
typedef FitAsk = ({FitRole role, double natural, double head});

/// How tall each of [asks] stands in a side [room] tall.
///
/// All of them as tall as they are when they fit. Otherwise the rigid ones
/// take theirs and the greedy ones all they need, leaving the shared ones no
/// less than their heads. The shared ones take the rest: each first its
/// floor — the head and [floorRows] of rows, or all of it when shorter — and
/// then up to one level, so that a list shorter than an even part is drawn
/// whole and the long ones share what is left evenly. When even the floors
/// do not fit, the shared ones go down to their heads from the bottom up.
List<double> fitHeights(
  List<FitAsk> asks,
  double room, {
  required double floorRows,
}) {
  final heights = [for (final ask in asks) ask.natural];
  if (heights.fold(0.0, (sum, height) => sum + height) <= room) {
    return heights;
  }
  var left = room;
  for (final ask in asks) {
    if (ask.role == FitRole.rigid) left -= ask.natural;
  }
  final shared = [
    for (final (at, ask) in asks.indexed)
      if (ask.role == FitRole.shared) at,
  ];
  final greedy = [
    for (final (at, ask) in asks.indexed)
      if (ask.role == FitRole.greedy) at,
  ];
  var heads = 0.0;
  for (final at in shared) {
    heads += asks[at].head;
  }
  for (final at in greedy.reversed) {
    heads += asks[at].head;
  }
  for (final at in greedy) {
    final ask = asks[at];
    heads -= ask.head;
    final height = math.min(ask.natural, math.max(ask.head, left - heads));
    heights[at] = height;
    left -= height;
  }
  double floor(int at) => math.min(asks[at].natural, asks[at].head + floorRows);
  final standing = [...shared];
  var collapsed = 0.0;
  double floors() => standing.fold(0.0, (sum, at) => sum + floor(at));
  while (standing.isNotEmpty && floors() + collapsed > left) {
    final at = standing.removeLast();
    heights[at] = asks[at].head;
    collapsed += asks[at].head;
  }
  if (standing.isEmpty) return heights;
  final share = left - collapsed;
  double level(double at) =>
      standing.fold(0.0, (sum, i) => sum + at.clamp(floor(i), asks[i].natural));
  var low = 0.0;
  var high = standing.fold(0.0, (most, i) => math.max(most, asks[i].natural));
  if (level(high) <= share) {
    low = high;
  } else {
    for (var step = 0; step < 50; step++) {
      final middle = (low + high) / 2;
      if (level(middle) <= share) {
        low = middle;
      } else {
        high = middle;
      }
    }
  }
  for (final at in standing) {
    heights[at] = low.clamp(floor(at), asks[at].natural);
  }
  return heights;
}

/// What one block and its side tell each other: the block's heights as last
/// laid out, and the most its rows may take.
class FitSlot {
  FitSlot(this.role);

  final FitRole role;

  /// The most the block's rows may take; all of them when null.
  double? get ceiling => _ceiling;
  double? _ceiling;

  /// Whether the rows keep exactly [ceiling], shrunk or not: the side is
  /// holding still under the pointer.
  bool _held = false;

  bool _measured = false;
  double _block = 0;

  /// How tall the side stood at its last layout: lazy rows
  /// ([FitRows.slivers]) with no ceiling lay out in it, so that a list
  /// longer than the side is not built whole to be measured.
  double _room = double.infinity;
  double _rowsShown = 0;
  double _rowsContent = 0;
  _RenderFitWindow? _window;

  /// How tall the block would stand with all of its rows.
  double get _natural => _block - _rowsShown + _rowsContent;

  /// How tall it stands with none of them.
  double get _head => _block - _rowsShown;
}

/// Gives [child] — one block of a side — its [slot]: the first
/// `CompactBlock` inside takes it, and draws its rows in a [FitRows].
class BlockFit extends StatelessWidget {
  const BlockFit({super.key, required this.slot, required this.child});

  final FitSlot slot;
  final Widget child;

  /// The slot of the block around [context], if no block inside it has taken
  /// it already.
  static FitSlot? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FitScope>()?.slot;

  /// [child] with no slot to take: a block takes its slot, so that a block
  /// drawn inside it — in a card beside a row — does not take it too.
  static Widget none({required Widget child}) =>
      _FitScope(slot: null, child: child);

  @override
  Widget build(BuildContext context) => _FitScope(
    slot: slot,
    child: _FitMeasure(slot: slot, child: child),
  );
}

class _FitScope extends InheritedWidget {
  const _FitScope({required this.slot, required super.child});

  final FitSlot? slot;

  @override
  bool updateShouldNotify(_FitScope old) => slot != old.slot;
}

/// Tells [slot] how tall the block stands.
class _FitMeasure extends SingleChildRenderObjectWidget {
  const _FitMeasure({required this.slot, super.child});

  final FitSlot slot;

  @override
  _RenderFitMeasure createRenderObject(BuildContext context) =>
      _RenderFitMeasure(slot);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFitMeasure renderObject,
  ) {
    renderObject.slot = slot;
  }
}

class _RenderFitMeasure extends RenderProxyBox {
  _RenderFitMeasure(this._slot);

  FitSlot _slot;

  set slot(FitSlot value) {
    if (value == _slot) return;
    _slot._measured = false;
    _slot = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    _slot
      .._block = size.height
      .._measured = true;
  }

  @override
  void detach() {
    _slot._measured = false;
    super.detach();
  }
}

/// The rows of a block in a side, in a window as tall as the side gives
/// them ([FitSlot.ceiling]), scrolling inside it.
///
/// The window takes all the side gives, no air left under the block: a
/// row at its edge may stand cut. The owner, 2026-11-29, on the air a cut
/// to whole rows left: «да, убери во всех панелях».
class FitRows extends StatelessWidget {
  const FitRows({super.key, required this.slot, required Widget this.child})
    : slivers = null,
      controller = null;

  /// Rows built as they come into view, as a [ListView] builds them: a
  /// thousand archived tasks build the few in the window and some past it
  /// (task 82). The side is told how tall all of them would stand — the
  /// rows built and an estimate of the rest, exact when all of them fit.
  /// With no ceiling they lay out in the side's height, not in all of
  /// theirs.
  const FitRows.slivers({
    super.key,
    required this.slot,
    required List<Widget> this.slivers,
    this.controller,
  }) : child = null;

  final FitSlot slot;
  final Widget? child;
  final List<Widget>? slivers;

  /// The rows' scroll, for the body to bring a row into view; its own when
  /// none.
  final ScrollController? controller;

  /// The slot of the block around [context] whose body builds its rows
  /// itself, in [FitRows.slivers] ([CompactBlock.body]'s `lazy`); none out
  /// of a side and in the rows of one.
  static FitSlot? lazySlotOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LazyScope>()?.slot;

  /// Hands [slot] to the body in [child], which builds its rows lazily.
  static Widget lazyScope({required FitSlot slot, required Widget child}) =>
      _LazyScope(slot: slot, child: child);

  @override
  Widget build(BuildContext context) => switch (slivers) {
    null => _FitWindow(
      slot: slot,
      lazy: false,
      child: _Scrolled(
        child: _FitContent(slot: slot, child: child),
      ),
    ),
    final slivers => _FitWindow(
      slot: slot,
      lazy: true,
      child: _LazyScope(
        slot: null,
        child: _LazyScrolled(
          slot: slot,
          slivers: slivers,
          controller: controller,
        ),
      ),
    ),
  };
}

class _LazyScope extends InheritedWidget {
  const _LazyScope({required this.slot, required super.child});

  final FitSlot? slot;

  @override
  bool updateShouldNotify(_LazyScope old) => slot != old.slot;
}

/// [slivers] in a viewport as tall as they are within the window, the
/// side told how tall all of them would stand ([_FitLazyContent]).
class _LazyScrolled extends StatefulWidget {
  const _LazyScrolled({
    required this.slot,
    required this.slivers,
    required this.controller,
  });

  final FitSlot slot;
  final List<Widget> slivers;
  final ScrollController? controller;

  @override
  State<_LazyScrolled> createState() => _LazyScrolledState();
}

class _LazyScrolledState extends State<_LazyScrolled> {
  ScrollController? _own;

  ScrollController get _controller =>
      widget.controller ?? (_own ??= ScrollController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return _FitLazyContent(
      slot: widget.slot,
      controller: controller,
      child: CustomScrollView(
        controller: controller,
        // On the viewport alone, not on the rows ([_noBar]). It lays the
        // physics of the behaviour around over itself a second time
        // (`Scrollable._updatePosition`), which scrolls and springs back the
        // same; a [ScrollConfiguration] instead would need one around each
        // sliver, carrying the slivers' keys.
        scrollBehavior: _noBar(ScrollConfiguration.of(context)),
        shrinkWrap: true,
        slivers: widget.slivers,
      ),
    );
  }
}

/// Tells [slot] how tall all of the lazy rows would stand: the viewport as
/// tall as they are, or as the window, and what scrolls past it, estimated
/// for the rows not built.
class _FitLazyContent extends SingleChildRenderObjectWidget {
  const _FitLazyContent({
    required this.slot,
    required this.controller,
    super.child,
  });

  final FitSlot slot;
  final ScrollController controller;

  @override
  _RenderFitLazyContent createRenderObject(BuildContext context) =>
      _RenderFitLazyContent(slot, controller);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFitLazyContent renderObject,
  ) {
    renderObject
      ..slot = slot
      ..controller = controller;
  }
}

class _RenderFitLazyContent extends RenderProxyBox {
  _RenderFitLazyContent(this.slot, this.controller);

  FitSlot slot;
  ScrollController controller;

  @override
  void performLayout() {
    super.performLayout();
    var past = 0.0;
    if (controller.hasClients) {
      final position = controller.position;
      if (position.hasContentDimensions) {
        past = math.max(
          0.0,
          position.maxScrollExtent - position.minScrollExtent,
        );
      }
    }
    slot._rowsContent = size.height + past;
  }
}

/// [child] scrolling in a window, a row at its edge cut there: no fade
/// over it, «кажется, у блоков есть fading внизу. убери» (the owner,
/// 2026-11-29), the fade's ground reading as air under the block.
class _Scrolled extends StatefulWidget {
  const _Scrolled({required this.child});

  final Widget child;

  @override
  State<_Scrolled> createState() => _ScrolledState();
}

class _ScrolledState extends State<_Scrolled> {
  final _controller = _RowsController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A [SingleChildScrollView] takes no behaviour of its own: the one
    // without a scrollbar stands over it, and the rows get the one around
    // the block back, for a view inside them to keep its own ([_noBar]).
    final around = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: _noBar(around),
      child: SingleChildScrollView(
        controller: _controller,
        child: ScrollConfiguration(behavior: around, child: widget.child),
      ),
    );
  }
}

/// [around] with no scrollbar: a block's rows scroll without one. The owner,
/// task 286 (2026-12-13): «убрать полосы прокрутки в блоках панели», asked
/// where to keep one: «убрать во всех блоках». The rows' cut edge says there
/// are more; the long blocks load their rows as they go, the tracker's with
/// an estimated length, and a thumb would jump and misstate where they stand.
ScrollBehavior _noBar(ScrollBehavior around) =>
    around.copyWith(scrollbars: false);

/// Gives the rows a [_RowsPosition].
class _RowsController extends ScrollController {
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _RowsPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

/// The rows' position, that a running scroll brings back from past an edge
/// itself.
///
/// A [SingleChildScrollView] puts a position past an edge onto the edge on
/// every layout, at once. A block's rows are laid out again while they move —
/// a row under the pointer lights up, a card opens — and so a spring coming
/// back from past the top lost its way there midway, and the fling it went on
/// with flung the list from the edge on down, where it stopped: the top row
/// half under the block's title, the further the faster the flick. The owner,
/// 2026-12-01: «при скролле в трекере на самый верх происходит отскок от
/// верхнего края. чем больше скорость скролли, тем на большее расстояние
/// отскакивает». While a drag or a fling runs, the edge is the physics' to
/// keep, as in a [ListView]; a position at rest is put on it as before.
class _RowsPosition extends ScrollPositionWithSingleContext {
  _RowsPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  @override
  void correctBy(double correction) {
    final activity = this.activity;
    if (activity != null && activity is! IdleScrollActivity) return;
    super.correctBy(correction);
  }
}

/// Tells [slot] how tall all of the rows are.
class _FitContent extends SingleChildRenderObjectWidget {
  const _FitContent({required this.slot, super.child});

  final FitSlot slot;

  @override
  _RenderFitContent createRenderObject(BuildContext context) =>
      _RenderFitContent(slot);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFitContent renderObject,
  ) {
    renderObject.slot = slot;
  }
}

class _RenderFitContent extends RenderProxyBox {
  _RenderFitContent(this.slot);

  FitSlot slot;

  @override
  void performLayout() {
    super.performLayout();
    slot._rowsContent = size.height;
  }
}

class _FitWindow extends SingleChildRenderObjectWidget {
  const _FitWindow({required this.slot, required this.lazy, super.child});

  final FitSlot slot;

  /// Whether the rows are built as they show: with no ceiling they lay out
  /// in the side's height rather than in all of theirs.
  final bool lazy;

  @override
  _RenderFitWindow createRenderObject(BuildContext context) =>
      _RenderFitWindow(slot, lazy);

  @override
  void updateRenderObject(BuildContext context, _RenderFitWindow renderObject) {
    renderObject
      ..slot = slot
      ..lazy = lazy;
  }
}

class _RenderFitWindow extends RenderProxyBox {
  _RenderFitWindow(this._slot, this._lazy);

  FitSlot _slot;

  bool _lazy;

  set lazy(bool value) {
    if (value == _lazy) return;
    _lazy = value;
    markNeedsLayout();
  }

  set slot(FitSlot value) {
    if (value == _slot) return;
    _leave();
    _slot = value;
    if (attached) _slot._window = this;
    markNeedsLayout();
  }

  void _leave() {
    if (_slot._window != this) return;
    _slot
      .._window = null
      .._rowsShown = 0
      .._rowsContent = 0;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _slot._window = this;
  }

  @override
  void detach() {
    _leave();
    super.detach();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      _slot._rowsShown = size.height;
      return;
    }
    final ceiling = _slot._ceiling;
    final most = math.min(
      constraints.maxHeight,
      ceiling ?? (_lazy ? _slot._room : double.infinity),
    );
    child.layout(
      constraints.copyWith(minHeight: 0, maxHeight: most),
      parentUsesSize: true,
    );
    var height = child.size.height;
    if (_slot._held && ceiling != null) height = math.max(height, ceiling);
    size = constraints.constrain(Size(child.size.width, height));
    _slot._rowsShown = size.height;
  }
}

/// The blocks of a side, top down, in the side's height and never past it:
/// the side does not scroll. Each block in a [BlockFit] with one of [slots];
/// see [fitHeights] for how they share the height.
///
/// While [frozen] — the pointer on a block, a card beside a row open — the
/// blocks stand still: a block's rows keep the room they have, grown or
/// shrunk, and whatever they are past it scrolls inside the block. All but
/// [holding], the block under the pointer: what the owner's press there
/// adds to it shows, so its rows may grow into the air under the last block,
/// and no further.
class SideFit extends MultiChildRenderObjectWidget {
  const SideFit({
    super.key,
    required this.slots,
    required this.frozen,
    required this.floorRows,
    this.holding,
    this.top = 0,
    this.bottom = 0,
    super.children,
  });

  /// The blocks' slots, top down.
  final List<FitSlot> slots;
  final bool frozen;
  final FitSlot? holding;

  /// How tall the rows a shared list keeps at least are.
  final double floorRows;

  /// The air over the first block and under the last.
  final double top;
  final double bottom;

  @override
  RenderSideFit createRenderObject(BuildContext context) =>
      RenderSideFit(slots, frozen, floorRows, top, bottom, holding);

  @override
  void updateRenderObject(BuildContext context, RenderSideFit renderObject) {
    renderObject
      ..slots = slots
      ..frozen = frozen
      ..holding = holding
      ..floorRows = floorRows
      ..top = top
      ..bottom = bottom;
  }
}

class _SideFitParentData extends ContainerBoxParentData<RenderBox> {}

class RenderSideFit extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SideFitParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SideFitParentData> {
  RenderSideFit(
    this._slots,
    this._frozen,
    this._floorRows,
    this._top,
    this._bottom,
    this._holding,
  );

  List<FitSlot> _slots;

  set slots(List<FitSlot> value) {
    if (listEquals(value, _slots)) return;
    _slots = value;
    markNeedsLayout();
  }

  bool _frozen;

  set frozen(bool value) {
    if (value == _frozen) return;
    _frozen = value;
    markNeedsLayout();
  }

  FitSlot? _holding;

  set holding(FitSlot? value) {
    if (value == _holding) return;
    _holding = value;
    markNeedsLayout();
  }

  double _floorRows;

  set floorRows(double value) {
    if (value == _floorRows) return;
    _floorRows = value;
    markNeedsLayout();
  }

  double _top;

  set top(double value) {
    if (value == _top) return;
    _top = value;
    markNeedsLayout();
  }

  double _bottom;

  set bottom(double value) {
    if (value == _bottom) return;
    _bottom = value;
    markNeedsLayout();
  }

  /// Whether the heights were held at the last layout.
  bool _wasFrozen = false;

  /// Whether the blocks stand past the bottom, and are cut there.
  bool _overflows = false;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SideFitParentData) {
      child.parentData = _SideFitParentData();
    }
  }

  /// Lays every block out as tall as it likes, its rows within their
  /// ceilings, and gives how tall they all stand, air included.
  double _layOut(double width) {
    final loose = BoxConstraints.tightFor(width: width);
    var height = _top + _bottom;
    var child = firstChild;
    while (child != null) {
      child.layout(loose, parentUsesSize: true);
      height += child.size.height;
      child = childAfter(child);
    }
    return height;
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final room = constraints.hasBoundedHeight
        ? constraints.maxHeight
        : double.infinity;
    for (final slot in _slots) {
      if (slot._room == room) continue;
      final window = slot._window;
      invokeLayoutCallback<BoxConstraints>((_) {
        slot._room = room;
        if (window != null && window._lazy) window.markNeedsLayout();
      });
    }
    var total = _layOut(width);
    if (constraints.hasBoundedHeight && _fit(total, constraints.maxHeight)) {
      total = _layOut(width);
    }
    var y = _top;
    var child = firstChild;
    while (child != null) {
      (child.parentData! as _SideFitParentData).offset = Offset(0, y);
      y += child.size.height;
      child = childAfter(child);
    }
    size = constraints.constrain(
      Size(width, constraints.hasBoundedHeight ? constraints.maxHeight : total),
    );
    _overflows = total > size.height + 0.5;
  }

  /// Sets the slots' ceilings for a side [height] tall whose blocks stand
  /// [total] tall now. Whether any changed.
  bool _fit(double total, double height) {
    final present = [
      for (final slot in _slots)
        if (slot._measured) slot,
    ];
    final ceilings = <FitSlot, (double?, bool)>{};
    if (_frozen) {
      for (final slot in present) {
        if (slot.role == FitRole.rigid || slot._window == null) continue;
        if (slot == _holding) {
          // Its rows and the air under the last block: all the side but the
          // rest of it, which stands still. Counted from the rest, not from
          // the rows as they stand: rows grown at this very layout would
          // count as room they already had, and push the blocks under them
          // out of the side.
          final room = math.max(0.0, height - (total - slot._rowsShown));
          ceilings[slot] = (
            slot._rowsContent > room + 0.5 ? room : null,
            false,
          );
        } else if (!slot._held || !_wasFrozen) {
          ceilings[slot] = (slot._rowsShown, true);
        }
      }
      _wasFrozen = true;
    } else {
      _wasFrozen = false;
      var fixed = total;
      for (final slot in present) {
        fixed -= slot._block;
      }
      final asks = [
        for (final slot in present)
          (
            role: slot._window == null ? FitRole.rigid : slot.role,
            natural: slot._natural,
            head: slot._head,
          ),
      ];
      final heights = fitHeights(asks, height - fixed, floorRows: _floorRows);
      for (final (at, slot) in present.indexed) {
        final ask = asks[at];
        final cut =
            ask.role != FitRole.rigid && heights[at] < ask.natural - 0.5;
        ceilings[slot] = (
          cut ? math.max(0.0, heights[at] - ask.head) : null,
          false,
        );
      }
    }
    var changed = false;
    for (final MapEntry(key: slot, value: (ceiling, held))
        in ceilings.entries) {
      final old = slot._ceiling;
      final same =
          held == slot._held &&
          (old == null
              ? ceiling == null
              : ceiling != null && (old - ceiling).abs() < 0.5);
      if (same) continue;
      final window = slot._window;
      invokeLayoutCallback<BoxConstraints>((_) {
        slot
          .._ceiling = ceiling
          .._held = held;
        window?.markNeedsLayout();
      });
      changed = true;
    }
    return changed;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(
    Size(
      constraints.maxWidth,
      constraints.hasBoundedHeight ? constraints.maxHeight : 0,
    ),
  );

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_overflows) {
      _clip.layer = null;
      defaultPaint(context, offset);
      return;
    }
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      defaultPaint,
      oldLayer: _clip.layer,
    );
  }

  final _clip = LayerHandle<ClipRectLayer>();

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}
