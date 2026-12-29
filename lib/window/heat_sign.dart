import 'package:flutter/widgets.dart';

import '../core/model/host_sample.dart';
import '../shared/window_measure.dart';

/// A thermometer whose column stands as high as the machine is hot: a
/// quarter of the tube at [ThermalLevel.nominal], half at fair, three
/// quarters at serious, all of it at critical; the glass alone, bulb empty
/// too, at [ThermalLevel.unknown] (no reading, task 109). The column and the bulb are
/// drawn in [fill], the glass around them in [glass].
///
/// The owner's pick of 2026-11-11 off the sheet of seven, «по термометру:
/// я бы выбрал 3, но можешь сделать аккуратный контур? без того, чтобы
/// контур уходил внутрь». On the sheet the tube's outline and the bulb's
/// were two shapes stroked apart, and the tube's line ran on into the bulb;
/// here the glass is one outline around both. Material's thermostat stood in
/// the status bar before it.
class HeatSign extends StatelessWidget {
  const HeatSign({
    super.key,
    required this.level,
    required this.glass,
    required this.fill,
    this.size = 14,
  });

  final ThermalLevel level;
  final Color glass;
  final Color fill;

  /// The side of the square the sign is drawn in; its ink stands in the
  /// middle of it, as a sign beside words must.
  final double size;

  /// How much of the tube the column fills at [level].
  static double heightOf(ThermalLevel level) => switch (level) {
    // No reading: the glass alone, an empty thermometer.
    ThermalLevel.unknown => 0,
    ThermalLevel.nominal => 0.25,
    ThermalLevel.fair => 0.5,
    ThermalLevel.serious => 0.75,
    ThermalLevel.critical => 1,
  };

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(WindowMeasure.of(context)(size)),
    painter: _HeatPainter(heightOf(level), glass, fill),
  );
}

class _HeatPainter extends CustomPainter {
  _HeatPainter(this.height, this.glass, this.fill);

  final double height;
  final Color glass;
  final Color fill;

  /// In a square of 24: the tube, round at its top, and the bulb under it,
  /// the glass's line half a unit wider than either. The glass with its line
  /// reaches from 0.75 to 23.25 down and across the bulb, its middle the
  /// square's.
  static const _tubeLeft = 9.0;
  static const _tubeRight = 15.0;
  static const _tubeTop = 1.5;
  static const _bulb = Offset(12, 18.2);
  static const _bulbRadius = 4.3;
  static const _line = 1.5;

  /// The column inside, a unit and a half clear of the glass, and the bulb
  /// it rises from.
  static const _column = 2.4;
  static const _bulbInside = 2.4;
  static const _columnTop = 4.2;
  static const _columnFoot = 16.0;

  static final _glassPath = Path.combine(
    PathOperation.union,
    Path()..addRRect(
      RRect.fromLTRBR(
        _tubeLeft,
        _tubeTop,
        _tubeRight,
        _bulb.dy,
        const Radius.circular((_tubeRight - _tubeLeft) / 2),
      ),
    ),
    Path()..addOval(Rect.fromCircle(center: _bulb, radius: _bulbRadius)),
  );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(
      _glassPath,
      Paint()
        ..color = glass
        ..style = PaintingStyle.stroke
        ..strokeWidth = _line
        ..strokeJoin = StrokeJoin.round,
    );
    // No reading: the glass alone, neither bulb nor column, so it does not
    // pass for a cool machine.
    if (height == 0) return;
    final ink = Paint()..color = fill;
    canvas.drawCircle(_bulb, _bulbInside, ink);
    final top = _columnFoot - (_columnFoot - _columnTop) * height;
    canvas.drawRRect(
      RRect.fromLTRBR(
        _bulb.dx - _column / 2,
        top,
        _bulb.dx + _column / 2,
        _bulb.dy,
        const Radius.circular(_column / 2),
      ),
      ink,
    );
  }

  @override
  bool shouldRepaint(_HeatPainter old) =>
      old.height != height || old.glass != glass || old.fill != fill;
}
