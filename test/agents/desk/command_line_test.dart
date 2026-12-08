import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/command_line.dart';

void main() {
  // Final review I2: what the owner allows must be what he reads.
  group('visibleText', () {
    test('a Trojan Source argv shows every bidi and invisible character', () {
      // Reads as `rm -rf build # safe` with the override applied, while the
      // words run something else.
      const argv = [
        'sh',
        '-c',
        'echo ok \u202E\u2066 ;rm -rf ~ \u2069\u202C# safe',
      ];

      final line = commandLine(argv);

      expect(
        line,
        r"sh -c 'echo ok \u{202E}\u{2066} ;rm -rf ~ \u{2069}\u{202C}# safe'",
      );
      for (final rune in line.runes) {
        expect(_isFormat(rune), isFalse, reason: 'U+${rune.toRadixString(16)}');
      }
    });

    test('every listed format character is escaped, the plain text kept', () {
      const hidden = [
        0x00AD, 0x061C, 0x180E, //
        0x200B, 0x200C, 0x200D, 0x200E, 0x200F,
        0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
        0x2060, 0x2061, 0x2062, 0x2063, 0x2064,
        0x2066, 0x2067, 0x2068, 0x2069,
        0xFEFF, 0xE0001, 0xE0041,
      ];
      for (final code in hidden) {
        final hex = code.toRadixString(16).toUpperCase().padLeft(4, '0');
        final escape = '\\u{$hex}';
        expect(
          visibleText('a${String.fromCharCode(code)}b'),
          'a${escape}b',
          reason: 'U+${code.toRadixString(16)}',
        );
      }
      expect(
        visibleText('Серия замеров: ok — «да»'),
        'Серия замеров: ok — «да»',
      );
      expect(visibleText('emoji 🙂 stays'), 'emoji 🙂 stays');
    });

    test('a word made only of an invisible character is quoted, not bare', () {
      expect(commandLine(const ['echo', '\u200B']), r"echo '\u{200B}'");
    });

    // An empty argument is a word too: without its quotes the owner would
    // read a command one word short.
    test('an empty word is written as a pair of quotes', () {
      expect(
        commandLine(const ['git', 'commit', '-m', '']),
        "git commit -m ''",
      );
    });

    // Final review N5: a blank outside Cf hides as well as one inside.
    test('a blank that draws nothing or breaks the line is escaped', () {
      const blanks = [0x115F, 0x1160, 0x2028, 0x2029, 0x2800, 0x3164, 0xFFA0];
      for (final code in blanks) {
        final hex = code.toRadixString(16).toUpperCase().padLeft(4, '0');
        expect(
          visibleText('a${String.fromCharCode(code)}b'),
          'a\\u{$hex}b',
          reason: 'U+$hex',
        );
      }
    });

    test('a space that only looks like one is escaped in a command, and '
        'kept in prose', () {
      const spaces = [0x00A0, 0x1680, 0x2000, 0x2003, 0x200A, 0x202F, 0x3000];
      for (final code in spaces) {
        final hex = code.toRadixString(16).toUpperCase().padLeft(4, '0');
        final space = String.fromCharCode(code);
        expect(
          commandLine(['rm', 'a${space}b']),
          "rm 'a\\u{$hex}b'",
          reason: 'U+$hex',
        );
        expect(visibleText('в${space}5 мин'), 'в${space}5 мин');
      }
    });

    test('control characters keep their pictures', () {
      expect(visibleText('a\nb\tc\x7F'), 'a␊b␉c␡');
    });
  });
}

/// The format characters the escape must leave none of.
bool _isFormat(int rune) =>
    rune == 0x00AD ||
    rune == 0x061C ||
    rune == 0x180E ||
    (rune >= 0x200B && rune <= 0x200F) ||
    (rune >= 0x202A && rune <= 0x202E) ||
    (rune >= 0x2060 && rune <= 0x2064) ||
    (rune >= 0x2066 && rune <= 0x206F) ||
    rune == 0xFEFF;
