import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/model/agent_session.dart';
import '../../shared/window_measure.dart';

/// The program a session runs in, in a column between its mark and its name:
/// Claude's spark or OpenAI's knot for codex.
///
/// By the owner's word of 2026-10-24, «сделай значки для claude и codex.
/// добавляй их после названия сессии перед акаунтом, если в панели есть и
/// codex, и claude. скрытые тоже считаются». The signs of our own hand he
/// was shown first he sent back, «не похожи», with the two programs' own
/// pictures: «вот значок claude … вот значок codex … только привести их в
/// порядок». The knot is OpenAI's as Simple Icons draws it (CC0), line for
/// line; the spark is Claude's, its rays set at even angles in two lengths
/// and rounded at their ends, where the picture has a dozen of uneven ones.
///
/// Agy has none: he asked for the two. The sign stood after the name first;
/// seeing it there he moved it, «перенеси значки в отдельную колонку между
/// значком состояния и названием», and on 2026-11-06 back to the name, right
/// before it, on every row of a session rather than only while the panel
/// held both programs: «в панели агентов надо тоже сделать значок рядом с
/// названием, а не отдельной колонкой. и показывать его всегда без
/// условий».
class VendorMark extends StatelessWidget {
  const VendorMark(this.vendor, {super.key, required this.color, this.size});

  final AgentVendor vendor;
  final Color color;

  /// The side of the square the sign fills; on a row, 11 for the knot and
  /// 12 for the spark, whose thin rays read smaller than the knot at one
  /// size: the owner's word of 2026-10-24, «сделай значок claude чуть
  /// крупнее».
  final double? size;

  /// Whether [vendor] has a sign at all.
  static bool draws(AgentVendor vendor) =>
      vendor == AgentVendor.claude || vendor == AgentVendor.codex;

  /// The side [vendor]'s sign takes on a row when [size] is not given.
  static double sideOf(AgentVendor vendor) =>
      vendor == AgentVendor.claude ? 12 : 11;

  /// How much smaller than on a row a sign beside a name set at [fontSize]
  /// is drawn: the sizes above are for the row's 12 points, and a name set
  /// smaller takes its sign down with it. The owner's word of 2026-11-06,
  /// «у уменьшенных названий сессий пусть и значок будет меньше. это общее
  /// правило».
  static double scaleBeside(double? fontSize) =>
      (fontSize ?? _rowSize) / _rowSize;

  static const double _rowSize = 12;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(WindowMeasure.of(context)(size ?? sideOf(vendor))),
    painter: _VendorPainter(vendor, color),
  );
}

/// Claude's own terracotta, the ground of its icon, which the spark is drawn
/// in on a row that is not quiet.
const claudeColour = Color(0xFFD97757);

class _VendorPainter extends CustomPainter {
  _VendorPainter(this.vendor, this.color);

  final AgentVendor vendor;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = color;
    switch (vendor) {
      case AgentVendor.claude:
        canvas.scale(size.width / 100);
        for (final part in _spark) {
          canvas.drawPath(part, fill);
        }
      case AgentVendor.codex:
        canvas.scale(size.width / 24);
        canvas.drawPath(_knot, fill);
      case AgentVendor.agy:
    }
  }

  @override
  bool shouldRepaint(_VendorPainter old) =>
      old.vendor != vendor || old.color != color;
}

/// Claude's spark in a 100-unit square: twelve rays at even angles, long and
/// short in turn, each a lane that widens from the middle to a round tip.
/// Drawn part by part: one path would let the windings of the middle and of a
/// ray cancel where they overlap.
final List<Path> _spark = () {
  const centre = Offset(50, 50);
  const rays = 12, long = 46.0, short = 38.0, root = 3.0, tip = 4.5;
  final parts = [Path()..addOval(Rect.fromCircle(center: centre, radius: 8))];
  for (var i = 0; i < rays; i++) {
    final angle = (-80 + i * 360 / rays) * math.pi / 180;
    final along = Offset(math.cos(angle), math.sin(angle));
    final across = Offset(-along.dy, along.dx);
    final end = centre + along * ((i.isEven ? long : short) - tip);
    final from = centre + across * root, to = centre - across * root;
    final left = end + across * tip, right = end - across * tip;
    parts.add(
      Path()
        ..moveTo(from.dx, from.dy)
        ..lineTo(left.dx, left.dy)
        ..arcToPoint(
          right,
          radius: const Radius.circular(tip),
          clockwise: false,
        )
        ..lineTo(to.dx, to.dy)
        ..close(),
    );
  }
  return parts;
}();

/// OpenAI's knot in a 24-unit square, Simple Icons' path (CC0).
final Path _knot = Path()
  ..fillType = PathFillType.evenOdd
  ..moveTo(22.282, 9.821)
  ..arcToPoint(
    Offset(21.766, 4.91),
    radius: Radius.elliptical(5.985, 5.985),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(15.256, 2.01),
    radius: Radius.elliptical(6.046, 6.046),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(4.981, 4.182),
    radius: Radius.elliptical(6.065, 6.065),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(0.983, 7.082),
    radius: Radius.elliptical(5.985, 5.985),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(1.726, 14.178),
    radius: Radius.elliptical(6.046, 6.046),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(2.237, 19.089),
    radius: Radius.elliptical(5.98, 5.98),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(8.751, 21.989),
    radius: Radius.elliptical(6.051, 6.051),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(13.26, 24),
    radius: Radius.elliptical(5.985, 5.985),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(19.032, 19.794),
    radius: Radius.elliptical(6.056, 6.056),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(23.029, 16.894),
    radius: Radius.elliptical(5.989, 5.989),
    clockwise: false,
  )
  ..arcToPoint(
    Offset(22.282, 9.821),
    radius: Radius.elliptical(6.056, 6.056),
    clockwise: false,
  )
  ..close()
  ..moveTo(13.26, 22.429)
  ..arcToPoint(Offset(10.383, 21.388), radius: Radius.elliptical(4.476, 4.476))
  ..lineTo(10.525, 21.308)
  ..lineTo(15.304, 18.55)
  ..arcToPoint(
    Offset(15.696, 17.869),
    radius: Radius.elliptical(0.795, 0.795),
    clockwise: false,
  )
  ..lineTo(15.696, 11.132)
  ..lineTo(17.716, 12.3)
  ..arcToPoint(Offset(17.754, 12.352), radius: Radius.elliptical(0.071, 0.071))
  ..lineTo(17.754, 17.935)
  ..arcToPoint(Offset(13.26, 22.429), radius: Radius.elliptical(4.504, 4.504))
  ..close()
  ..moveTo(3.599, 18.304)
  ..arcToPoint(Offset(3.065, 15.29), radius: Radius.elliptical(4.471, 4.471))
  ..lineTo(3.207, 15.375)
  ..lineTo(7.99, 18.134)
  ..arcToPoint(
    Offset(8.77, 18.134),
    radius: Radius.elliptical(0.771, 0.771),
    clockwise: false,
  )
  ..lineTo(14.613, 14.765)
  ..lineTo(14.613, 17.097)
  ..arcToPoint(Offset(14.58, 17.159), radius: Radius.elliptical(0.08, 0.08))
  ..lineTo(9.74, 19.95)
  ..arcToPoint(Offset(3.599, 18.304), radius: Radius.elliptical(4.499, 4.499))
  ..close()
  ..moveTo(2.341, 7.896)
  ..arcToPoint(Offset(4.706, 5.923), radius: Radius.elliptical(4.485, 4.485))
  ..lineTo(4.706, 11.6)
  ..arcToPoint(
    Offset(5.094, 12.277),
    radius: Radius.elliptical(0.766, 0.766),
    clockwise: false,
  )
  ..lineTo(10.909, 15.631)
  ..lineTo(8.889, 16.799)
  ..arcToPoint(Offset(8.818, 16.799), radius: Radius.elliptical(0.076, 0.076))
  ..lineTo(3.987, 14.013)
  ..arcToPoint(Offset(2.341, 7.872), radius: Radius.elliptical(4.504, 4.504))
  ..close()
  ..moveTo(18.937, 11.751)
  ..lineTo(13.104, 8.364)
  ..lineTo(15.119, 7.2)
  ..arcToPoint(Offset(15.19, 7.2), radius: Radius.elliptical(0.076, 0.076))
  ..lineTo(20.02, 9.991)
  ..arcToPoint(Offset(19.344, 18.096), radius: Radius.elliptical(4.494, 4.494))
  ..lineTo(19.344, 12.418)
  ..arcToPoint(
    Offset(18.937, 11.751),
    radius: Radius.elliptical(0.79, 0.79),
    clockwise: false,
  )
  ..close()
  ..moveTo(20.948, 8.728)
  ..lineTo(20.806, 8.643)
  ..lineTo(16.032, 5.861)
  ..arcToPoint(
    Offset(15.247, 5.861),
    radius: Radius.elliptical(0.776, 0.776),
    clockwise: false,
  )
  ..lineTo(9.409, 9.23)
  ..lineTo(9.409, 6.897)
  ..arcToPoint(Offset(9.437, 6.836), radius: Radius.elliptical(0.066, 0.066))
  ..lineTo(14.268, 4.049)
  ..arcToPoint(Offset(20.948, 8.709), radius: Radius.elliptical(4.499, 4.499))
  ..close()
  ..moveTo(8.306, 12.863)
  ..lineTo(6.287, 11.699)
  ..arcToPoint(Offset(6.248, 11.643), radius: Radius.elliptical(0.08, 0.08))
  ..lineTo(6.248, 6.074)
  ..arcToPoint(Offset(13.624, 2.621), radius: Radius.elliptical(4.499, 4.499))
  ..lineTo(13.482, 2.701)
  ..lineTo(8.704, 5.459)
  ..arcToPoint(
    Offset(8.311, 6.14),
    radius: Radius.elliptical(0.795, 0.795),
    clockwise: false,
  )
  ..close()
  ..moveTo(9.404, 10.498)
  ..lineTo(12.006, 8.998)
  ..lineTo(14.613, 10.498)
  ..lineTo(14.613, 13.497)
  ..lineTo(12.016, 14.997)
  ..lineTo(9.409, 13.497)
  ..close();
