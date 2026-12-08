import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/launch_reader.dart';

/// What `claude --bg` 2.1.302 prints when it has started a job: the job in
/// colour, its name and a dim note after it.
const coloured =
    'backgrounded · \x1b[36mab12cd34\x1b[39m · probe '
    '\x1b[2m(idle — waiting)\x1b[22m\r\n';

/// A reader given [chunks] one by one, the way the pty hands them over.
LaunchReader read(List<String> chunks, {int limit = 65536}) {
  final reader = LaunchReader(limit: limit);
  chunks.forEach(reader.add);
  return reader;
}

void main() {
  group('the job of a launch', () {
    test('is read from a bare line', () {
      expect(
        backgroundedJob('backgrounded · 1a2b3c4d\n  claude attach 1a2b3c4d'),
        '1a2b3c4d',
      );
      expect(
        backgroundedJob('backgrounded · 1a2b3c4d · probe (idle — waiting)'),
        '1a2b3c4d',
      );
    });

    test('is read through the colours around it', () {
      expect(backgroundedJob(coloured), 'ab12cd34');
    });

    /// A terminal that makes links of what it prints wraps the job in OSC 8,
    /// ended by BEL or by ST.
    test('is read inside a link, whichever way the link ends', () {
      expect(
        backgroundedJob(
          'backgrounded · \x1b]8;;https://claude.ai/code/ab12cd34\x07'
          'ab12cd34\x1b]8;;\x07 · probe',
        ),
        'ab12cd34',
      );
      expect(
        backgroundedJob(
          'backgrounded · \x1b]8;;https://claude.ai/code/ab12cd34\x1b\\'
          'ab12cd34\x1b]8;;\x1b\\ · probe',
        ),
        'ab12cd34',
      );
    });

    /// A screen drawn by cursor moves has no spaces between its words.
    test('is read where the spaces are cursor moves', () {
      expect(
        backgroundedJob('backgrounded\x1b[1C·\x1b[1Cab12cd34\x1b[1C·'),
        'ab12cd34',
      );
    });

    test('is nothing when it is nine digits or in capitals', () {
      expect(backgroundedJob('backgrounded · ab12cd345 · probe'), isNull);
      expect(backgroundedJob('backgrounded · AB12CD34 · probe'), isNull);
      expect(backgroundedJob('started ab12cd34'), isNull);
    });
  });

  group('a reader of a launch', () {
    test('finds the job however the output is cut', () {
      for (var cut = 0; cut <= coloured.length; cut++) {
        final reader = read([
          coloured.substring(0, cut),
          coloured.substring(cut),
        ]);
        expect(reader.job, 'ab12cd34', reason: 'cut at $cut');
      }
    });

    test('finds the job when an escape is cut between two pieces', () {
      final reader = read([
        'backgrounded · \x1b]8;;https://claude.ai/',
        'code\x1b',
        '\\\x1b[3',
        '6mab12cd34\x1b[39m · probe',
      ]);

      expect(reader.job, 'ab12cd34');
    });

    /// The output is over when the job is asked for: a job at its very end
    /// is the job, and one that a ninth digit comes after is none.
    test('takes a job at the end until the next piece says otherwise', () {
      final reader = read(['backgrounded · ab12cd34']);
      expect(reader.job, 'ab12cd34');

      reader.add('5 · probe');

      expect(reader.job, isNull);
    });

    test('keeps the first job it found', () {
      final reader = read([
        'backgrounded · ab12cd34\r\n',
        'backgrounded · ffffffff\r\n',
      ]);

      expect(reader.job, 'ab12cd34');
    });

    /// A trust screen redrawn on every resize can run past any limit.
    test('looks for a job past its limit', () {
      expect(
        read([
          'x' * 60,
          'x' * 60,
          'backgrounded · ab12cd34 · probe',
        ], limit: 64).job,
        'ab12cd34',
      );
    });

    test('drops an escape that never ends within its limit', () {
      expect(
        read([
          '\x1b]8;;${'x' * 60}',
          'x' * 10,
          'backgrounded · ab12cd34 · probe',
        ], limit: 64).job,
        'ab12cd34',
      );
    });
  });

  group('the text without escapes', () {
    test('is the text itself when it has none', () {
      const plain = 'Готово: backgrounded · ab12cd34 — idle\n\ttab';

      expect(withoutEscapes(plain), plain);
    });

    test('loses colours, cursor moves, titles and two-byte escapes', () {
      expect(
        withoutEscapes(
          '\x1b[1;36mпапка\x1b[0m\x1b[2K\x1b]0;title\x07 '
          '\x1b=\x1b(Bготово\x1bP+q\x1b\\.',
        ),
        'папка готово.',
      );
    });

    test('loses an escape cut off at its end', () {
      expect(withoutEscapes('done\x1b[3'), 'done');
      expect(withoutEscapes('done\x1b]8;;https://'), 'done');
      expect(withoutEscapes('done\x1b'), 'done');
    });
  });
}
