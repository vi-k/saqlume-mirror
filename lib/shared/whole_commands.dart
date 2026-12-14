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

import 'package:flutter/rendering.dart' show SelectedContent;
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

/// [child], under a [SelectionArea], copied without the [wordJoiner]s its
/// texts were drawn with ([wholeCommands]): what was written.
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

/// The selection's words as its texts give them, run on, the joiners out.
class _AsWritten extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    if (content == null) return null;
    return SelectedContent(plainText: withoutJoiners(content.plainText));
  }
}
