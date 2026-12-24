import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_diff.dart';
import '../markdown/md_over.dart';
import '../markdown/md_view.dart';
import '../shared/app_buttons.dart';
import '../tracker/tracker_task_view.dart' show trackerInsert, trackerIsEnter;
import 'line_comment_card.dart';
import 'line_comments_book.dart';
import 'line_drafts.dart';
import 'task_changes_book.dart';

/// What a [LineCommentsPane] lays over a file's changes: for a
/// [MarkdownView]'s `over`, `onLine` and `lines`.
typedef LineCommentsLaid = ({
  MdOver Function(
    BuildContext context,
    MdDiff diff,
    MdOverSpace space, {
    required bool fresh,
  })?
  over,
  ValueChanged<int?>? onLine,
  MarkdownLines lines,
});

/// The open file of a tab of changes with the owner's comments on it (task
/// 382): those on its lines under them, those on the whole of it in a strip
/// over it, and the field one is written in.
class LineCommentsPane extends StatefulWidget {
  const LineCommentsPane({
    super.key,
    required this.book,
    required this.shown,
    required this.onDone,
    required this.builder,
  });

  final LineCommentsBook book;
  final ShownChange shown;

  /// The field closed: the keys are the tab's again.
  final VoidCallback onDone;
  final Widget Function(BuildContext context, LineCommentsLaid laid) builder;

  @override
  State<LineCommentsPane> createState() => LineCommentsPaneState();
}

class LineCommentsPaneState extends State<LineCommentsPane>
    implements LineCommentPresses {
  final _lines = MarkdownLines();
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'a comment on a changed line');

  /// Stays with the field as its card goes to another line, or to a sent
  /// comment.
  final _fieldKey = GlobalKey(debugLabel: 'a comment on a changed line');
  final _strip = ScrollController();

  /// The draft [_text] is of.
  String? _field;

  /// The line under the pointer, and the lines a drag from its «+» took.
  int? _line;
  ({int first, int last})? _drag;

  /// The line the «+» stands by; none while the text scrolls, unless a drag
  /// from it holds it. Not said by a [setState]: that built the whole view
  /// anew, and as a scroll puts another line under the pointer on each frame,
  /// one took up to four times as long.
  final _plusAt = ValueNotifier<int?>(null);
  void _placePlus() =>
      _plusAt.value = _drag?.first ?? (_still == null ? _line : null);

  /// Runs while the text scrolls and until it has stood for [_stands]: a
  /// wheel turns by steps, each a scroll of its own.
  Timer? _still;
  static const _stands = Duration(milliseconds: 200);

  bool _scrolled(ScrollUpdateNotification step) {
    if (step.metrics.axis != Axis.vertical) return false;
    _still?.cancel();
    _still = Timer(_stands, () {
      _still = null;
      _placePlus();
    });
    _placePlus();
    return false;
  }

  /// The closed comments shown.
  final _unfolded = <String>{};

  /// The changes the view drew last, and the file they are of.
  MdDiff? _diff;
  ShownChange? _diffOf;

  /// The file as the lines drawn have it: the one open, or as it was before,
  /// till its changes are found anew.
  ShownChange? get _drawn =>
      _diffOf?.file.key == widget.shown.file.key ? _diffOf : null;

  /// Whether the strip over the file was built last.
  bool _hasStrip = false;

  LineCommentsBook get _book => widget.book;

  @override
  void initState() {
    super.initState();
    _text.addListener(_typed);
    _focus.onKeyEvent = _key;
    _book.addListener(_moved);
    _moved();
  }

  @override
  void didUpdateWidget(LineCommentsPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.book, _book)) return;
    oldWidget.book.removeListener(_moved);
    _book.addListener(_moved);
    _moved();
  }

  @override
  void dispose() {
    _book.removeListener(_moved);
    _text.dispose();
    _focus.dispose();
    _strip.dispose();
    _still?.cancel();
    _plusAt.dispose();
    super.dispose();
  }

  /// The field open is another: its words, and the keys.
  void _moved() {
    final field = _book.field;
    if (field?.id == _field) return;
    _field = field?.id;
    if (field == null) return;
    _text.value = TextEditingValue(
      text: field.inField,
      selection: TextSelection.collapsed(offset: field.inField.length),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _field == field.id) _focus.requestFocus();
    });
    _shows = true;
  }

  /// The line of the open field is to be brought into sight.
  bool _shows = false;
  List<Object?> _typedAt = const [];

  void _typed() {
    final id = _field;
    if (id == null) return;
    _book.drafts.type(id, _text.text);
    // The card grows with the words: only their size is drawn here.
    final now = [_text.text, _book.drafts.tooLong(id)];
    if (listEquals(now, _typedAt)) return;
    _typedAt = now;
    if (mounted) setState(() {});
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      // An input method takes back the word it is composing by it.
      if (_text.value.composing.isValid && !_text.value.composing.isCollapsed) {
        return KeyEventResult.ignored;
      }
      _book.dismiss();
      widget.onDone();
      return KeyEventResult.handled;
    }
    if (!trackerIsEnter(event, _text)) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed) {
      trackerInsert(_text, '\n', node);
    } else if (event is KeyDownEvent) {
      act(
        const Act(
          OwnerAction.changesPress,
          by: ActBy.key,
          what: ActOf.lineComment,
        ),
      );
      if (_book.save()) widget.onDone();
    }
    return KeyEventResult.handled;
  }

  /// Opens a field on the lines selected, or on the one under the pointer;
  /// on the file, where it has none. False with nothing to write on.
  bool write() {
    if (!_book.takes) return false;
    if (widget.shown.document == null) {
      _book.writeOnFile();
      return true;
    }
    final diff = _diff;
    // The file changed, and its lines drawn are still those before.
    if (diff == null || !identical(_diffOf, widget.shown)) return false;
    final selected = _lines.selected;
    final first = selected?.first ?? _line, last = selected?.last ?? _line;
    if (first == null || last == null) return false;
    _book.write(widget.shown, diff, first, last);
    return true;
  }

  @override
  void more(int comment) => _book.writeMore(comment);

  @override
  void close(int comment, {required bool closed}) {
    final id = _book.sent.comment(comment)?.id;
    setState(() => _unfolded.remove(id));
    _book.close(comment, closed: closed);
  }

  @override
  void edit(String draft) => _book.edit(draft);

  @override
  void remove(String draft) => _book.drafts.remove(draft);

  /// The field, when it is in the card of [one].
  LineCommentField? _fieldOf(StandingComment one) {
    final LineDraft? field = _book.field;
    if (field == null || one.draft?.id != field.id) return null;
    return (
      key: _fieldKey,
      text: _text,
      focus: _focus,
      tooLong: _book.drafts.tooLong(field.id),
    );
  }

  /// Closed, and nothing not sent on it.
  static bool _isClosed(StandingComment one) =>
      (one.sent?.closed ?? false) && one.draft == null;

  bool _isFolded(StandingComment one) =>
      _isClosed(one) && !_unfolded.contains(one.key);

  void _fold(List<StandingComment> closed) => setState(() {
    final keys = [for (final one in closed) one.key];
    if (keys.every(_unfolded.contains)) {
      _unfolded.removeAll(keys);
    } else {
      _unfolded.addAll(keys);
    }
  });

  Widget _closedSign(BuildContext context, List<StandingComment> closed) =>
      SmallButton(
        key: ValueKey('comments-closed-${closed.first.key}'),
        size: null,
        tooltip: AppLocalizations.of(context)!.lineCommentsShown(closed.length),
        act: const Act(OwnerAction.changesPress, what: ActOf.lineComment),
        onPressed: () => _fold(closed),
        child: Icon(
          Icons.mark_chat_read_outlined,
          size: 13,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );

  /// The cards of [all], one under another, and how high they are.
  ({double height, List<Widget> cards}) _cards(
    LineCommentLook look,
    List<StandingComment> all,
    double width,
  ) {
    var height = 0.0;
    final cards = <Widget>[];
    for (final one in all) {
      if (_isFolded(one)) continue;
      final card = look.card(
        one,
        width,
        field: _fieldOf(one),
        book: _book,
        presses: this,
      );
      // None under the last: a point over a line costs a whole blank one.
      final above = cards.isEmpty ? 0.0 : LineCommentLook.between;
      height += above + card.height;
      cards.add(
        Padding(
          key: one.line == null && one.key == _book.at ? _aimed : null,
          padding: EdgeInsets.only(top: above),
          child: card.child,
        ),
      );
    }
    return (height: height, cards: cards);
  }

  /// The widest a card is: longer lines are hard to read.
  static const _widest = 800.0;

  MdOver _over(
    BuildContext context,
    MdDiff diff,
    MdOverSpace space, {
    required bool fresh,
  }) {
    if (fresh &&
        (!identical(_diff, diff) || !identical(_diffOf, widget.shown))) {
      final had = _diff != null;
      _diff = diff;
      _diffOf = widget.shown;
      // The strip over the file waits for its changes.
      if (!had ||
          _hasStrip ||
          _book.standing(widget.shown, diff).over.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      }
    }
    final look = LineCommentLook(context);
    // Till the changes of a long text are found, the lines drawn are those of
    // the file as it was: what stands on them stays, and none is written on.
    final shown = _drawn;
    if (shown == null) return const MdOver();
    final all = _book.standing(shown, diff);
    final field = _book.field;
    final rooms = <int, int>{};
    final items = <MdOverItem>[];
    ({int first, int last})? picked = _drag;
    final width = math.min(_widest, space.width - 8);
    for (final MapEntry(key: line, value: here) in all.under.entries) {
      final (:height, :cards) = _cards(look, here, width);
      final closed = here.where(_isClosed).toList();
      if (closed.isNotEmpty) {
        items.add(
          MdOverItem(
            line: line,
            spot: MdOverSpot.end,
            key: ValueKey('closed-$line'),
            child: _closedSign(context, closed),
          ),
        );
      }
      if (cards.isEmpty) continue;
      rooms[line] = ((height + 1) / space.line).ceil();
      items.add(
        MdOverItem(
          line: line,
          spot: MdOverSpot.room,
          key: ValueKey('room-$line'),
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Align(
              alignment: Alignment.topLeft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: cards,
              ),
            ),
          ),
        ),
      );
      for (final one in here) {
        if (field == null || one.draft?.id != field.id) continue;
        if (one.sent == null) picked ??= (first: one.first ?? line, last: line);
        if (_shows) {
          _shows = false;
          _lines.show(line);
        }
      }
    }
    if (fresh) _land(all);
    return MdOver(
      rooms: rooms,
      items: items,
      picked: picked,
      pointed: !_book.takes || !fresh
          ? null
          : (
              line: _plusAt,
              child: _Plus(
                onDown: () => _plusDown(shown, diff),
                onMove: _plusMove,
                onUp: () => _plusUp(shown, diff),
                onCancel: () => _dragTo(null),
                onPressed: acted(
                  const Act(OwnerAction.changesPress, what: ActOf.lineComment),
                  () {
                    final at = _plusAt.value;
                    if (at != null) _book.write(shown, diff, at, at);
                  },
                ),
              ),
            ),
    );
  }

  /// Brings the comment gone to into sight, once its line is known.
  void _land(StandingComments all) {
    final aim = _book.aim;
    if (aim == null) return;
    for (final one in all.under.values.expand((here) => here)) {
      if (one.key != aim) continue;
      _afterFrame(aim, () {
        _lines.show(one.line!, lead: MarkdownView.changeLead);
      });
      return;
    }
  }

  /// The same of one over the file, in the strip being built with [over].
  void _landInStrip(List<StandingComment> over) {
    final aim = _book.aim;
    if (aim == null || !over.any((one) => one.key == aim)) return;
    _afterFrame(aim, () {
      if (!_strip.hasClients) return;
      final card = _aimed.currentContext?.findRenderObject();
      // Closed, it is a sign over the others.
      if (card == null) return _strip.jumpTo(0);
      unawaited(_strip.position.ensureVisible(card));
    });
  }

  void _afterFrame(String aim, VoidCallback go) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _book.aim != aim) return;
      _book.landed();
      go();
    });
  }

  /// The card in the strip of the comment gone to last.
  final _aimed = GlobalKey(debugLabel: 'the comment gone to over a file');

  // The «+» ------------------------------------------------------------------

  int? _downAt;

  void _dragTo(({int first, int last})? drag) {
    if (drag == _drag) return;
    setState(() => _drag = drag);
    _placePlus();
  }

  void _plusDown(ShownChange shown, MdDiff diff) {
    final line = _plusAt.value;
    if (line == null) return;
    // Shift takes the lines up to this one into the field open.
    if (heldModifiers().shift && _book.extend(shown, diff, line)) {
      _downAt = null;
      return;
    }
    _downAt = line;
    _dragTo((first: line, last: line));
  }

  void _plusMove(Offset global) {
    final from = _downAt;
    final to = _lines.near(global);
    if (from == null || to == null) return;
    _dragTo((first: math.min(from, to), last: math.max(from, to)));
  }

  void _plusUp(ShownChange shown, MdDiff diff) {
    final drag = _drag;
    _downAt = null;
    if (drag == null) return;
    act(
      Act(
        OwnerAction.changesPress,
        by: drag.first == drag.last ? null : ActBy.drag,
        what: ActOf.lineComment,
      ),
    );
    _dragTo(null);
    _book.write(shown, diff, drag.first, drag.last);
  }

  void _pointed(int? line) {
    _line = line;
    _placePlus();
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.shown;
    final laid = widget.builder(context, (
      over:
          _book.takes ||
              _book.sent.comments.isNotEmpty ||
              _book.drafts.all.isNotEmpty
          ? _over
          : null,
      onLine: _book.takes ? _pointed : null,
      lines: _lines,
    ));
    // The lines of a text are waited for: a comment on them would stand over
    // the file for a frame.
    final lined = shown.document != null;
    final drawn = lined ? _drawn : shown;
    final over = drawn == null
        ? const <StandingComment>[]
        : _book.standing(drawn, lined ? _diff : null).over;
    _hasStrip = over.isNotEmpty;
    if (identical(drawn, shown)) _landInStrip(over);
    final closed = over.where(_isClosed).toList();
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (over.isEmpty)
            const SizedBox.shrink()
          else
            ConstrainedBox(
              key: const ValueKey('comments-strip'),
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 0.4,
              ),
              child: SingleChildScrollView(
                controller: _strip,
                primary: false,
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (closed.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: _closedSign(context, closed),
                      ),
                    ..._cards(
                      LineCommentLook(context),
                      over,
                      math.min(_widest, constraints.maxWidth - 16),
                    ).cards,
                  ],
                ),
              ),
            ),
          Expanded(
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: _scrolled,
              child: laid,
            ),
          ),
        ],
      ),
    );
  }
}

/// The button beside the line under the pointer: a press opens a field under
/// it, a drag takes the lines it goes over.
class _Plus extends StatelessWidget {
  const _Plus({
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancel,
    required this.onPressed,
  });

  final VoidCallback onDown, onUp, onCancel;
  final VoidCallback? onPressed;
  final ValueChanged<Offset> onMove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: AppLocalizations.of(context)!.lineCommentAdd,
      waitDuration: buttonTooltipWait,
      child: Semantics(
        button: true,
        onTap: onPressed,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Listener(
            key: const ValueKey('comment-plus'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              if (event.buttons == kPrimaryButton) onDown();
            },
            onPointerMove: (event) => onMove(event.position),
            onPointerUp: (_) => onUp(),
            onPointerCancel: (_) => onCancel(),
            child: Center(
              child: SizedBox.square(
                dimension: 16,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Icon(Icons.add, size: 14, color: scheme.onPrimary),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
