import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'console_palette.dart';

/// [field], a field on the console's grid, with the console's cursor: a
/// steady block a cell wide in the console's cursor colour, the letter under
/// it in [ground], the colour of what the field stands on, as a terminal
/// shows it. The owner on 2026-12-01, task 50: «можем мы сделать курсор как
/// в консоли - серым немигающим прямоугольником? везде, где у нас
/// используется консольный внешний вид».
///
/// [field] must not draw a cursor of its own (`showCursor: false`), and its
/// `cursorWidth` should be a cell: the field keeps that much room past its
/// last letter, for the block to stand in whole. Not drawing its cursor, it
/// does not blink, and no timer wakes the window for it. [focusNode] is the
/// field's. In an empty field the block stands on the first letter of
/// [hint], drawn in [hintStyle], where the field shows its hint.
///
/// The block is drawn over the field's words by a painter of its
/// [RenderEditable] ([RenderEditable.foregroundPainter], which [EditableText]
/// leaves alone): it moves, scrolls and repaints with them. The field
/// scrolls to its cursor whether that is drawn or not.
class ConsoleCaret extends StatefulWidget {
  const ConsoleCaret({
    super.key,
    required this.focusNode,
    required this.ground,
    this.hint,
    this.hintStyle,
    required this.field,
  });

  final FocusNode focusNode;
  final Color ground;
  final String? hint;
  final TextStyle? hintStyle;
  final Widget field;

  @override
  State<ConsoleCaret> createState() => _ConsoleCaretState();
}

class _ConsoleCaretState extends State<ConsoleCaret> {
  late final _painter = ConsoleCaretPainter(widget.focusNode);
  RenderEditable? _held;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_attach);
  }

  @override
  void didUpdateWidget(ConsoleCaret old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_attach);
      widget.focusNode.addListener(_attach);
      _painter.focusNode = widget.focusNode;
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_attach);
    if (_held case final held? when held.attached) {
      if (identical(held.foregroundPainter, _painter)) {
        held.foregroundPainter = null;
      }
    }
    _painter.dispose();
    super.dispose();
  }

  /// The field's [RenderEditable] gets the painter: after each frame the
  /// field was built in, and as it takes the focus, before it paints.
  void _attach() {
    if (!mounted) return;
    final editable = widget.focusNode.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    if (editable == null || !editable.attached) return;
    _held = editable;
    if (!identical(editable.foregroundPainter, _painter)) {
      editable.foregroundPainter = _painter;
    }
  }

  @override
  Widget build(BuildContext context) {
    _painter.style(
      colour: consoleTheme(Theme.of(context).brightness).cursor,
      ground: widget.ground,
      hint: widget.hint,
      hintStyle: widget.hintStyle,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _attach());
    return widget.field;
  }
}

/// Draws [ConsoleCaret]'s block on a [RenderEditable]: while [focusNode]
/// has the focus, the field can be written and nothing is selected.
class ConsoleCaretPainter extends RenderEditablePainter {
  ConsoleCaretPainter(this._focusNode) {
    _focusNode.addListener(notifyListeners);
  }

  FocusNode _focusNode;
  FocusNode get focusNode => _focusNode;
  set focusNode(FocusNode node) {
    if (identical(node, _focusNode)) return;
    _focusNode.removeListener(notifyListeners);
    _focusNode = node..addListener(notifyListeners);
    notifyListeners();
  }

  Color _colour = const Color(0x00000000);
  Color _ground = const Color(0x00000000);
  String? _hint;
  TextStyle? _hintStyle;

  /// What the block is drawn in; a change repaints it.
  void style({
    required Color colour,
    required Color ground,
    String? hint,
    TextStyle? hintStyle,
  }) {
    if (colour == _colour &&
        ground == _ground &&
        hint == _hint &&
        hintStyle == _hintStyle) {
      return;
    }
    _colour = colour;
    _ground = ground;
    _hint = hint;
    _hintStyle = hintStyle;
    notifyListeners();
  }

  @override
  void dispose() {
    _focusNode.removeListener(notifyListeners);
    super.dispose();
  }

  @override
  bool shouldRepaint(RenderEditablePainter? oldDelegate) =>
      !identical(oldDelegate, this);

  @override
  void paint(Canvas canvas, Size size, RenderEditable editable) {
    final block = blockOf(editable);
    if (block == null) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawRect(block.rect, Paint()..color = _colour);
    if (block.letter case (final letter, final style)) {
      final words = TextPainter(
        text: TextSpan(
          text: letter,
          style: style.copyWith(color: _ground),
        ),
        strutStyle: editable.strutStyle,
        textDirection: editable.textDirection,
        textScaler: editable.textScaler,
        maxLines: 1,
      )..layout();
      words.paint(canvas, block.rect.topLeft);
      words.dispose();
    }
    canvas.restore();
  }

  /// Where the block stands in [editable], in its own coordinates, and the
  /// letter it covers with its style; null when there is no block.
  ({Rect rect, (String, TextStyle)? letter})? blockOf(RenderEditable editable) {
    final selection = editable.selection;
    if (!_focusNode.hasFocus ||
        editable.readOnly ||
        selection == null ||
        !selection.isValid ||
        !selection.isCollapsed) {
      return null;
    }
    final span = editable.text;
    final text = span?.toPlainText(includeSemanticsLabels: false) ?? '';
    final style = span?.style ?? const TextStyle();
    final at = selection.extentOffset.clamp(0, text.length);
    final line = editable.preferredLineHeight;
    final single = editable.maxLines == 1;
    // The words' own origin: they scroll across in a field of one line,
    // down in one of more.
    final origin = single
        ? Offset(-editable.offset.pixels, 0)
        : Offset(0, -editable.offset.pixels);
    final caret = editable.getLocalRectForCaret(selection.extent);
    final row = ((caret.center.dy - origin.dy) / line).floorToDouble();
    final top = origin.dy + row * line;

    double widthOf(String letter, TextStyle style) {
      final probe = TextPainter(
        text: TextSpan(text: letter, style: style),
        strutStyle: editable.strutStyle,
        textDirection: editable.textDirection,
        textScaler: editable.textScaler,
        maxLines: 1,
      )..layout();
      final width = probe.width;
      probe.dispose();
      return width;
    }

    final cell = widthOf(' ', style);
    if (text.isEmpty) {
      final hint = _hint;
      final hintStyle = _hintStyle;
      if (hint == null || hint.isEmpty || hintStyle == null) {
        return (rect: Rect.fromLTWH(origin.dx, top, cell, line), letter: null);
      }
      final letter = hint.characters.first;
      return (
        rect: Rect.fromLTWH(origin.dx, top, widthOf(letter, hintStyle), line),
        letter: (letter, hintStyle),
      );
    }

    bool onRow(TextBox box) {
      final middle = (box.top + box.bottom) / 2;
      return middle >= top && middle < top + line;
    }

    // The letter under the cursor, unless it ends its line.
    if (at < text.length && text[at] != '\n') {
      final letter = text.substring(at).characters.first;
      final boxes = editable.getBoxesForSelection(
        TextSelection(baseOffset: at, extentOffset: at + letter.length),
      );
      if (boxes.isNotEmpty && onRow(boxes.first)) {
        final left = boxes.first.left;
        final right = boxes.last.right;
        return (
          rect: Rect.fromLTRB(left, top, right, top + line),
          letter: letter.trim().isEmpty ? null : (letter, style),
        );
      }
    }
    // After the last letter of its line: a cell past it.
    var left = origin.dx;
    if (at > 0 && text[at - 1] != '\n') {
      final before = text.substring(0, at).characters.last;
      final boxes = editable.getBoxesForSelection(
        TextSelection(baseOffset: at - before.length, extentOffset: at),
      );
      if (boxes.isNotEmpty && onRow(boxes.last)) left = boxes.last.right;
    }
    return (rect: Rect.fromLTWH(left, top, cell, line), letter: null);
  }
}
