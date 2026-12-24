import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../console/console_font.dart';
import '../console/console_palette.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart';
import '../tracker/tracker_grid.dart';
import 'line_comments_book.dart';
import 'line_drafts.dart' show LineDrafts;
import 'line_place.dart';

/// What a comment is on, in words: a line, lines or the whole file.
String lineCommentPlace(AppLocalizations words, LinePlace place) {
  final anchor = place.anchor;
  if (anchor == null) return words.lineCommentLines(0, 0);
  final to = anchor.to == anchor.from ? 0 : anchor.to;
  return place.now == null
      ? words.lineCommentLinesOld(anchor.from, to)
      : words.lineCommentLines(anchor.from, to);
}

/// The file a comment is on, by its last name, and what of it.
String lineCommentWhere(AppLocalizations words, LinePlace place) =>
    '${place.file.substring(place.file.lastIndexOf(RegExp('[/:]')) + 1)}, '
    '${lineCommentPlace(words, place)}';

/// A part of a comment's card: how high it is, known before it is laid out,
/// and what is drawn there.
typedef _Part = ({double height, Widget child});

/// The field a card holds: its words, its focus and its keys.
typedef LineCommentField = ({
  Key key,
  TextEditingController text,
  FocusNode focus,
  bool tooLong,
});

/// A field of a comment's words, or of the words to all of them, in the face
/// the comments are drawn in, not the console's (the owner at the trial of
/// task 382, 2026-12-23): no box around it, [hint] while empty.
Widget lineCommentInput({
  required Key key,
  required TextEditingController controller,
  required FocusNode focusNode,
  required TextStyle style,
  required String hint,
  required TextStyle hintStyle,
  int? minLines,
  int? maxLines,
  bool expands = false,
}) => TextField(
  key: key,
  controller: controller,
  focusNode: focusNode,
  minLines: minLines,
  maxLines: maxLines,
  expands: expands,
  textAlignVertical: expands ? TextAlignVertical.top : null,
  keyboardType: TextInputType.multiline,
  textInputAction: TextInputAction.newline,
  style: style,
  strutStyle: lineCommentStrut(style),
  cursorColor: style.color,
  cursorWidth: lineCommentCursor,
  decoration: InputDecoration.collapsed(hintText: hint, hintStyle: hintStyle),
);

/// The lines of a [lineCommentInput]: each as high as another, whatever its
/// letters, so that its height is known before it is laid out.
StrutStyle lineCommentStrut(TextStyle style) =>
    StrutStyle.fromTextStyle(style, forceStrutHeight: true);

/// How wide the cursor of a [lineCommentInput] is.
const lineCommentCursor = 1.5;

/// What a press on a comment's card does.
abstract interface class LineCommentPresses {
  void more(int comment);
  void close(int comment, {required bool closed});
  void edit(String draft);
  void remove(String draft);
}

/// How the comments on changed lines are drawn, and how high each is: the
/// room under a line is kept in the text before its comments are laid out
/// (task 382), so both are of the same parts.
class LineCommentLook {
  LineCommentLook(BuildContext context)
    : theme = Theme.of(context),
      words = AppLocalizations.of(context)!,
      grid = TrackerGrid.of(ConsoleFont.of(context)),
      scaler = MediaQuery.textScalerOf(context),
      direction = Directionality.of(context);

  final ThemeData theme;
  final AppLocalizations words;
  final TrackerGrid grid;
  final TextScaler scaler;
  final TextDirection direction;

  late final TextStyle small = theme.textTheme.bodySmall!;
  late final TextStyle quiet = quietIn(theme, small, null)!;
  late final TextStyle name = small.copyWith(fontWeight: FontWeight.w600);
  late final Color amber = sectionHueColour(
    SectionHue.orange,
    theme.brightness,
  );
  late final Color green = sectionHueColour(SectionHue.green, theme.brightness);
  late final TextStyle code = grid.text.copyWith(
    fontSize: small.fontSize,
    color: quiet.color,
    height: 1.25,
  );

  static const _across = 10.0, _over = 4.0, _under = 4.0;

  /// The air between two cards.
  static const between = 4.0;

  /// The most lines of a field before it scrolls inside.
  static const _fieldLines = 12;

  /// The heights of the words measured lately, by what they were measured
  /// by.
  static final _heights = <(TextSpan, double, TextScaler, int?), double>{};

  double _heightOf(TextSpan words, double width, {int? maxLines}) {
    final key = (words, width, scaler, maxLines);
    if (_heights[key] case final known?) return known;
    final painter = TextPainter(
      text: words,
      textDirection: direction,
      textScaler: scaler,
      maxLines: maxLines,
    )..layout(maxWidth: math.max(0, width));
    final height = painter.height.ceilToDouble();
    painter.dispose();
    if (_heights.length > 600) _heights.clear();
    return _heights[key] = height;
  }

  _Part _said(TextSpan said, double width, {int? maxLines}) => (
    height: _heightOf(said, width, maxLines: maxLines),
    child: RichText(
      text: said,
      textScaler: scaler,
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
    ),
  );

  static _Part _air(double height) =>
      (height: height, child: const SizedBox.shrink());

  late final double _lineHeight = _heightOf(
    TextSpan(text: 'Йg', style: name),
    1000,
  );

  _Part _head({
    DateTime? at,
    List<(String, Color)> notes = const [],
    List<Widget> presses = const [],
  }) => (
    height: _lineHeight,
    child: Row(
      children: [
        Expanded(
          child: RichText(
            textScaler: scaler,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            text: TextSpan(
              children: [
                TextSpan(text: words.lineCommentYou, style: name),
                if (at != null)
                  TextSpan(
                    text: '  ${formatTimeNear(words, at, now: clock.now())}',
                    style: quiet,
                  ),
                for (final (said, colour) in notes)
                  TextSpan(
                    text: '   $said',
                    style: small.copyWith(color: colour),
                  ),
              ],
            ),
          ),
        ),
        for (final press in presses)
          Padding(padding: const EdgeInsets.only(left: 12), child: press),
      ],
    ),
  );

  /// How high a field of [text] is in [width].
  double _fieldHeight(String text, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text.isEmpty ? ' ' : text, style: small),
      strutStyle: lineCommentStrut(small),
      textDirection: direction,
      textScaler: scaler,
      maxLines: _fieldLines,
      // The field keeps its cursor and a point past its last letter.
    )..layout(maxWidth: math.max(0, width - lineCommentCursor - 1));
    final height = painter.height.ceilToDouble();
    painter.dispose();
    return height;
  }

  List<_Part> _fieldParts(
    LineCommentField field,
    LinePlace place,
    double width,
  ) {
    final typed = field.text.text;
    final said = field.tooLong
        ? words.lineCommentTooLong(LineDrafts.longestWords, typed.trim().length)
        : words.lineCommentKeys(lineCommentPlace(words, place));
    return [
      (
        height: _fieldHeight(typed, width),
        child: lineCommentInput(
          key: field.key,
          controller: field.text,
          focusNode: field.focus,
          style: small,
          hint: words.lineCommentHint,
          hintStyle: quiet,
          expands: true,
        ),
      ),
      _air(3),
      _said(
        TextSpan(
          text: said,
          style: field.tooLong ? small.copyWith(color: amber) : quiet,
        ),
        width,
        maxLines: 1,
      ),
    ];
  }

  /// The parts of [one]'s card in [width] points, [field] in it when it is
  /// the one open.
  List<_Part> _parts(
    StandingComment one,
    double width, {
    required LineCommentField? field,
    required LineCommentsBook book,
    required LineCommentPresses presses,
  }) {
    final sent = one.sent, draft = one.draft;
    TextSpan plain(String text) => TextSpan(text: text, style: small);
    final parts = <_Part>[];
    final moved = [if (one.changed) (words.lineCommentChanged, amber)];

    if (sent == null) {
      if (field != null) return _fieldParts(field, one.place, width);
      return [
        _head(
          notes: moved,
          presses: [
            _Word(
              key: ValueKey('comment-delete-${draft!.id}'),
              look: this,
              said: words.lineCommentDelete,
              act: const Act(
                OwnerAction.changesPress,
                what: ActOf.lineComment,
                on: false,
              ),
              onPressed: () => presses.remove(draft.id),
            ),
            RichText(
              textScaler: scaler,
              text: TextSpan(
                text: words.lineCommentUnsent,
                style: small.copyWith(color: amber),
              ),
            ),
          ],
        ),
        _air(2),
        if (one.changed) ..._codeOf(one.place, width),
        _pressed(
          _said(plain(draft.text), width),
          book.takes ? () => presses.edit(draft.id) : null,
        ),
      ];
    }

    var first = true;
    for (final said in sent.thread) {
      if (said.answer case final answer?) {
        parts
          ..add(_air(3))
          ..add((
            height: 1,
            child: ColoredBox(color: panelRule(theme).withValues(alpha: 0.5)),
          ))
          ..add(_air(3))
          ..add(
            _said(
              TextSpan(
                children: [
                  TextSpan(
                    text: answer.fixed
                        ? words.lineCommentFixed
                        : words.lineCommentNotDone,
                    style: name.copyWith(color: answer.fixed ? green : amber),
                  ),
                  if (said.text.isNotEmpty)
                    TextSpan(text: ' ${said.text}', style: small),
                  TextSpan(
                    text:
                        '  '
                        '${formatTimeNear(words, answer.at, now: clock.now())}',
                    style: quiet,
                  ),
                ],
              ),
              width,
            ),
          );
        continue;
      }
      if (!first) parts.add(_air(4));
      parts
        ..add(
          _head(
            at: book.sent.packet(said.packet)?.at,
            notes: [
              if (first) ...moved,
              if (first && sent.due && !book.isOnTheWay(said.packet))
                (words.lineCommentWaits, quiet.color ?? small.color!),
            ],
            presses: [
              if (first && book.takes) ...[
                // The words left in a field closed are in it again.
                if (!sent.closed && field == null && !(draft?.ready ?? false))
                  _Word(
                    key: ValueKey('comment-more-${sent.number}'),
                    look: this,
                    said: words.lineCommentMore,
                    act: const Act(
                      OwnerAction.changesPress,
                      what: ActOf.lineComment,
                    ),
                    onPressed: () => presses.more(sent.number),
                  ),
                _Word(
                  key: ValueKey('comment-close-${sent.number}'),
                  look: this,
                  said: sent.closed
                      ? words.lineCommentReopen
                      : words.lineCommentClose,
                  // Told as the change of the tracker it is.
                  act: null,
                  onPressed: () =>
                      presses.close(sent.number, closed: !sent.closed),
                ),
              ],
            ],
          ),
        )
        ..add(_air(2));
      if (first && one.changed) parts.addAll(_codeOf(one.place, width));
      parts.add(_said(plain(said.text), width));
      if (!sent.closed && book.isOnTheWay(said.packet)) {
        parts
          ..add(_air(2))
          ..add(
            _said(
              TextSpan(
                text: !(book.sent.packet(said.packet)?.noted ?? false)
                    ? words.lineCommentNotThere
                    : book.reader.working
                    ? words.lineCommentNotThereAtWork
                    : words.lineCommentNotThereWhenWritten,
                style: quiet,
              ),
              width,
            ),
          );
      }
      first = false;
    }
    if (field != null) {
      parts
        ..add(_air(5))
        ..addAll(_fieldParts(field, one.place, width));
    } else if (draft != null && draft.ready) {
      parts
        ..add(_air(4))
        ..add(
          _head(
            presses: [
              _Word(
                key: ValueKey('comment-delete-${draft.id}'),
                look: this,
                said: words.lineCommentDelete,
                act: const Act(
                  OwnerAction.changesPress,
                  what: ActOf.lineComment,
                  on: false,
                ),
                onPressed: () => presses.remove(draft.id),
              ),
              RichText(
                textScaler: scaler,
                text: TextSpan(
                  text: words.lineCommentUnsent,
                  style: small.copyWith(color: amber),
                ),
              ),
            ],
          ),
        )
        ..add(_air(2))
        ..add(
          _pressed(
            _said(plain(draft.text), width),
            book.takes ? () => presses.edit(draft.id) : null,
          ),
        );
    }
    return parts;
  }

  static _Part _pressed(_Part part, VoidCallback? onPressed) => (
    height: part.height,
    child: PlainPress(
      act: const Act(OwnerAction.changesPress, what: ActOf.edit),
      onPressed: onPressed,
      child: part.child,
    ),
  );

  /// The lines a comment was put on, where they are there no more.
  List<_Part> _codeOf(LinePlace place, double width) => [
    for (final line in place.code.take(3))
      _said(
        TextSpan(text: line.isEmpty ? ' ' : line, style: code),
        width,
        maxLines: 1,
      ),
    if (place.code.length > 3)
      _said(TextSpan(text: '…', style: code), width, maxLines: 1),
    if (place.code.isNotEmpty) _air(3),
  ];

  /// The card of [one], [width] points wide, and how high it is.
  ({double height, Widget child}) card(
    StandingComment one,
    double width, {
    required LineCommentField? field,
    required LineCommentsBook book,
    required LineCommentPresses presses,
  }) {
    final parts = _parts(
      one,
      width - 2 * _across - 2,
      field: field,
      book: book,
      presses: presses,
    );
    final height =
        parts.fold(0.0, (sum, part) => sum + part.height) + _over + _under + 2;
    final on = field != null || book.at == one.key;
    return (
      height: height,
      child: Container(
        key: ValueKey('comment-${one.key}'),
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: panelGround(theme.brightness),
          border: Border.all(
            color: on ? theme.colorScheme.primary : panelRule(theme),
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        padding: const EdgeInsets.fromLTRB(_across, _over, _across, _under),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final part in parts)
              SizedBox(height: part.height, child: part.child),
          ],
        ),
      ),
    );
  }
}

/// A word on a card that takes a press, bright under the pointer.
class _Word extends StatefulWidget {
  const _Word({
    super.key,
    required this.look,
    required this.said,
    required this.act,
    required this.onPressed,
  });

  final LineCommentLook look;
  final String said;
  final Act? act;
  final VoidCallback onPressed;

  @override
  State<_Word> createState() => _WordState();
}

class _WordState extends State<_Word> {
  var _over = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: PlainPress(
        act: widget.act,
        onPressed: widget.onPressed,
        child: RichText(
          textScaler: widget.look.scaler,
          text: TextSpan(
            text: widget.said,
            style: _over ? widget.look.small : widget.look.quiet,
          ),
        ),
      ),
    ),
  );
}
