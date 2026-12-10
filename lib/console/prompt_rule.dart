import 'package:material_ui/material_ui.dart';

import '../tracker/tracker_grid.dart';

/// A line of the console's grid, a cell high, with a rule of a point
/// across its middle, the whole width: what stands over and under
/// History's own prompt, the picker's card and the fields of a tracker
/// task. «над и под строкой промпта — по строке с горизонтальной чертой.
/// высота этой строки равна строке консоли» (the owner's task 209,
/// 2026-12-08). Drawn, not of `─` letters: a width that is no whole
/// number of cells would leave a stub of one at the right.
final class PromptRule extends StatelessWidget {
  const PromptRule({super.key, required this.grid, required this.colour});

  final TrackerGrid grid;
  final Color colour;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: grid.cell.height,
    width: double.infinity,
    child: CustomPaint(painter: _RulePainter(colour)),
  );
}

final class _RulePainter extends CustomPainter {
  _RulePainter(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    // On a pixel's middle: a point wide, not two half-lit ones.
    final y = (size.height / 2).floorToDouble() + 0.5;
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = colour
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_RulePainter old) => old.colour != colour;
}

/// A field of the owner's words framed as the console frames its line of
/// input: a [PromptRule] over and under it in [rule], between them what
/// stands [over] the field — the line of a reply, a refusal, the pictures
/// waiting — and the field after [sign] in the column of signs at the very
/// edge, its words two cells in, as the Conversation's page sets them.
/// History's own prompt, the comment field of a tracker task and the field
/// of what a new task needs take it alike (the owner's task 209).
final class PromptFrame extends StatelessWidget {
  const PromptFrame({
    super.key,
    required this.grid,
    required this.rule,
    required this.sign,
    required this.signColour,
    required this.field,
    this.signKey,
    this.over = const [],
    this.yields = false,
  });

  /// Whether the field gives way to a height too low for it, scrolling
  /// in what is left between the rules: for a frame in a [Flexible] of a
  /// tab that may be lower than its field. Under an unbounded height it
  /// must not.
  final bool yields;

  final TrackerGrid grid;

  /// The rules' colour.
  final Color rule;

  /// The sign before the field, in [signColour].
  final String sign;
  final Color signColour;
  final Key? signKey;

  /// What stands between the upper rule and the field.
  final List<Widget> over;

  final Widget field;

  /// The cells of the column of signs: the sign and a space.
  static const lead = 2;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      PromptRule(grid: grid, colour: rule),
      ...over,
      if (yields) Flexible(child: _line) else _line,
      PromptRule(grid: grid, colour: rule),
    ],
  );

  /// The sign and the field after it.
  Widget get _line => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: grid.across(lead),
        child: Text(
          sign,
          key: signKey,
          style: grid.sign(grid.text.copyWith(color: signColour)),
          strutStyle: grid.strut,
          maxLines: 1,
          softWrap: false,
        ),
      ),
      Expanded(child: field),
    ],
  );
}
