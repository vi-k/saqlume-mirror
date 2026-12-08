import 'package:xterm2/xterm.dart';

/// What is typed at the shell's prompt, as the screen shows it: the cells
/// the shell drew after its prompt's end (OSC 133 B) and before the command
/// began (C), from the last prompt to the end of the buffer. Null when the
/// shell is not at its prompt, or never marked one.
///
/// The whole line, wherever the cursor is in it. A line the screen wrapped
/// reads as one; a line of its own, as a command of two lines has, after a
/// newline. Trailing blanks of a line are not the command's: the line editor
/// clears what it took back, and a cleared cell keeps its mark.
String? readShellInput(Terminal terminal) {
  if (terminal.semanticPromptState.content !=
      TerminalSemanticPromptContent.input) {
    return null;
  }
  final lines = terminal.lines;
  final start = terminal.semanticPromptLineBefore(
    terminal.buffer.absoluteCursorY + 1,
  );
  if (start == null) return null;
  final read = <String>[];
  StringBuffer? current;
  for (var y = start; y < lines.length; y++) {
    final line = lines[y];
    final text = StringBuffer();
    var marked = false;
    for (var x = 0; x < line.length; x++) {
      if (line.getSemanticContent(x) != CellAttr.semanticInput) continue;
      if (line.getWidth(x) == 0) continue;
      marked = true;
      final codePoint = line.getCodePoint(x);
      text.writeCharCode(codePoint == 0 ? 0x20 : codePoint);
    }
    if (!marked) continue;
    if (current != null && line.isWrapped) {
      current.write(text);
      continue;
    }
    if (current != null) read.add(current.toString().trimRight());
    current = text;
  }
  if (current != null) read.add(current.toString().trimRight());
  return read.join('\n').trimRight();
}
