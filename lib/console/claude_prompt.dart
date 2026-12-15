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

bool _opensWith(Buffer buffer, int y, int codePoint) {
  final line = buffer.lines[y];
  return line.length > 0 && line.getCodePoint(0) == codePoint;
}

/// `─`.
const _rule = 0x2500;

/// `❯` and `!`.
const _marks = [0x276F, 0x21];

final _scrolled = RegExp(r'^─+ ↑ \d+ more ─');
