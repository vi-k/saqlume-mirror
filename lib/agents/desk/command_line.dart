/// How an agent's command and reason are drawn for the owner: on the
/// window's plaque, on the panel in a corner of the screen, and in the run
/// journal on the settings page — one way everywhere, so what he reads in one
/// place is what he reads in the others.
library;

/// The command as one line: its words with a space between them, each one
/// a shell would split or read otherwise in single quotes, the way
/// `shlex.quote` writes them, and every character the owner could not see
/// made visible by [visibleText]. A space other than the plain one is
/// escaped as well: in a word it reads as a plain space and names another
/// file. Final review N5.
///
/// Only a way to read it: the window starts the command with no shell, so
/// nothing in it is expanded, and a word in quotes is exactly that word.
String commandLine(List<String> argv) => [
  for (final word in argv)
    _plain.hasMatch(word)
        ? word
        : "'${_visible(word, spaces: true).replaceAll("'", r"'\''")}'",
].join(' ');

final _plain = RegExp(r'^[A-Za-z0-9_@%+=:,./-]+$');

/// [text] with nothing in it that draws as nothing, or that rearranges the
/// characters around it.
///
/// A line break or a tab is drawn as its control picture, so a line stays
/// one, and so is DEL. Every format character (Unicode category Cf) — the
/// bidi embeddings, overrides and isolates, the zero-width ones, the soft
/// hyphen, the byte order mark, the tags — and the C1 controls are drawn as
/// an escape such as `\u{202E}`. With them left in, a quoted word could read
/// backwards or hide its middle, and the owner would allow a command other
/// than the one he read: the "Trojan Source" trick. Final review I2. So are
/// the blanks outside Cf that draw as nothing or break the line: the line
/// and paragraph separators, the Hangul fillers and the blank Braille
/// pattern. Final review N5.
///
/// A space that only looks like the plain one stays: in prose it is
/// typography, and the reason and the names are prose.
String visibleText(String text) => _visible(text, spaces: false);

/// A line the shell itself reads, as [commandLine] draws words: nothing hidden
/// in it, the odd spaces told too, for to the shell they part no words. No
/// quotes are added: the line is the shell's as it stands.
String shellLine(String line) => _visible(line, spaces: true);

String _visible(String text, {required bool spaces}) {
  final shown = StringBuffer();
  for (final rune in text.runes) {
    if (rune < 0x20) {
      shown.writeCharCode(0x2400 + rune);
    } else if (rune == 0x7F) {
      shown.writeCharCode(0x2421);
    } else if (_hidden(rune) || _blank(rune) || (spaces && _space(rune))) {
      final hex = rune.toRadixString(16).toUpperCase().padLeft(4, '0');
      shown.write('\\u{$hex}');
    } else {
      shown.writeCharCode(rune);
    }
  }
  return shown.toString();
}

/// Unicode's format characters (general category Cf, as of Unicode 15.1),
/// the C1 controls, and a surrogate left without its pair.
bool _hidden(int rune) =>
    (rune >= 0x80 && rune <= 0x9F) ||
    rune == 0x00AD ||
    (rune >= 0x0600 && rune <= 0x0605) ||
    rune == 0x061C ||
    rune == 0x06DD ||
    rune == 0x070F ||
    (rune >= 0x0890 && rune <= 0x0891) ||
    rune == 0x08E2 ||
    rune == 0x180E ||
    (rune >= 0x200B && rune <= 0x200F) ||
    (rune >= 0x202A && rune <= 0x202E) ||
    (rune >= 0x2060 && rune <= 0x2064) ||
    (rune >= 0x2066 && rune <= 0x206F) ||
    (rune >= 0xD800 && rune <= 0xDFFF) ||
    rune == 0xFEFF ||
    (rune >= 0xFFF9 && rune <= 0xFFFB) ||
    rune == 0x110BD ||
    rune == 0x110CD ||
    (rune >= 0x13430 && rune <= 0x1343F) ||
    (rune >= 0x1BCA0 && rune <= 0x1BCA3) ||
    (rune >= 0x1D173 && rune <= 0x1D17A) ||
    rune == 0xE0001 ||
    (rune >= 0xE0020 && rune <= 0xE007F);

/// The blanks outside Cf: drawn as nothing, or as a line break.
bool _blank(int rune) =>
    rune == 0x115F ||
    rune == 0x1160 ||
    rune == 0x2028 ||
    rune == 0x2029 ||
    rune == 0x2800 ||
    rune == 0x3164 ||
    rune == 0xFFA0;

/// The spaces (general category Zs) other than the plain one.
bool _space(int rune) =>
    rune == 0x00A0 ||
    rune == 0x1680 ||
    (rune >= 0x2000 && rune <= 0x200A) ||
    rune == 0x202F ||
    rune == 0x205F ||
    rune == 0x3000;
