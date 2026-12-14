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
  const PromptRule({
    super.key,
    required this.grid,
    required this.colour,
    this.label,
    this.labelStyle,
  });

  final TrackerGrid grid;
  final Color colour;

  /// Words in the rule, at its right, two cells of the rule after them and
  /// a space before: «Esc — вернуть» while a send of the session is held
  /// (task 258). The line keeps its height with them or without.
  final String? label;
  final TextStyle? labelStyle;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: grid.cell.height,
    width: double.infinity,
    child: switch (label) {
      null => CustomPaint(painter: _RulePainter(colour)),
      final label => Row(
        children: [
          Expanded(child: CustomPaint(painter: _RulePainter(colour))),
          SizedBox(width: grid.cell.width),
          Text(
            label,
            key: const ValueKey('prompt-rule-label'),
            style: labelStyle,
            strutStyle: grid.strut,
            maxLines: 1,
            softWrap: false,
          ),
          SizedBox(
            width: grid.across(2),
            child: CustomPaint(painter: _RulePainter(colour)),
          ),
        ],
      ),
    },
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
    this.keys,
    this.label,
    this.labelStyle,
  });

  /// Words in the upper rule ([PromptRule.label]).
  final String? label;
  final TextStyle? labelStyle;

  /// The field's keys, where a press on the frame is one on the field: on
  /// its rules, its sign, the room under it and what stands [over] it the
  /// field keeps them, and gives them, come from anywhere else, as a press
  /// on its words does; a menu open over it goes, as at a press outside it.
  /// «при нажатии на полосы промпта в Беседе уходит фокус» (the owner's
  /// task 287, 2026-12-13): outside the field's own region, a press there
  /// let them go. A press on the field itself is the field's alone.
  final FocusNode? keys;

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
  Widget build(BuildContext context) => _FrameKeys(
    keys: keys,
    builder: (fieldArea) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        PromptRule(
          grid: grid,
          colour: rule,
          label: label,
          labelStyle: labelStyle,
        ),
        ...over,
        if (yields) Flexible(child: _line(fieldArea)) else _line(fieldArea),
        PromptRule(grid: grid, colour: rule),
      ],
    ),
  );

  /// The sign and the field after it, in [fieldArea].
  Widget _line(Key? fieldArea) => Row(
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
      Expanded(
        child: KeyedSubtree(key: fieldArea, child: field),
      ),
    ],
  );
}

/// The frame's presses for [keys] ([PromptFrame.keys]): in the text
/// fields' group, so the field does not take them for presses outside it,
/// and, off the field in [_area], the keys to it and a menu gone. With no
/// [keys], the frame as it is.
final class _FrameKeys extends StatefulWidget {
  const _FrameKeys({required this.keys, required this.builder});

  final FocusNode? keys;

  /// The frame, the field in the area keyed by its argument.
  final Widget Function(Key? fieldArea) builder;

  @override
  State<_FrameKeys> createState() => _FrameKeysState();
}

final class _FrameKeysState extends State<_FrameKeys> {
  /// Where the field stands in the frame.
  final _area = GlobalKey(debugLabel: 'prompt-frame-field');

  /// Whether [press] fell on the field, which takes its own.
  bool _onField(PointerDownEvent press) {
    final box = _area.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    return (Offset.zero & box.size).contains(box.globalToLocal(press.position));
  }

  void _pressed(PointerDownEvent press) {
    final keys = widget.keys;
    if (keys == null || _onField(press)) return;
    ContextMenuController.removeAny();
    if (!keys.hasFocus) keys.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.keys == null) return widget.builder(null);
    return TextFieldTapRegion(
      child: Listener(
        // The room beside the sign and the field is the frame's too.
        behavior: HitTestBehavior.opaque,
        onPointerDown: _pressed,
        child: widget.builder(_area),
      ),
    );
  }
}
