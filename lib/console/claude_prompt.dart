import 'package:xterm2/xterm.dart';

/// Whether [terminal] shows Claude Code's input line, where a paste goes
/// into it and Enter sends: a solid rule with the line's mark right under
/// it in the first column, `❯`, or `!` in shell mode. A draft taller than
/// its room has its first line scrolled off, and its rule says so: `─── ↑ 6
/// more ───`. The list of conversations has such a line too, for the task
/// of a new one.
///
/// Claude Code's menus and questions — a limit reached, another account, a
/// tool's permission, the agent's own question, `/model` — have none: all
/// they say is indented. Bracketed paste stays on in every one of them and
/// tells nothing. A paste is lost there, or becomes the answer, and Enter
/// takes the way lit: in a question about the account it was «exit», three
/// times over (the owner's task 346; the screens are of 2.1.347).
///
/// Asked as each frame is drawn: the rules are found by their first cell.
bool showsClaudePrompt(Terminal terminal) {
  final buffer = terminal.buffer;
  final first = (buffer.height - terminal.viewHeight).clamp(0, buffer.height);
  for (var y = buffer.height - 1; y >= first; y--) {
    if (!_opensWith(buffer, y, _rule)) continue;
    if (y + 1 < buffer.height &&
        _marks.any((m) => _opensWith(buffer, y + 1, m))) {
      return true;
    }
    if (_scrolled.hasMatch(buffer.lines[y].getText())) return true;
  }
  return false;
}

/// Whether [terminal] shows Claude Code's input line with no words in it:
/// its rule, `❯` with nothing after it but a faint hint of Claude Code's
/// own, the rule under it at once, and the cursor in the line's first
/// column. A `!` line is no empty one: what goes there runs as a command.
/// In a doubt, false: a line taken for empty is typed into (task 473;
/// measured on 2.1.358).
bool showsEmptyClaudePrompt(Terminal terminal) {
  final buffer = terminal.buffer;
  final first = (buffer.height - terminal.viewHeight).clamp(0, buffer.height);
  for (var y = buffer.height - 3; y >= first; y--) {
    if (!_opensWith(buffer, y, _rule) ||
        !_opensWith(buffer, y + 1, _marks[0])) {
      continue;
    }
    return _opensWith(buffer, y + 2, _rule) &&
        buffer.absoluteCursorY == y + 1 &&
        buffer.cursorX == _wordsAt &&
        _holdsNoWords(buffer.lines[y + 1]);
  }
  return false;
}

/// Whether [line] holds nothing past its mark but blanks and a faint hint.
/// Claude Code lights a hint's first letter as its cursor, not faint: the
/// faint one after it says it is a hint's.
bool _holdsNoWords(BufferLine line) {
  bool blank(int x) => const {0, 0x20, 0xA0}.contains(line.getCodePoint(x));
  bool faint(int x) => line.getAttributes(x) & CellAttr.faint != 0;
  for (var x = 1; x < line.length; x++) {
    if (blank(x) || faint(x)) continue;
    final lit = line.getAttributes(x) & CellAttr.inverse != 0;
    if (x == _wordsAt &&
        lit &&
        x + 1 < line.length &&
        !blank(x + 1) &&
        faint(x + 1)) {
      continue;
    }
    return false;
  }
  return true;
}

/// The column the line's words start in, after its mark and a blank.
const _wordsAt = 2;

bool _opensWith(Buffer buffer, int y, int codePoint) {
  final line = buffer.lines[y];
  return line.length > 0 && line.getCodePoint(0) == codePoint;
}

/// `─`.
const _rule = 0x2500;

/// `❯` and `!`.
const _marks = [0x276F, 0x21];

final _scrolled = RegExp(r'^─+ ↑ \d+ more ─');
