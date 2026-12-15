/// Reads the presses of buttons out of a source of the window's, for the
/// guard of the journal of the owner's actions (task 356).
library;

/// The presses in [source] that neither write the owner's action down
/// (`acted`, `actedOn`, `act(`) nor give their button an `Act` to write, each
/// as `Widget.handler: what it does`, in the order of the file. A press that
/// only closes a dialog is none of them: `showAppDialog` writes the answer.
List<String> silentPresses(String source) {
  final text = _withoutComments(source);
  final found = <String>[];
  for (final match in _handler.allMatches(text)) {
    final open = _opening(text, match.start);
    if (open == null) continue;
    final widget = _name.firstMatch(text.substring(0, open))?.group(0);
    // A list, a group, a declaration or a call is no button.
    if (widget == null || !_button.hasMatch(widget)) continue;
    // What is typed or selected is no action.
    if (_typed.contains(widget)) continue;
    final does = text
        .substring(match.end, _end(text, match.end, comma: true))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (does == 'null' || _writes.hasMatch(does)) continue;
    if (does.contains('Navigator.of(context).pop')) continue;
    final call = text.substring(open, _end(text, open + 1, comma: false));
    if (RegExp(r'\bact: (?!null\b)').hasMatch(call)) continue;
    final short = does.length > 70 ? '${does.substring(0, 70)}…' : does;
    found.add('$widget.${match.group(1)}: $short');
  }
  return found;
}

final _handler = RegExp(
  r'\b(onPressed|onTap|onTapUp|onSelected|onSelectionChanged|onChanged): ',
);

/// A name of a widget, or of a constructor of one, before its `(`.
final _name = RegExp(r'[A-Za-z_][A-Za-z0-9_.]*$');
final _button = RegExp('^_?[A-Z]');
const _typed = {'TextField', 'SearchField', 'SelectionArea'};
final _writes = RegExp(r'\b(acted|actedOn|act)(<\w+>)?\(|actionLog\.acted');

/// [source] with its comments and the words of its strings gone, every other
/// character in its place: a bracket in either is no bracket of the code.
String _withoutComments(String source) => source.replaceAllMapped(
  RegExp(
    r"//[^\n]*|'(?:[^'\\\n]|\\.)*'"
    r'|"(?:[^"\\\n]|\\.)*"',
  ),
  (match) => match[0]!.startsWith('/')
      ? ' ' * match[0]!.length
      : "'${'_' * (match[0]!.length - 2)}'",
);

/// The bracket the argument at [at] stands in, when it is a call's.
int? _opening(String text, int at) {
  var depth = 0;
  for (var index = at - 1; index >= 0; index--) {
    switch (text[index]) {
      case ')' || ']' || '}':
        depth++;
      case '(' || '[' || '{':
        if (depth == 0) return text[index] == '(' ? index : null;
        depth--;
    }
  }
  return null;
}

/// The bracket that closes the one [start] stands in, or with [comma] the
/// comma before it.
int _end(String text, int start, {required bool comma}) {
  var depth = 0;
  for (var index = start; index < text.length; index++) {
    switch (text[index]) {
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        if (depth == 0) return index;
        depth--;
      case ',' when comma && depth == 0:
        return index;
    }
  }
  return text.length;
}
