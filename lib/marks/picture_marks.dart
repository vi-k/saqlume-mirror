import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'mark_painter.dart';

/// How far a press goes before it draws a frame, in points: a shorter one
/// is a press of a point.
const _drawsFrom = 4.0;

/// The frame a press of a point puts around it, in points.
const _pressed = 44.0;

/// The thinnest frame, in points: of a line drawn straight.
const _thinnest = 8.0;

/// The frame drawn from [from] to [to], on a picture of [size] shown [scale]
/// times larger, all in the picture's own points: what is past its edge is
/// cut; null for one begun past it.
Rect? frameDrawn(
  Offset from,
  Offset to, {
  required Size size,
  double scale = 1,
}) {
  final picture = Offset.zero & size;
  if (!picture.contains(from)) return null;
  var frame = (to - from).distance * scale < _drawsFrom
      ? Rect.fromCenter(
          center: from,
          width: _pressed / scale,
          height: _pressed / scale,
        )
      : Rect.fromPoints(from, to);
  final thin = _thinnest / scale;
  frame = Rect.fromCenter(
    center: frame.center,
    width: math.max(frame.width, thin),
    height: math.max(frame.height, thin),
  );
  return frame.intersect(picture);
}

/// A press of the mouse, a pen or a finger that draws a frame: taken at
/// once, before the viewer under it moves the picture by it. The wheel and
/// the trackpad's two fingers are no such press, and go to the viewer.
final class FrameRecognizer extends OneSequenceGestureRecognizer {
  FrameRecognizer({super.debugOwner})
    : super(
        supportedDevices: const {
          PointerDeviceKind.mouse,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.touch,
          PointerDeviceKind.unknown,
        },
        allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
      );

  /// Told where it began, where it is, and where it ended; [onCancel] once
  /// it ended nowhere. In the place of the detector.
  ValueChanged<Offset>? onStart;
  ValueChanged<Offset>? onMove;
  ValueChanged<Offset>? onEnd;
  VoidCallback? onCancel;

  int? _pointer;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    // One at a time: a second finger draws nothing.
    if (_pointer != null) return;
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    resolve(GestureDisposition.accepted);
    onStart?.call(event.localPosition);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    switch (event) {
      case PointerMoveEvent():
        onMove?.call(event.localPosition);
      case PointerUpEvent():
        _pointer = null;
        onEnd?.call(event.localPosition);
      case PointerCancelEvent():
        _pointer = null;
        onCancel?.call();
    }
    stopTrackingIfPointerNoLongerDown(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void rejectGesture(int pointer) {
    super.rejectGesture(pointer);
    if (pointer != _pointer) return;
    _pointer = null;
    onCancel?.call();
  }

  @override
  String get debugDescription => 'frame';
}

/// The frames of the remarks over a picture as the tab shows it, and the
/// one chosen or being drawn: as thick and their numbers as tall on the
/// screen however the picture is zoomed.
final class PictureMarksPainter extends CustomPainter {
  PictureMarksPainter({
    required this.marks,
    required this.chosen,
    required this.scaleOf,
    super.repaint,
  });

  /// In the picture's own points.
  final List<({int number, Rect rect})> marks;

  /// The frame with no remark yet, asked at each paint.
  final Rect? Function() chosen;

  /// How many times larger the picture is shown.
  final double Function() scaleOf;

  /// How tall a number stands on the screen, in points.
  static const _unit = 18.0;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = scaleOf();
    paintMarks(canvas, marks, size: size, unit: _unit / scale);
    final rect = chosen();
    if (rect == null) return;
    final frame = RRect.fromRectAndRadius(rect, Radius.circular(4 / scale));
    canvas
      ..drawRRect(frame, Paint()..color = markColour.withValues(alpha: 0.12))
      ..drawRRect(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 / scale
          ..color = markColour,
      );
  }

  @override
  bool shouldRepaint(PictureMarksPainter old) => true;

  @override
  bool? hitTest(Offset position) => false;
}
