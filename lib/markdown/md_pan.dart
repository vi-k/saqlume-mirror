import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Whether the page under a trackpad's gesture stands still, the gesture
/// scrolling a table sideways: said by [MdSidewaysPan], which follows the
/// gesture, and heard by [MdPanPhysics] of what scrolls the page.
final class MdPanLock {
  var _holds = false;

  /// The way kept from the page while the gesture leant sideways, its axis
  /// not chosen yet: the page's again if it turns out to go up or down.
  var _held = 0.0;

  void _release() {
    _holds = false;
    _held = 0;
  }
}

/// The physics of a page whose tables scroll sideways: a gesture that does
/// ([MdPanLock]) neither moves the page nor flings it.
///
/// The page's recognizer is alone in the arena and takes a gesture from its
/// first pixel. One for the other axis beside it would make both wait out
/// the slop and lose the first line of a scroll up or down, so the sideways
/// gesture is followed beside it and the page held here, as the console's
/// is (task 442, `TerminalScrollGestureHandler`).
class MdPanPhysics extends ScrollPhysics {
  const MdPanPhysics(this._lock, {super.parent});

  final MdPanLock _lock;

  @override
  MdPanPhysics applyTo(ScrollPhysics? ancestor) =>
      MdPanPhysics(_lock, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (_lock._holds) {
      _lock._held += offset;
      return 0;
    }
    final held = _lock._held;
    _lock._held = 0;
    return super.applyPhysicsToUserOffset(position, offset + held);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) => super.createBallisticSimulation(position, _lock._holds ? 0 : velocity);
}

/// Scrolls a sideways node with a trackpad's gesture: level with the
/// fingers, one axis a gesture, coasting after it by the platform's physics
/// to the node's end, as the console does (task 445, the owner's «может,
/// нам в Беседе сделать также?»).
///
/// Its events are to come from a [Listener] under the page's [Scrollable]:
/// it hears an event before the page's recognizer does, so the page finds
/// [MdPanLock] as the event left it.
final class MdSidewaysPan {
  MdSidewaysPan({
    required TickerProvider vsync,
    required this._lock,
    required this._placeOf,
    required this._slideTo,
  }) : _coast = AnimationController.unbounded(vsync: vsync) {
    _coast.addListener(_coasted);
  }

  final MdPanLock _lock;

  /// Where a node is scrolled to; null for one not sideways now.
  final double? Function(int node) _placeOf;

  /// Scrolls a node, no further than its ends; whether it stands where
  /// asked.
  final bool Function(int node, double to) _slideTo;

  final AnimationController _coast;
  int? _coasting;

  /// The node under the fingers; null over none, and once it is gone.
  int? _node;

  /// The axis the gesture scrolls; null till it has moved far enough to
  /// tell.
  Axis? _axis;

  /// The way of the fingers since the gesture began, summed from the steps:
  /// an event's localPan is transformed as a place, and adds where the view
  /// stands in the window (task 442).
  var _way = Offset.zero;

  VelocityTracker? _velocity;
  ScrollPhysics _physics = const ScrollPhysics();
  var _carried = 0.0;
  var _gesture = 0;

  bool get _leansSideways => _way.dx.abs() > _way.dy.abs();

  /// The fingers are down over [node], or over none that is sideways: the
  /// gesture is the page's then.
  void start(
    PointerPanZoomStartEvent event,
    int? node, {
    required ScrollBehavior behavior,
    required BuildContext context,
  }) {
    final speed = _coasting != null && _coasting == node
        ? _coast.velocity
        : 0.0;
    stop();
    _lock._release();
    _gesture++;
    _node = node;
    _axis = null;
    _way = Offset.zero;
    _physics = behavior.getScrollPhysics(context);
    _carried = speed == 0 ? 0 : _physics.carriedMomentum(speed);
    _velocity = node == null
        ? null
        : (behavior.velocityTrackerBuilder(context)(event)
            ..addPosition(event.timeStamp, Offset.zero));
  }

  void update(PointerPanZoomUpdateEvent event) {
    final node = _node;
    if (node == null) return;
    final step = event.localPanDelta;
    _way += step;
    _velocity?.addPosition(event.timeStamp, _way);
    switch (_axis) {
      case Axis.vertical:
        return;
      case Axis.horizontal:
        _slideBy(node, -step.dx);
      case null:
        if (_way.distance >= kTouchSlop) {
          _axis = _leansSideways ? Axis.horizontal : Axis.vertical;
          if (_leansSideways) _slideBy(node, -_way.dx);
        }
    }
    _lock._holds = _axis == null ? _leansSideways : _axis == Axis.horizontal;
  }

  void _slideBy(int node, double by) {
    if (_placeOf(node) case final at?) _slideTo(node, at + by);
  }

  void end(PointerPanZoomEndEvent event) {
    final node = _node;
    final estimate = _velocity?.getVelocityEstimate();
    if (node != null && _axis == Axis.horizontal && estimate != null) {
      _fling(node, estimate);
    }
    _node = null;
    _velocity = null;
    if (!_lock._holds) return;
    // The page's recognizer hears of the end after this: held till then, it
    // is flung by nobody. One too short to choose its axis, but aside, is
    // nobody's either.
    final gesture = _gesture;
    scheduleMicrotask(() {
      if (gesture == _gesture) _lock._release();
    });
  }

  /// The fling of [HorizontalDragGestureRecognizer] and
  /// [ScrollDragController], in the physics of the platform.
  void _fling(int node, VelocityEstimate estimate) {
    final at = _placeOf(node);
    final fingers = estimate.pixelsPerSecond.dx;
    if (at == null ||
        fingers.abs() <= _physics.minFlingVelocity ||
        estimate.offset.dx.abs() <= _physics.minFlingDistance) {
      return;
    }
    var speed = -fingers.clamp(
      -_physics.maxFlingVelocity,
      _physics.maxFlingVelocity,
    );
    if (speed.sign == _carried.sign && speed.abs() > _carried.abs() / 2) {
      speed += _carried;
    }
    // No edge near: at the node's end it stops, as a table does not spring.
    const far = 1e6;
    final simulation = _physics.createBallisticSimulation(
      FixedScrollMetrics(
        minScrollExtent: at - far,
        maxScrollExtent: at + far,
        pixels: at,
        viewportDimension: 0,
        axisDirection: AxisDirection.right,
        devicePixelRatio: 1,
      ),
      speed,
    );
    if (simulation == null) return;
    _coasting = node;
    unawaited(_coast.animateWith(simulation));
  }

  void _coasted() {
    final node = _coasting;
    if (node != null && !_slideTo(node, _coast.value)) stop();
  }

  /// Stops the coasting: at a press, a wheel, fingers put on the trackpad.
  void stop() {
    _coasting = null;
    _coast.stop();
  }

  /// Takes the gesture and the coasting to where [now] says their node is in
  /// a new text; they end with a node that is gone.
  void carry(int? Function(int node) now) {
    if (_node case final node?) _node = now(node);
    if (_coasting case final node?) {
      _coasting = now(node);
      if (_coasting == null) _coast.stop();
    }
  }

  void dispose() => _coast.dispose();
}
