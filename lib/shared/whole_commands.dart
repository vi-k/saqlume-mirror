/// A command written in words, `/handoff`, kept whole where a paragraph of
/// the window wraps them: «в пикере в шапке беседы команда /handoff
/// некорректно перенеслась. проверить все места, где такое может быть,
/// и починить» (the owner's task 257). The text engine may break a line
/// after any `/` (Unicode's rules of line breaking), and it broke one
/// between the `/` and the word.
///
/// [wholeCommands] puts a word joiner ([wordJoiner]) after the slash, which
/// the engine draws as nothing and breaks on neither side of. The same
/// rules never break before a `/`, even after a space: the word before the
/// command would go to the next line with it, so a zero width space
/// ([breakBefore]) after the space lets the line break there. What a
/// selection copies goes out without them ([withoutJoiners]): a command
/// pasted with them into a prompt is not the command.
///
/// The window's own grid (`MdLayout`) wraps only between words and needs
/// none of it: History, the Conversation's page and the tracker's feed.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart' show Selectable, SelectedContent;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart';

/// U+2060 WORD JOINER: no break on either side of it, and no width.
const wordJoiner = '\u2060';

/// U+200B ZERO WIDTH SPACE: a break after it, and no width.
const breakBefore = '\u200B';

/// A command: `/` at a word's start, then its name, a letter, a figure or
/// `_` first, then those, `-` and `:` (`/skill-creator`,
/// `/superpowers:brainstorm`). Not a slash inside a word or a path
/// (`and/or`, `lib/app`), nor the ones of an address (`https://`).
final _command = RegExp(
  r'(?<![\p{L}\p{N}_./\\:~-])/[\p{L}\p{N}_][\p{L}\p{N}_:-]*',
  unicode: true,
);

/// A letter, a figure or `_`.
final _wordy = RegExp(r'[\p{L}\p{N}_]', unicode: true);

/// What [wholeCommands] puts into [text], in order: where, as an index of
/// [text], what, and the slash it is put for. A [breakBefore] before a
/// command's slash that follows a space; a [wordJoiner] after the slash,
/// and after each `-` of its name that a letter or a figure follows, where
/// the engine breaks a line too (`/skill-` | `creator`).
List<({int at, String what, int slash})> commandMarks(String text) => [
  if (text.contains('/'))
    for (final match in _command.allMatches(text)) ...[
      if (match.start > 0 && text[match.start - 1].trim().isEmpty)
        (at: match.start, what: breakBefore, slash: match.start),
      (at: match.start + 1, what: wordJoiner, slash: match.start),
      for (var at = match.start + 2; at < match.end - 1; at++)
        if (text[at] == '-' && _wordy.hasMatch(text[at + 1]))
          (at: at + 1, what: wordJoiner, slash: match.start),
    ],
];

/// [text] with what keeps each command whole as drawn ([commandMarks]):
/// it wraps before the command and never inside it.
String wholeCommands(String text) {
  final marks = commandMarks(text);
  if (marks.isEmpty) return text;
  final said = StringBuffer();
  var from = 0;
  for (final mark in marks) {
    said
      ..write(text.substring(from, mark.at))
      ..write(mark.what);
    from = mark.at;
  }
  said.write(text.substring(from));
  return '$said';
}

/// A [breakBefore] before a slash or at a line's end, where a selection
/// stopped after it, or a [wordJoiner].
final _marks = RegExp('$breakBefore(?=/|\$)|$wordJoiner', multiLine: true);

/// [text] without what [wholeCommands] put in: what it said.
String withoutJoiners(String text) =>
    text.contains(wordJoiner) || text.contains(breakBefore)
    ? text.replaceAll(_marks, '')
    : text;

/// [child], under a [SelectionArea], copied as it stands on the screen: the
/// words of a row a space apart, each row on a line of its own, where the
/// area runs every text on into the next, «…the card#24 · 24-taskREVIEW»
/// (task 363). Without the [wordJoiner]s its texts were drawn with
/// ([wholeCommands]), and a text the room wraps stays one line: what was
/// written.
class CopiedAsWritten extends StatefulWidget {
  const CopiedAsWritten({super.key, required this.child});

  final Widget child;

  @override
  State<CopiedAsWritten> createState() => _CopiedAsWrittenState();
}

class _CopiedAsWrittenState extends State<CopiedAsWritten> {
  final _delegate = _AsWritten();

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _delegate, child: widget.child);
}

/// A text of a selection, or the part of it chosen, and the room the whole
/// text stands in.
typedef _Piece = ({String text, Rect at});

/// The selection's texts by where they stand rather than in the order the
/// area walks them: of two texts of a row set a few points apart it takes
/// the higher for the row above, a value before its label.
class _AsWritten extends StaticSelectionContainerDelegate {
  /// The area over this one learns of the first words a frame after this
  /// one does, and a card opens with no frame to follow: a drag over it
  /// took nothing until something else was drawn.
  @override
  void didChangeSelectables() {
    final had = value.hasContent;
    super.didChangeSelectables();
    if (value.hasContent != had) SchedulerBinding.instance.scheduleFrame();
  }

  @override
  SelectedContent? getSelectedContent() {
    final said = _said(selectables);
    return said.isEmpty ? null : SelectedContent(plainText: said);
  }

  /// What is chosen of [texts], row by row; one text alone as it is.
  String _said(List<Selectable> texts) => _rows([
    for (final text in texts)
      if (_chosenOf(text) case final chosen when chosen.isNotEmpty)
        (
          text: chosen,
          at: MatrixUtils.transformRect(
            getTransformFrom(text),
            text.boundingBoxes.reduce((a, b) => a.expandToInclude(b)),
          ),
        ),
  ]).map(_saidInRow).join('\n');

  /// What is chosen of [text]. A scroll view stands among the texts as one
  /// and runs its own on: they are read here, apart from the ones around
  /// the view, for those out of its sight lie over what stands under it.
  String _chosenOf(Selectable text) => switch (text) {
    State(
      widget: SelectionContainer(
        delegate: final MultiSelectableSelectionContainerDelegate inner,
      ),
    )
        when inner is! StaticSelectionContainerDelegate =>
      _said(inner.selectables),
    _ => withoutJoiners(text.getSelectedContent()?.plainText ?? ''),
  };
}

/// [pieces] by the rows they stand in, from the top, each row from the left.
/// A row is of the texts that stand beside every other in it: a text as
/// high as two rows goes with the first of them.
List<List<_Piece>> _rows(List<_Piece> pieces) {
  var left = [...pieces]..sort((a, b) => a.at.top.compareTo(b.at.top));
  final rows = <List<_Piece>>[];
  while (left.isNotEmpty) {
    final row = <_Piece>[];
    final below = <_Piece>[];
    for (final piece in left) {
      final beside = row.every((other) => _beside(piece.at, other.at));
      (beside ? row : below).add(piece);
    }
    rows.add(row..sort((a, b) => a.at.left.compareTo(b.at.left)));
    left = below;
  }
  return rows;
}

/// Whether [a] and [b] stand in one row: at least half of the shorter of them
/// is level with the other, whatever the sizes of their type.
bool _beside(Rect a, Rect b) =>
    math.min(a.bottom, b.bottom) - math.max(a.top, b.top) >=
    math.min(a.height, b.height) / 2;

/// The words of [row] a space apart, and no second where one of them brings
/// its own.
String _saidInRow(List<_Piece> row) {
  final said = StringBuffer();
  var spaced = true;
  for (final (:text, at: _) in row) {
    if (!spaced && text.trimLeft().length == text.length) said.write(' ');
    said.write(text);
    spaced = text.trimRight().length < text.length;
  }
  return '$said';
}
