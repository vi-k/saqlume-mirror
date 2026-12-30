import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../tracker/tracker_grid.dart';
import 'prompt_rule.dart';

/// Whether an item of a picker is chosen, or a question of it answered: a
/// square filled with [fill], a tick in [tick] on it, or a thin frame in
/// [edge] while it is not. Drawn, not typed: ☑ and ☐ in the words' own colour
/// differed by a hair-thin tick alone, «в пикере сейчас там где выбор
/// нескольких значений галочку плохо видно» (the owner's task 628,
/// 2026-12-30), and stood in whatever font had them.
///
/// It takes the two cells the character and its space took, on one line of
/// the [grid], so the words after it stay in their column; all of it grows
/// with the system's text size, as those words do.
final class PickerCheck extends StatelessWidget {
  const PickerCheck({
    super.key,
    required this.grid,
    required this.on,
    required this.fill,
    required this.tick,
    required this.edge,
  });

  final TrackerGrid grid;
  final bool on;
  final Color fill;
  final Color tick;
  final Color edge;

  @override
  Widget build(BuildContext context) {
    // The words beside it grow with the system's text size, the cell does
    // not: at a larger text the check stood small over their middle.
    final size = grid.style.fontSize;
    final scale = MediaQuery.textScalerOf(context).scale(size) / size;
    final room = grid.across(PromptFrame.lead) * scale;
    final line = grid.cell.height * scale;
    // As tall as a capital letter and a little over, short of the words.
    final side = math.min(line * 0.7, room * 0.75);
    return Semantics(
      checked: on,
      child: SizedBox(
        width: room,
        height: line,
        child: Align(
          alignment: Alignment.centerLeft,
          child: CustomPaint(
            size: Size.square(side),
            painter: _CheckPainter(on: on, fill: fill, tick: tick, edge: edge),
          ),
        ),
      ),
    );
  }
}

final class _CheckPainter extends CustomPainter {
  const _CheckPainter({
    required this.on,
    required this.fill,
    required this.tick,
    required this.edge,
  });

  final bool on;
  final Color fill;
  final Color tick;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final box = Offset.zero & Size.square(side);
    final corner = Radius.circular(side * 0.18);
    if (!on) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(box.deflate(0.5), corner),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = edge,
      );
      return;
    }
    canvas
      ..drawRRect(RRect.fromRectAndRadius(box, corner), Paint()..color = fill)
      ..drawPath(
        Path()
          ..moveTo(side * 0.23, side * 0.52)
          ..lineTo(side * 0.43, side * 0.72)
          ..lineTo(side * 0.78, side * 0.29),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = side * 0.15
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = tick,
      );
  }

  @override
  bool shouldRepaint(_CheckPainter old) =>
      old.on != on || old.fill != fill || old.tick != tick || old.edge != edge;
}
