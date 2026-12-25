/// What a terminal sends that is no word of the owner's to a prompt, told
/// from their keys: its own answers and pointer reports.
library;

/// The terminal's own answers and pointer reports, as a whole: mouse in
/// SGR, X10 and urxvt, focus, the cursor's place, the status, the window's
/// size and modes, device attributes, OSC and DCS answers. None is the
/// owner's word to the prompt. Shift+F3 is sent as the cursor's place
/// is: taken for it, and it edits nothing in Claude Code's prompt.
bool isTerminalReport(String data) => _reports.hasMatch(data);

final _reports = RegExp(
  r'^(?:\x1b\[<[\d;]*[Mm]|\x1b\[M[\s\S]{3}|\x1b\[\d+;\d+;\d+M'
  r'|\x1b\[[IO]|\x1b\[\d+;\d+R|\x1b\[\d+n|\x1b\[\d+(?:;\d+)*t'
  r'|\x1b\[[?>=]?[\d;]*\$y|\x1b\[[?>=][\d;]*[a-zA-Z]'
  r'|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1bP[^\x1b]*\x1b\\)+$',
);

/// Whether [data] is the pointer's reports alone: presses, releases, moves,
/// the wheel.
bool isPointerReport(String data) => _pointer.hasMatch(data);

final _pointer = RegExp(
  r'^(?:\x1b\[<[\d;]*[Mm]|\x1b\[M[\s\S]{3}|\x1b\[\d+;\d+;\d+M)+$',
);

/// Whether [reports] hold a press of a pointer's button: SGR or X10,
/// not a release, a move or the wheel.
bool holdsPointerPress(String reports) {
  bool press(int button) => button & 96 == 0 && button & 3 != 3;
  for (final sgr in _sgrPress.allMatches(reports)) {
    if (press(int.parse(sgr[1]!))) return true;
  }
  for (final x10 in _x10Press.allMatches(reports)) {
    if (press(x10[1]!.codeUnitAt(0) - 32)) return true;
  }
  return false;
}

final _sgrPress = RegExp(r'\x1b\[<(\d+);\d+;\d+M');
final _x10Press = RegExp(r'\x1b\[M([\s\S])[\s\S]{2}');

/// Whether [data] is Ctrl+C: the byte 0x03, or `CSI 99;5u` under kitty's
/// keyboard protocol, which disambiguates it, with the event's type or
/// alternate keys.
bool isCtrlC(String data) => data == '\x03' || _kittyCtrlC.hasMatch(data);

final _kittyCtrlC = RegExp(r'^\x1b\[99(?::[\d:]*)?;5(?::1)?u$');

/// Whether [data] is keys that only take words away from a prompt's line:
/// Backspace, Delete, Option with either, Option-D, Ctrl-H, Ctrl-W, Ctrl-U
/// and Ctrl-K, plain or under kitty's keyboard protocol.
bool onlyErases(String data) => _erasing.hasMatch(data);

final _erasing = RegExp(
  r'^(?:\x1b?[\x7f\x08]|[\x15\x17\x0b]|\x1bd|\x1b\[3(?:;\d+(?::[12])?)?~'
  r'|\x1b\[(?:127|8)(?:;\d+(?::[12])?)?u'
  r'|\x1b\[(?:104|107|117|119)(?::[\d:]*)?;5(?::[12])?u)+$',
);
