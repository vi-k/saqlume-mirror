import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/agents_block.dart';
import '../panel/compact_block.dart';

/// Tab and Shift-Tab, which would move the keys out of the rows to the
/// next field or to a terminal beside them.
const todoTabKeys = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.tab): TodoStayIntent(),
  SingleActivator(LogicalKeyboardKey.tab, shift: true): TodoStayIntent(),
};

/// The arrows, which on the rows' own node would move the keys out of the
/// rows to a terminal or the console beside them.
const todoArrowKeys = [
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
];

/// Enter, Shift-Enter, Escape, Down, ⌥↑ and ⌥↓ in the words' field; Tab is
/// the rows' ([todoTabKeys]).
const todoWordsKeys = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.enter): TodoCommitIntent(),
  SingleActivator(LogicalKeyboardKey.numpadEnter): TodoCommitIntent(),
  SingleActivator(LogicalKeyboardKey.enter, shift: true): TodoNoteIntent(),
  SingleActivator(LogicalKeyboardKey.numpadEnter, shift: true):
      TodoNoteIntent(),
  SingleActivator(LogicalKeyboardKey.escape): TodoCancelIntent(),
  SingleActivator(LogicalKeyboardKey.arrowDown): TodoDownIntent(),
  SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): TodoEarlierIntent(),
  SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): TodoLaterIntent(),
};

/// Enter and Escape in «New task»: the rows', not the text input's.
const todoNewKeys = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.enter): TodoCommitIntent(),
  SingleActivator(LogicalKeyboardKey.numpadEnter): TodoCommitIntent(),
  SingleActivator(LogicalKeyboardKey.escape): TodoCancelIntent(),
};

/// Enter, Shift-Enter, Escape, Backspace at its start, Up on its first line,
/// ⌥↑ and ⌥↓ in the comment's field: the rows', not the text input's.
const todoNoteKeys = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.enter): TodoCommitIntent(),
  SingleActivator(LogicalKeyboardKey.numpadEnter): TodoCommitIntent(),
  SingleActivator(LogicalKeyboardKey.enter, shift: true): TodoNewLineIntent(),
  SingleActivator(LogicalKeyboardKey.numpadEnter, shift: true):
      TodoNewLineIntent(),
  SingleActivator(LogicalKeyboardKey.escape): TodoCancelIntent(),
  SingleActivator(LogicalKeyboardKey.backspace): TodoJoinIntent(),
  SingleActivator(LogicalKeyboardKey.arrowUp): TodoUpIntent(),
  SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): TodoEarlierIntent(),
  SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): TodoLaterIntent(),
};

/// Enter in a field: what is typed goes to the file.
class TodoCommitIntent extends Intent {
  const TodoCommitIntent();
}

/// Shift-Enter in the words' field: they are cut at the caret, the rest
/// going first in the comment, and the comment opens.
class TodoNoteIntent extends Intent {
  const TodoNoteIntent();
}

/// Shift-Enter in the comment's field: a new line, a paragraph of it.
class TodoNewLineIntent extends Intent {
  const TodoNewLineIntent();
}

/// Backspace at the start of the comment's field: its first paragraph joins
/// the words.
class TodoJoinIntent extends Intent {
  const TodoJoinIntent();
}

/// Down in the words' field: the comment's field opens.
class TodoDownIntent extends Intent {
  const TodoDownIntent();
}

/// Up on the first line of the comment's field: the words' field opens.
class TodoUpIntent extends Intent {
  const TodoUpIntent();
}

/// ⌥↑ in a field: its task goes before the one of its level above it.
class TodoEarlierIntent extends Intent {
  const TodoEarlierIntent();
}

/// ⌥↓ in a field: its task goes after the one of its level below it.
class TodoLaterIntent extends Intent {
  const TodoLaterIntent();
}

/// Escape in a field.
class TodoCancelIntent extends Intent {
  const TodoCancelIntent();
}

/// A key the rows keep and do nothing with.
class TodoStayIntent extends Intent {
  const TodoStayIntent();
}

/// [_invoke], unless an input method is composing in [_field]: its Enter
/// and its Escape are the input method's, the one taking the word, the
/// other dropping it, and the field stays.
class TodoWhenNotComposing<T extends Intent> extends Action<T> {
  TodoWhenNotComposing(this._field, this._invoke);

  final TextEditingController _field;
  final VoidCallback _invoke;

  @override
  bool isEnabled(T intent) => !_field.value.isComposingRangeValid;

  @override
  Object? invoke(T intent) {
    _invoke();
    return null;
  }
}

/// [_invoke] while [_applies] and no input method composes in [_field];
/// otherwise the key is the field's.
class TodoWhen<T extends Intent> extends Action<T> {
  TodoWhen(this._field, this._applies, this._invoke);

  final TextEditingController _field;
  final bool Function() _applies;
  final VoidCallback _invoke;

  @override
  bool isEnabled(T intent) => !_field.value.isComposingRangeValid && _applies();

  @override
  Object? invoke(T intent) {
    _invoke();
    return null;
  }
}

/// A comment as its row shows it, as its field lays it out: the same
/// paragraphs a little apart ([todoNoteSpan]), wrapped short of the edge by the
/// room the field keeps for its caret ([todoCaretRoom]). A press on it tells
/// [onPressed] where in [note] it landed, with the press; without
/// [onPressed] it takes no press.
class TodoNoteField extends StatelessWidget {
  const TodoNoteField({
    super.key,
    this.markKey,
    required this.note,
    required this.style,
    this.onPressed,
  });

  /// The key of the text, under what takes the press.
  final Key? markKey;

  final String note;
  final TextStyle? style;
  final void Function(int at, PointerDownEvent event)? onPressed;

  @override
  Widget build(BuildContext context) {
    final onPressed = this.onPressed;
    // At once as the press goes down, and with no splash: the owner's word
    // of 2026-10-30, «убери ripple effect с комментария. пусть нажатие сразу
    // открывает комментарий».
    return Listener(
      // Over all the comment's width, as over the words: a press beside
      // its lines opens it too.
      behavior: HitTestBehavior.opaque,
      onPointerDown: onPressed == null
          ? null
          : (event) {
              if (event.buttons != kPrimaryButton) return;
              onPressed(
                _offsetAt(context, event.position) ?? note.length,
                event,
              );
            },
      child: Align(
        key: markKey,
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(right: todoCaretRoom),
          child: Text.rich(todoNoteSpan(note, style)),
        ),
      ),
    );
  }

  /// The offset in [note] under [position] on the screen.
  int? _offsetAt(BuildContext context, Offset position) {
    final offset = todoTextOffsetAt(context, position);
    return offset == null ? null : min(offset, note.length);
  }
}

/// The offset under [position] on the screen in the text shown under
/// [context], if one is.
int? todoTextOffsetAt(BuildContext context, Offset position) {
  RenderParagraph? paragraph;
  void look(RenderObject child) {
    if (child is RenderParagraph) {
      paragraph = child;
    } else {
      child.visitChildren(look);
    }
  }

  context.findRenderObject()?.visitChildren(look);
  final shown = paragraph;
  if (shown == null) return null;
  return shown.getPositionForOffset(shown.globalToLocal(position)).offset;
}

/// [note] in [style], the first letter of each paragraph but the first
/// standing [todoParagraphGap] taller, so the paragraphs stand a little apart
/// in a text of one piece, which a field can edit. [composing] is
/// underlined, as a field shows what is being composed.
TextSpan todoNoteSpan(
  String note,
  TextStyle? style, {
  TextRange composing = TextRange.empty,
}) {
  final size = style?.fontSize ?? 14;
  final taller = TextStyle(
    height: (style?.height ?? 1) + todoParagraphGap / size,
    // Spread as the font divides its height, the room goes mostly over
    // the letters, and what goes under them the line's own room, spread
    // evenly, already holds. Evenly, half of it would stand under the
    // paragraph's first line.
    leadingDistribution: TextLeadingDistribution.proportional,
  );
  final firsts = <int, int>{};
  for (var at = note.indexOf('\n'); at >= 0; at = note.indexOf('\n', at + 1)) {
    final first = note.substring(at + 1).characters.firstOrNull;
    if (first != null && first != '\n') {
      firsts[at + 1] = at + 1 + first.length;
    }
  }
  final composed = composing.isValid && !composing.isCollapsed;
  final cuts = <int>{
    0,
    note.length,
    for (final first in firsts.entries) ...[first.key, first.value],
    if (composed) ...[composing.start, composing.end],
  }.toList()..sort();
  return TextSpan(
    style: style,
    children: [
      for (final (i, start) in cuts.indexed.take(cuts.length - 1))
        TextSpan(
          text: note.substring(start, cuts[i + 1]),
          style: _merged(
            firsts.containsKey(start) ? taller : null,
            composed && start >= composing.start && start < composing.end
                ? const TextStyle(decoration: TextDecoration.underline)
                : null,
          ),
        ),
    ],
  );
}

TextStyle? _merged(TextStyle? a, TextStyle? b) => a?.merge(b) ?? b;

/// The comment's field: its text laid out as the comment is shown
/// ([todoNoteSpan]).
class TodoNoteController extends TextEditingController {
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => todoNoteSpan(
    text,
    style,
    composing: withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty,
  );
}

/// A task's box: empty while it is open, ticked once it is done. Without
/// [onPressed] it stands and takes no press.
class TodoBox extends StatelessWidget {
  const TodoBox({
    super.key,
    this.markKey,
    required this.done,
    this.onPressed,
    this.colour,
  });

  /// The key of the mark, under what takes the press.
  final Key? markKey;

  final bool done;
  final VoidCallback? onPressed;

  /// What the box and its tick are drawn in; the scheme's quiet grey
  /// without it.
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final colour =
        this.colour ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: MouseRegion(
        cursor: onPressed == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        child: Center(
          key: markKey,
          child: Container(
            width: 11,
            height: 11,
            decoration: BoxDecoration(
              border: Border.all(color: colour),
              borderRadius: BorderRadius.circular(2),
            ),
            child: done
                ? Center(
                    child: AgentMark(AgentSign.tick, color: colour, size: 9),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// The rows under a press that [swallows] takes at its place on the screen:
/// nothing in them is hit there, while what holds them still is.
class TodoSwallow extends SingleChildRenderObjectWidget {
  const TodoSwallow({super.key, required this.swallows, required super.child});

  final bool Function(Offset position) swallows;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderTodoSwallow(swallows);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTodoSwallow renderObject,
  ) {
    renderObject.swallows = swallows;
  }
}

/// The render object of [TodoSwallow].
class RenderTodoSwallow extends RenderProxyBox {
  RenderTodoSwallow(this.swallows);

  bool Function(Offset position) swallows;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (size.contains(position) && swallows(localToGlobal(position))) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return super.hitTest(result, position: position);
  }
}

/// The mark column and the room after it, as [CompactRow] has them.
const double todoMarkWidth = 16;

/// How big the sign of the session a task was taken to stands.
const double todoSentSize = 12;

/// The room between the mark column and the words.
const double todoMarkGap = 4;

/// The tab of the row under the pointer ([_TodoRowsState._tab]): as high as
/// its buttons and a little more, its top corners rounded as the ground of
/// its row.
const double todoTabHeight = 16;

/// The room at the ends of a tab, how wide each of its signs stands, as
/// [BlockAction.sign] and [_TodoRowsState._gripSign] are, and how far a tab
/// in the line keeps from the words before it ([_TodoRowsState._fitsInline]).
const double todoTabPadding = 2;

/// How wide each sign of a tab stands.
const double todoSignWidth = 18;

/// How far a tab in the line keeps from the words before it.
const double todoTabClearance = 4;

/// How far down a tab in the line stands from the top of its row: in the
/// middle of the first line's height, as its box is.
const double todoInlineTabDrop = (rowActionHeight - todoTabHeight) / 2;

/// A row that [anchor] joins to its tab, over its right end, on the ground
/// [colour] when it is [lit], with the tab, and on the ground of the rows
/// otherwise. The ground is drawn under the row and takes no room: the row
/// stands where it stood.
class TodoLit extends StatelessWidget {
  const TodoLit({
    super.key,
    required this.anchor,
    required this.lit,
    required this.colour,
    required this.child,
    this.inline = false,
  });

  final TodoRowAnchor anchor;
  final bool lit;
  final Color colour;
  final Widget child;

  /// Whether the tab stands in the row's first line rather than over it: the
  /// ground then rounds all its corners.
  final bool inline;

  @override
  Widget build(BuildContext context) {
    return TodoAnchored(
      anchor: anchor,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: lit ? colour : null,
          borderRadius: inline
              ? BorderRadius.circular(todoTabRadius)
              : const BorderRadius.only(
                  topLeft: Radius.circular(todoTabRadius),
                  bottomLeft: Radius.circular(todoTabRadius),
                  bottomRight: Radius.circular(todoTabRadius),
                ),
        ),
        child: child,
      ),
    );
  }
}

/// Where a row ([TodoLit]) stands, for its tab ([TodoTabbed]) to stand over it.
final class TodoRowAnchor {
  RenderBox? _box;

  /// The render box of the row, while it is among the rows.
  RenderBox? get box => _box;

  /// The row's size, as it was last laid out; kept by the row itself, as
  /// none but its parent may ask a box its size while the frame is laid out.
  Size? get size => _box == null ? null : _size;
  Size? _size;
}

/// The row [anchor] stands for.
class TodoAnchored extends SingleChildRenderObjectWidget {
  const TodoAnchored({super.key, required this.anchor, super.child});

  final TodoRowAnchor anchor;

  @override
  RenderTodoAnchored createRenderObject(BuildContext context) =>
      RenderTodoAnchored(anchor);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTodoAnchored renderObject,
  ) {
    renderObject.anchor = anchor;
  }
}

/// The render object of [TodoAnchored]: tells its [TodoRowAnchor] where it stands and how big.
class RenderTodoAnchored extends RenderProxyBox {
  RenderTodoAnchored(this._anchor);

  TodoRowAnchor _anchor;

  set anchor(TodoRowAnchor value) {
    if (identical(value, _anchor)) return;
    if (identical(_anchor._box, this)) _anchor._box = null;
    _anchor = value;
    if (attached) _stand();
  }

  void _stand() {
    _anchor
      .._box = this
      .._size = hasSize ? size : null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _stand();
  }

  @override
  void detach() {
    if (identical(_anchor._box, this)) _anchor._box = null;
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    _anchor._size = size;
  }
}

/// The rows, the first child, and the tab of the row [anchor] stands for,
/// the second, its bottom right on the top right of that row. The tab is
/// put there as the rows are laid out, and not as they are painted, as a
/// [CompositedTransformFollower] would: a tooltip on it finds its place
/// while the frame is laid out, and Flutter fails a frame that asks it of a
/// follower, painting it red. The owner's word of 2026-10-30, «при переносе
/// всё моргает красным».
class TodoTabbed extends MultiChildRenderObjectWidget {
  const TodoTabbed({
    super.key,
    required this.anchor,
    this.inline = false,
    this.outline,
    super.children,
  });

  final TodoRowAnchor? anchor;

  /// The colour of the line drawn round the row and its tab, as one shape
  /// ([todoLitOutline]); none drawn without it.
  final Color? outline;

  /// Whether the tab stands in the first line of the row, at its right end,
  /// rather than over it.
  final bool inline;

  @override
  RenderTodoTabbed createRenderObject(BuildContext context) =>
      RenderTodoTabbed(anchor)
        ..inline = inline
        ..outline = outline;

  @override
  void updateRenderObject(BuildContext context, RenderTodoTabbed renderObject) {
    renderObject
      ..anchor = anchor
      ..inline = inline
      ..outline = outline;
  }
}

class _TabbedParentData extends ContainerBoxParentData<RenderBox> {}

/// The render object of [TodoTabbed]: the rows, and the tab laid over the row's right end.
class RenderTodoTabbed extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _TabbedParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _TabbedParentData> {
  RenderTodoTabbed(this._anchor);

  TodoRowAnchor? _anchor;
  bool _inline = false;
  Color? _outline;

  set inline(bool value) {
    if (value == _inline) return;
    _inline = value;
    markNeedsLayout();
  }

  set outline(Color? value) {
    if (value == _outline) return;
    _outline = value;
    markNeedsPaint();
  }

  set anchor(TodoRowAnchor? value) {
    // The rows may have moved under the same anchor without being laid out
    // again here: the tab is put anew on every build that has one.
    _anchor = value;
    if (value != null) markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _TabbedParentData) {
      child.parentData = _TabbedParentData();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      firstChild?.getMinIntrinsicWidth(height) ?? 0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      firstChild?.getMaxIntrinsicWidth(height) ?? 0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      firstChild?.getMinIntrinsicHeight(width) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      firstChild?.getMaxIntrinsicHeight(width) ?? 0;

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      constraints.constrain(firstChild?.getDryLayout(constraints) ?? Size.zero);

  @override
  void performLayout() {
    final rows = firstChild;
    if (rows == null) {
      size = constraints.smallest;
      return;
    }
    rows.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(rows.size);
    _row = null;
    final tab = childAfter(rows);
    if (tab == null) return;
    tab.layout(const BoxConstraints(), parentUsesSize: true);
    final row = _row = _rowRect();
    (tab.parentData! as _TabbedParentData).offset = row == null
        ? Offset.zero
        : _inline
        ? row.topRight + Offset(-tab.size.width, todoInlineTabDrop)
        : row.topRight - tab.size.bottomRight(Offset.zero);
  }

  /// Where the row with the tab stood at the last layout, for its outline.
  Rect? _row;

  /// Where the row [_anchor] stands for is, here; nowhere while it is not
  /// among the rows.
  Rect? _rowRect() {
    final row = _anchor?._box;
    final size = _anchor?.size;
    if (row == null || size == null) return null;
    final path = <RenderObject>[];
    for (RenderObject? node = row; !identical(node, this); node = node.parent) {
      if (node == null) return null;
      path.add(node);
    }
    final transform = Matrix4.identity();
    RenderObject parent = this;
    for (final child in path.reversed) {
      parent.applyPaintTransform(child, transform);
      parent = child;
    }
    return MatrixUtils.transformRect(transform, Offset.zero & size);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
    final colour = _outline;
    final row = _row;
    final rows = firstChild;
    final tab = rows == null ? null : childAfter(rows);
    if (colour == null || row == null || tab == null || !tab.hasSize) return;
    final tabAt = (tab.parentData! as _TabbedParentData).offset;
    context.canvas.drawPath(
      todoLitOutline(
        row.shift(offset),
        _inline ? null : (offset + tabAt) & tab.size,
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = colour,
    );
  }
}

/// The outline ([todoLitOutline]) of what the grip carries ([_TodoRowsState
/// ._carried]): its row, and over the row's right end its tab, [tabWidth]
/// wide, unless the tab stands [inline], in the row.
class TodoLitOutlinePainter extends CustomPainter {
  const TodoLitOutlinePainter({
    required this.colour,
    required this.inline,
    required this.tabWidth,
  });

  final Color colour;
  final bool inline;
  final double? tabWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect row;
    final Rect? tab;
    if (inline) {
      row = Offset.zero & size;
      tab = null;
    } else {
      final width = tabWidth;
      // Not before the carrying took the widths.
      if (width == null) return;
      row = Rect.fromLTRB(0, todoTabHeight, size.width, size.height);
      tab = Rect.fromLTWH(size.width - width, 0, width, todoTabHeight);
    }
    canvas.drawPath(
      todoLitOutline(row, tab),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = colour,
    );
  }

  @override
  bool shouldRepaint(TodoLitOutlinePainter old) =>
      old.colour != colour || old.inline != inline || old.tabWidth != tabWidth;
}

/// The outline of a lit [row] and of the [tab] over its right end, if it
/// has one there, as one shape: the line goes round the two of them and not
/// between them. Drawn half a point in, as [Border.all] draws, so as not to
/// cross what stands beside them.
Path todoLitOutline(Rect row, Rect? tab) {
  const radius = Radius.circular(todoTabRadius);
  const inset = 0.5;
  final ground = row.deflate(inset);
  if (tab == null) {
    return Path()..addRRect(RRect.fromRectAndRadius(ground, radius));
  }
  return Path.combine(
    PathOperation.union,
    Path()..addRRect(
      RRect.fromRectAndCorners(
        ground,
        topLeft: radius,
        bottomLeft: radius,
        bottomRight: radius,
      ),
    ),
    // Down into the row, so that no seam is left where the two meet.
    Path()..addRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTRB(
          tab.left + inset,
          tab.top + inset,
          tab.right - inset,
          tab.bottom + 2 * inset,
        ),
        topLeft: radius,
        topRight: radius,
      ),
    ),
  );
}

/// The row of a task that one of its level carried by its grip may be put
/// before or after, which shows where it would go: a [TodoDrop.preview] of what
/// is carried opens room over it while the grip carrying it is over its upper
/// half, and under it over the lower half, so that what is carried stands
/// where it would, out from under the pointer: the owner's word of
/// 2026-11-01, «вместо зеленой полосы копия раздела или задачи уже встают на
/// своё место». One that [takes] nothing shows nothing, nor where it [fits]
/// nothing: where what is carried already stands.
class TodoDrop<T extends Object> extends StatefulWidget {
  const TodoDrop({
    super.key,
    required this.takes,
    required this.onDrop,
    required this.preview,
    required this.child,
    this.fits,
    this.side,
    this.previewBefore = false,
    this.depth = todoTabHeight / 2,
  });

  final bool takes;

  /// How far down what is carried its middle stands ([_TodoRowsState._aimDepth]).
  final double depth;
  final void Function({required bool after}) onDrop;

  /// What is carried, as it would stand.
  final WidgetBuilder preview;
  final Widget child;

  /// Whether a drop before the row, or [after] it, would move anything.
  final bool Function({required bool after})? fits;

  /// The side what is carried goes to wherever over the row it is: after
  /// it, under the last row of a section, for the section carried.
  final bool? side;

  /// Whether the [preview] stands over the row whatever the side: over the
  /// fields under the rows, which take what goes after the last of them.
  final bool previewBefore;

  @override
  State<TodoDrop<T>> createState() => _DropState<T>();
}

class _DropState<T extends Object> extends State<TodoDrop<T>> {
  /// Where the carried task would go, while it is over the row.
  bool? _after;

  /// The row itself, without the room a preview opens beside it: what the
  /// pointer is over the upper or the lower half of.
  final _row = GlobalKey();

  bool _fits(bool after) => widget.fits?.call(after: after) ?? true;

  void _aim(Offset feedback) {
    if (widget.side case final side?) {
      if (_after != side) setState(() => _after = side);
      return;
    }
    final box = _row.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    // The middle of what is carried, not the pointer over it.
    final middle = box.globalToLocal(feedback).dy + widget.depth;
    final after = middle >= box.size.height / 2;
    if (after != _after) setState(() => _after = after);
  }

  @override
  Widget build(BuildContext context) => DragTarget<T>(
    onWillAcceptWithDetails: (_) => widget.takes,
    onMove: (details) {
      if (widget.takes) _aim(details.offset);
    },
    onLeave: (_) => setState(() => _after = null),
    onAcceptWithDetails: (_) {
      final after = _after ?? false;
      setState(() => _after = null);
      if (_fits(after)) widget.onDrop(after: after);
    },
    builder: (context, candidates, _) {
      final aimed = candidates.isEmpty ? null : _after;
      final after = aimed != null && _fits(aimed) ? aimed : null;
      final under = after != null && after && !widget.previewBefore;
      final over = after != null && !under;
      Widget preview() => IgnorePointer(
        key: const ValueKey('todo-drop'),
        child: widget.preview(context),
      );
      // The row stays the second child whatever is shown, so that it keeps
      // what it holds while room opens and closes beside it.
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (over) preview() else const SizedBox.shrink(),
          KeyedSubtree(key: _row, child: widget.child),
          if (under) preview() else const SizedBox.shrink(),
        ],
      );
    },
  );
}

/// The room between two paragraphs of a comment, over that between its
/// lines, and between the words and the comment: the owner's words of
/// 2026-10-30, «между абзацами пусть будет чуть больше пространства» and
/// «между заголовком и комментарием тоже добавь отступ».
const double todoParagraphGap = 4;

/// The comment field's caret, and the room the field keeps for it at the
/// end of each line: the caret's width and a point beside it, as
/// [RenderEditable] has them. The comment shown wraps short of its edge by
/// as much, so that it wraps where its field will.
const double todoCursorWidth = 2;

/// The room a comment keeps at the end of each line for the caret.
const double todoCaretRoom = todoCursorWidth + 1;

/// How round a tab's corners, and the ground of its row, are.
const double todoTabRadius = 4;

/// How far one step of a nested task moves it.
const double todoNestingStep = 8;

/// The words of a heading, a small caption, and of its field.
TextStyle? todoHeadingStyle(ThemeData theme) =>
    smaller(theme, quieted(theme, theme.textTheme.bodySmall));

/// The words of a task in its row: crossed out and quiet once [done];
/// in a colour while [taken] to a session and not done, so that the tasks
/// at work stand out of the list — the owner's word of 2026-11-06,
/// «выдели задачи, взятые в работу, цветом». The green the Worktrees block
/// writes «merged» in ([markMoving]), by his word of the same day, «сделай
/// цвет взятой задачи таким же, как надпись "влита" в Worktree».

TextStyle? todoWordsStyle(
  ThemeData theme, {
  bool done = false,
  bool taken = false,
}) {
  final plain = theme.textTheme.bodySmall;
  if (done) {
    return quieted(
      theme,
      plain,
    )?.copyWith(decoration: TextDecoration.lineThrough);
  }
  return taken ? plain?.copyWith(color: markMoving(theme.brightness)) : plain;
}

/// The row that folds the done tasks under «Done (N)»: [says] after the fold
/// sign, [open] when they stand, and a press calls [onToggle]. [key] is the row's key.
Widget todoDoneFold(
  BuildContext context,
  String says, {
  required bool open,
  required VoidCallback onToggle,
  Key? key = const ValueKey('todo-done'),
}) {
  final theme = Theme.of(context);
  return InkWell(
    key: key,
    onTap: onToggle,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: SizedBox(
        height: rowActionHeight,
        child: Row(
          children: [
            SizedBox(
              width: todoMarkWidth,
              child: FoldMark(
                folded: !open,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: todoMarkGap),
            Expanded(
              child: Text(
                says,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: quieted(theme, theme.textTheme.bodySmall),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The ground of the tab (the tab of a row), and of what its grip carries.
BoxDecoration todoTabGround(Color lit) => BoxDecoration(
  color: lit,
  borderRadius: const BorderRadius.vertical(
    top: Radius.circular(todoTabRadius),
  ),
);

/// How far [point] is from [target]: none inside it.
double todoApart(Rect target, Offset point) {
  final dx = max(0.0, max(target.left - point.dx, point.dx - target.right));
  final dy = max(0.0, max(target.top - point.dy, point.dy - target.bottom));
  return sqrt(dx * dx + dy * dy);
}

/// Whether a pointer [now] that far from a tab is still on its way to it,
/// having come [left] that near: no further, but for a hand that wavers by
/// a point or two.
bool todoNearer(double now, double left) => now <= left + 2;

/// How much what a grip carries fades under the pointer, while its copy
/// stands where it would go in full ([TodoDrop.preview]): the owner's word of
/// 2026-11-01, «копию сделай полноценной по цвету, а переносимый
/// раздел-задачу полупрозрачной».
const double todoCarriedAloftFade = 0.6;

/// How much a task carried by its grip fades in its row, as a section's
/// heading carried on the panel does.
const double todoCarriedFade = 0.35;
