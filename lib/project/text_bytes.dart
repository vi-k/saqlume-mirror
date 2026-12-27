import 'dart:convert';

/// A text file as it lay on the disk.
final class TextBytes {
  const TextBytes({required this.bom, required this.crlf, required this.text});

  /// Whether the file began with a UTF-8 byte order mark.
  final bool bom;

  /// Whether every line break of the file was `\r\n`. A file with mixed
  /// breaks is not `crlf`; its text keeps the `\r` it had.
  final bool crlf;

  /// The text with the mark removed. In a `crlf` file the line ends are `\n`.
  final String text;
}

/// Reads [bytes] as a text file, or returns null if they are not UTF-8.
TextBytes? readTextBytes(List<int> bytes) {
  final String decoded;
  try {
    decoded = utf8.decode(bytes);
  } on FormatException {
    return null;
  }
  // `utf8.decode` drops a leading mark by itself, so it is read off the bytes.
  final bom =
      bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF;
  final breaks = '\n'.allMatches(decoded).length;
  final crlf = breaks > 0 && '\r\n'.allMatches(decoded).length == breaks;
  return TextBytes(
    bom: bom,
    crlf: crlf,
    text: crlf ? decoded.replaceAll('\r\n', '\n') : decoded,
  );
}
