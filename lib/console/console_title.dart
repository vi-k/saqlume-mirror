/// The conversation name in Claude Code's OSC title, spinner stripped.
///
/// Claude Code puts a spinner in front of the name while it works — `✳`, a
/// Braille dot — and moves it every frame. The name is what follows from the
/// first letter or digit on, as `ConsoleTitle.name(of:)` took it; null when
/// there is none.
String? consoleTitleName(String title) {
  final start = _letterOrDigit.firstMatch(title)?.start;
  if (start == null) return null;
  return title.substring(start);
}

final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);
