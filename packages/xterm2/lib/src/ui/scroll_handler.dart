import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:xterm2/core.dart';
import 'package:xterm2/src/ui/controller.dart';
import 'package:xterm2/src/ui/infinite_scroll_view.dart';
import 'package:xterm2/src/ui/pointer_input.dart';

typedef TerminalMouseEventCallback = bool Function(
  TerminalMouseButton button,
  TerminalMouseButtonState state,
  Offset offset, {
  required TerminalMouseModifiers modifiers,
});

/// Routes scrolling gestures either to terminal scrollback or to the running
/// application based on the current terminal modes.
class TerminalScrollGestureHandler extends StatefulWidget {
  const TerminalScrollGestureHandler({
    super.key,
    required this.terminal,
    required this.terminalController,
    required this.sendMouseEvent,
    required this.getScrollPosition,
    required this.getLineHeight,
    required this.getCellWidth,
    this.simulateScroll = true,
    this.mouseWheelSensitivity = 1,
    this.shiftOverridesMouseReporting = false,
    this.touchScrollLinesPerWheelEvent = 1,
    required this.child,
  });

  final Terminal terminal;

  final TerminalController terminalController;

  final TerminalMouseEventCallback sendMouseEvent;

  /// Returns the scroll position of the terminal's main buffer.
  final ScrollPosition? Function() getScrollPosition;

  /// Returns the pixel height of lines in the terminal.
  final double Function() getLineHeight;

  /// Returns the pixel width of cells in the terminal.
  final double Function() getCellWidth;

  /// Whether to simulate scroll events in the terminal when the application
  /// doesn't declare it supports mouse wheel events. true by default as it
  /// is the default behavior of most terminals.
  final bool simulateScroll;

  final int mouseWheelSensitivity;
  final bool shiftOverridesMouseReporting;

  /// Lines of touch travel that produce one wheel report for the application.
  ///
  /// A mouse wheel notch is one report, and most TUIs move a few lines per
  /// report, so a finger mapped one report per line outruns the content it is
  /// dragging. Mouse and trackpad deltas are not scaled by this.
  final int touchScrollLinesPerWheelEvent;

  final Widget child;

  @override
  State<TerminalScrollGestureHandler> createState() =>
      _TerminalScrollGestureHandlerState();
}

class _TerminalScrollGestureHandlerState
    extends State<TerminalScrollGestureHandler> {
  var handlesApplicationScroll = false;

  /// The variable that tracks the line offset in last scroll event. Used to
  /// determine how many the scroll events should be sent to the terminal.
  var lastLineOffset = 0;

  var horizontalScrollRemainder = 0.0;

  /// This variable tracks the last offset where the scroll gesture started.
  /// Used to calculate the cell offset of the terminal mouse event.
  var lastPointerPosition = Offset.zero;

  /// Device behind the current application-scroll gesture, which decides how
  /// many pixels of travel make one wheel report.
  var lastPointerKind = PointerDeviceKind.mouse;

  /// Raw offset of the infinite scroll view at the last scroll callback.
  var lastScrollPixels = 0.0;

  // Saqlume: F24, a trackpad's sideways scroll. The drag recognizer of the
  // vertical scroll view is alone in the arena and takes a gesture from its
  // first pixel. One for the other axis beside it would make both wait out
  // the slop and lose the first line of a scroll up or down, so the pan is
  // followed here, and [_sidewaysScroll] coasts and carries momentum by the
  // platform's physics as the vertical view does.

  final _sidewaysScroll = ScrollController(keepScrollOffset: false);

  /// Offset of [_sidewaysScroll] at its last scroll callback.
  var _lastSidewaysPixels = 0.0;

  /// The axis the current trackpad gesture scrolls, null until it has moved
  /// far enough to tell. It stays after the fingers lift, for the coasting.
  Axis? _trackpadAxis;

  /// The way of the fingers since the gesture began, in the view's own
  /// pixels. An event's localPan is not it: Flutter transforms the pan as if
  /// it were a place, and adds where the view stands in the window.
  var _trackpadPan = Offset.zero;

  VelocityTracker? _trackpadVelocity;
  ScrollHoldController? _sidewaysHold;
  Drag? _sidewaysDrag;

  @override
  void initState() {
    widget.terminal.addListener(_onTerminalUpdated);
    handlesApplicationScroll = _shouldHandleApplicationScroll();
    super.initState();
  }

  @override
  void dispose() {
    widget.terminal.removeListener(_onTerminalUpdated);
    _sidewaysScroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TerminalScrollGestureHandler oldWidget) {
    if (oldWidget.terminal != widget.terminal) {
      oldWidget.terminal.removeListener(_onTerminalUpdated);
      widget.terminal.addListener(_onTerminalUpdated);
      handlesApplicationScroll = _shouldHandleApplicationScroll();
      lastLineOffset = 0;
      horizontalScrollRemainder = 0;
    }
    super.didUpdateWidget(oldWidget);
  }

  void _onTerminalUpdated() {
    final shouldHandleApplicationScroll = _shouldHandleApplicationScroll();
    if (handlesApplicationScroll == shouldHandleApplicationScroll) return;

    handlesApplicationScroll = shouldHandleApplicationScroll;
    lastLineOffset = 0;
    horizontalScrollRemainder = 0;
    _stopSideways();
    setState(() {});
  }

  /// The application owns scrolling when it draws on the alternate screen or
  /// asked for wheel reports. Cursor visibility says nothing about it: inline
  /// agent TUIs hide the cursor while their transcript lives in scrollback.
  bool _shouldHandleApplicationScroll() {
    return widget.terminal.isUsingAltBuffer ||
        widget.terminal.mouseMode.reportScroll;
  }

  /// Send a single scroll event to the terminal. If [simulateScroll] is true,
  /// then if the application doesn't recognize mouse wheel events, this method
  /// will simulate scroll events by sending up/down arrow keys.
  ///
  /// Scrolling is navigation rather than typing, so a read-only view still
  /// routes it to an application that owns its scroll; only the controller's
  /// pointer policy can withhold it.
  void _sendScrollEvent(bool up) {
    if (!_shouldHandleApplicationScroll() ||
        !widget.terminalController.shouldSendPointerInput(
          PointerInput.scroll,
        )) {
      _scrollMainBuffer(up);
      return;
    }

    final modifiers = _currentModifiers();
    var handled = false;
    if (!modifiers.shift ||
        (!widget.shiftOverridesMouseReporting &&
            widget.terminal.mouseShiftCaptureMode)) {
      handled = widget.sendMouseEvent(
        up ? TerminalMouseButton.wheelUp : TerminalMouseButton.wheelDown,
        TerminalMouseButtonState.down,
        lastPointerPosition,
        modifiers: modifiers,
      );
    }

    if (handled) {
      for (var i = 1; i < widget.mouseWheelSensitivity.clamp(1, 10); i++) {
        widget.sendMouseEvent(
          up ? TerminalMouseButton.wheelUp : TerminalMouseButton.wheelDown,
          TerminalMouseButtonState.down,
          lastPointerPosition,
          modifiers: modifiers,
        );
      }
      return;
    }

    // Shift withheld the report (or the app declined it) while history sits
    // behind the main buffer: the user asked for that history, not for keys.
    if (!widget.terminal.isUsingAltBuffer) {
      _scrollMainBuffer(up);
      return;
    }

    if (widget.simulateScroll) {
      widget.terminal.keyInput(
        up ? TerminalKey.arrowUp : TerminalKey.arrowDown,
      );
    }
  }

  void _scrollMainBuffer(bool up) {
    if (widget.terminal.isUsingAltBuffer) return;

    final position = widget.getScrollPosition();
    if (position == null) return;

    final lineHeight = widget.getLineHeight();
    if (lineHeight <= 0) return;

    final delta = switch (up) {
      true => -lineHeight,
      false => lineHeight,
    };
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    position.jumpTo(target.toDouble());
  }

  void _sendHorizontalScrollEvent(bool left, {required bool keys}) {
    if (!widget.terminalController.shouldSendPointerInput(
      PointerInput.scroll,
    )) {
      return;
    }

    final modifiers = _currentModifiers();
    var handled = false;
    if (!modifiers.shift ||
        (!widget.shiftOverridesMouseReporting &&
            widget.terminal.mouseShiftCaptureMode)) {
      handled = widget.sendMouseEvent(
        switch (left) {
          true => TerminalMouseButton.wheelLeft,
          false => TerminalMouseButton.wheelRight,
        },
        TerminalMouseButtonState.down,
        lastPointerPosition,
        modifiers: modifiers,
      );
    }

    if (handled || !keys) return;
    if (!widget.terminal.isUsingAltBuffer || !widget.simulateScroll) return;

    widget.terminal.keyInput(switch (left) {
      true => TerminalKey.arrowLeft,
      false => TerminalKey.arrowRight,
    });
  }

  TerminalMouseModifiers _currentModifiers() {
    final pressedKeys = HardwareKeyboard.instance.logicalKeysPressed;
    return TerminalMouseModifiers(
      shift: pressedKeys.contains(LogicalKeyboardKey.shiftLeft) ||
          pressedKeys.contains(LogicalKeyboardKey.shiftRight),
      alt: pressedKeys.contains(LogicalKeyboardKey.altLeft) ||
          pressedKeys.contains(LogicalKeyboardKey.altRight),
      control: pressedKeys.contains(LogicalKeyboardKey.controlLeft) ||
          pressedKeys.contains(LogicalKeyboardKey.controlRight),
    );
  }

  double get _applicationScrollUnit {
    final linesPerEvent = switch (lastPointerKind) {
      PointerDeviceKind.touch ||
      PointerDeviceKind.stylus ||
      PointerDeviceKind.invertedStylus =>
        widget.touchScrollLinesPerWheelEvent.clamp(1, 10),
      _ => 1,
    };
    return widget.getLineHeight() * linesPerEvent;
  }

  void _onScroll(double offset) {
    lastScrollPixels = offset;
    final unit = _applicationScrollUnit;
    if (unit <= 0) return;
    final currentLineOffset = offset ~/ unit;

    // Saqlume: F24, the vertical view follows the same gesture, and coasts
    // after it: a gesture that went sideways sends none of that.
    if (_trackpadAxis == Axis.horizontal) {
      lastLineOffset = currentLineOffset;
      return;
    }
    // Still counted from the line before: told if the way turns up or down.
    if (_leansSideways) return;

    final delta = currentLineOffset - lastLineOffset;

    for (var i = 0; i < delta.abs(); i++) {
      _sendScrollEvent(delta < 0);
    }

    lastLineOffset = currentLineOffset;
  }

  /// Re-measures the travel already scrolled in the unit of a new device, so
  /// switching between wheel and finger never replays the whole offset.
  void _adoptPointerKind(PointerDeviceKind kind) {
    if (kind == lastPointerKind) return;
    lastPointerKind = kind;
    _forgetLines();
  }

  /// Counts the lines of a scroll up or down from where the view is now.
  void _forgetLines() {
    final unit = _applicationScrollUnit;
    lastLineOffset = unit <= 0 ? 0 : lastScrollPixels ~/ unit;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    lastPointerPosition = event.localPosition;
    _adoptPointerKind(event.kind);
    if (event is! PointerScrollEvent) return;

    final delta = event.scrollDelta;
    if (delta.dx == 0 || delta.dx.abs() <= delta.dy.abs()) {
      _trackpadAxis = null;
      return;
    }

    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _onHorizontalScroll(delta.dx, keys: true);
    });
  }

  void _onPanZoomStart(PointerPanZoomStartEvent event) {
    lastPointerPosition = event.localPosition;
    _trackpadAxis = null;
    _trackpadPan = Offset.zero;
    horizontalScrollRemainder = 0;
    _trackpadVelocity =
        ScrollConfiguration.of(context).velocityTrackerBuilder(context)(event)
          ..addPosition(event.timeStamp, Offset.zero);
    if (!_sidewaysScroll.hasClients) return;
    final position = _sidewaysScroll.position;
    // The view may have been built anew since, from zero.
    _lastSidewaysPixels = position.pixels;
    _sidewaysHold = position.hold(() => _sidewaysHold = null);
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    _trackpadPan += event.localPanDelta;
    _trackpadVelocity?.addPosition(event.timeStamp, _trackpadPan);
    switch (_trackpadAxis) {
      case Axis.vertical:
        return;
      case Axis.horizontal:
        _dragSideways(event, event.localPanDelta.dx);
      case null:
        final pan = _trackpadPan;
        if (pan.distance < kTouchSlop) return;
        if (!_leansSideways) {
          _trackpadAxis = Axis.vertical;
          _sidewaysHold?.cancel();
          return;
        }
        _trackpadAxis = Axis.horizontal;
        _forgetLines();
        if (!_sidewaysScroll.hasClients) return;
        _sidewaysDrag = _sidewaysScroll.position.drag(
          DragStartDetails(
            globalPosition: event.position,
            localPosition: event.localPosition,
            // A drag of an unknown device would keep the pointer from the
            // terminal while it lasts.
            kind: PointerDeviceKind.trackpad,
          ),
          () => _sidewaysDrag = null,
        );
        _dragSideways(event, pan.dx);
    }
  }

  /// Moves the content with the fingers. The update carries no time: with
  /// one, the physics holds back the first pixels of a drag as its own slop,
  /// and those are waited out here already.
  void _dragSideways(PointerPanZoomUpdateEvent event, double dx) {
    if (dx == 0) return;
    _sidewaysDrag?.update(
      DragUpdateDetails(
        delta: Offset(dx, 0),
        primaryDelta: dx,
        globalPosition: event.position + event.pan,
        localPosition: event.localPosition + _trackpadPan,
        kind: PointerDeviceKind.trackpad,
      ),
    );
  }

  void _onPanZoomEnd(PointerPanZoomEndEvent event) {
    // Too short to choose, but aside: neither its line nor its coasting is
    // anyone's.
    if (_leansSideways) {
      _trackpadAxis = Axis.horizontal;
      _forgetLines();
    }
    final estimate = _trackpadVelocity?.getVelocityEstimate();
    _trackpadVelocity = null;
    _sidewaysHold?.cancel();
    final drag = _sidewaysDrag;
    if (drag == null) return;

    // The fling of HorizontalDragGestureRecognizer.
    final physics = _sidewaysScroll.position.physics;
    var velocity = 0.0;
    if (estimate != null &&
        estimate.pixelsPerSecond.dx.abs() > physics.minFlingVelocity &&
        estimate.offset.dx.abs() > physics.minFlingDistance) {
      velocity = estimate.pixelsPerSecond.dx
          .clamp(-physics.maxFlingVelocity, physics.maxFlingVelocity);
    }
    drag.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(velocity, 0)),
        primaryVelocity: velocity,
      ),
    );
  }

  /// Whether a gesture that has not chosen its axis yet goes sideways so
  /// far. One that goes up or down is reported from its first line, as it
  /// was before there was an axis to choose.
  bool get _leansSideways =>
      _trackpadVelocity != null &&
      _trackpadAxis == null &&
      _trackpadPan.dx.abs() > _trackpadPan.dy.abs();

  /// A program without mouse reports gets nothing, not arrows either: they
  /// would move its cursor by a slip of the fingers.
  void _onSidewaysScroll(double offset) {
    final delta = offset - _lastSidewaysPixels;
    _lastSidewaysPixels = offset;
    _onHorizontalScroll(delta, keys: false);
  }

  /// Drops the gesture's hold and drag and stops the coasting. The axis
  /// stays: fingers still down go on with nothing, not with their whole pan
  /// anew.
  void _stopSideways() {
    if (!_sidewaysScroll.hasClients) return;
    final position = _sidewaysScroll.position;
    position.jumpTo(position.pixels);
  }

  void _onHorizontalScroll(double offset, {required bool keys}) {
    final cellWidth = widget.getCellWidth();
    if (cellWidth <= 0) return;

    horizontalScrollRemainder += offset;
    final columns = (horizontalScrollRemainder / cellWidth).truncate();
    if (columns == 0) return;

    for (var index = 0; index < columns.abs(); index++) {
      _sendHorizontalScrollEvent(columns < 0, keys: keys);
    }
    horizontalScrollRemainder -= columns * cellWidth;
  }

  @override
  Widget build(BuildContext context) {
    if (!handlesApplicationScroll) {
      return widget.child;
    }

    final scrollbackBehavior = ScrollConfiguration.of(context)
        .copyWith(physics: const NeverScrollableScrollPhysics());
    final applicationScrollBehavior = ScrollConfiguration.of(context)
        .copyWith(pointerAxisModifiers: const <LogicalKeyboardKey>{});
    return ScrollConfiguration(
      behavior: applicationScrollBehavior,
      child: InfiniteScrollView(
        key: ValueKey(widget.terminal),
        onScroll: _onScroll,
        child: InfiniteScrollView(
          axisDirection: AxisDirection.right,
          controller: _sidewaysScroll,
          // Moved by _onPanZoomUpdate alone.
          physics: const NeverScrollableScrollPhysics(),
          onScroll: _onSidewaysScroll,
          child: Listener(
            onPointerSignal: _onPointerSignal,
            onPointerDown: (event) {
              lastPointerPosition = event.localPosition;
              _adoptPointerKind(event.kind);
              // A mouse press does not stop what the trackpad left coasting.
              if (event.kind != PointerDeviceKind.mouse) _trackpadAxis = null;
            },
            // A trackpad scrolls by pan-zoom and sends no pointer signal:
            // without this, its reports go to wherever the last press was, or
            // to the top-left cell in a view no one has pressed yet.
            onPointerPanZoomStart: _onPanZoomStart,
            onPointerPanZoomUpdate: _onPanZoomUpdate,
            onPointerPanZoomEnd: _onPanZoomEnd,
            child: ScrollConfiguration(
              behavior: scrollbackBehavior,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
