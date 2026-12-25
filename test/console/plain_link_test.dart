import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_view.dart';
import 'package:xterm2/xterm.dart';

/// What a Command-click on a path in plain text opens, read off the screen
/// of a real terminal: a name codex broke over its lines, as the owner's
/// preview was on 2026-11-05, and what is not one.
void main() {
  const folder = '/work/app';
  const files = {
    '/work/app/.git/wip/2026-11-05-human-motion-preview.html',
    '/work/app/docs',
    '/work/app/docs/handoff.md',
    '/work/app/handoff.md',
    '/work/app/lib/console',
    '/work/app/docs/records',
    '/home/development/my',
    '/work/app',
    '/work/app/deck',
    '/work/app/deck/local',
    '/',
    '/work',
    '/work/app/deck/local/Нужны ли программисты, если есть ИИ.html',
  };
  final links = ConsoleLinks(
    opener: const SystemLinkOpener(),
    home: '/home',
    hostNames: const {},
    note: (_) {},
    exists: files.contains,
    beep: () {},
  );

  /// A terminal [width] wide that was written [lines], each ended with a
  /// real line end as codex ends its own.
  Terminal screen(List<String> lines, {int width = 60}) {
    final terminal = Terminal()..resize(width, 10);
    terminal.write(lines.join('\r\n'));
    return terminal;
  }

  /// The cell of the first [text] in row [y], [into] characters into it.
  CellOffset cellOf(Terminal terminal, int y, String text, {int into = 1}) {
    final row = terminal.buffer.lines[y].getText();
    final x = row.indexOf(text);
    expect(x, isNot(-1), reason: '$text in row $y: $row');
    return CellOffset(x + into, y);
  }

  /// The link without the spaces after it that the pattern keeps at the end
  /// of a line; the address lets them go.
  String? clicked(Terminal terminal, CellOffset cell) =>
      plainLinkText(links, terminal, cell, folder: folder)?.trimRight();

  test('either half of a name codex broke after a hyphen opens it whole', () {
    final terminal = screen([
      '• Собрал пробу (.git/wip/2026-11-05-human-motion-',
      '  preview.html) с замедлением',
    ]);
    const whole = '.git/wip/2026-11-05-human-motion-preview.html';

    expect(clicked(terminal, cellOf(terminal, 0, '.git')), whole);
    expect(clicked(terminal, cellOf(terminal, 0, 'motion-', into: 6)), whole);
    expect(clicked(terminal, cellOf(terminal, 1, 'preview')), whole);
    expect(clicked(terminal, cellOf(terminal, 1, 'html')), whole);
  });

  /// As Claude Code 2.1.358 drew them, 60 columns wide: it breaks an
  /// address at the edge, and says where it leads in its prose only.
  group('an address its program broke at the edge', () {
    const address =
        'https://example.com/reports/2026/december/a-rather-long-name-that-'
        'does-not-fit-the-line?query=one&other=two-three-four#section-nine';

    void opens(Terminal terminal, Map<int, String> clicks, String? whole) {
      for (final MapEntry(key: y, value: text) in clicks.entries) {
        expect(
          clicked(terminal, cellOf(terminal, y, text)),
          whole,
          reason: text,
        );
      }
    }

    test('in a block of code opens whole from each of its lines', () {
      opens(
        screen([
          '  https://example.com/reports/2026/december/a-rather-long-na',
          '  me-that-does-not-fit-the-line?query=one&other=two-three-fo',
          '  ur#section-nine',
          '',
        ]),
        {0: 'example', 1: 'does-not', 2: 'section'},
        address,
      );
    });

    test('in a message, a column short of the edge, opens whole', () {
      final terminal = screen([
        '❯ say the address https://example.com/reports/2026/december ',
        '  /a-rather-long-name-that-does-not-fit-the-line?query=one& ',
        '  other=two-three-four#section-nine now',
      ]);
      opens(terminal, {0: 'example', 1: 'rather', 2: 'section'}, address);
      expect(clicked(terminal, cellOf(terminal, 2, 'now')), isNull);
      expect(clicked(terminal, cellOf(terminal, 0, 'say')), isNull);
    });

    test('in brackets lets go of them', () {
      opens(
        screen([
          'see (https://example.com/reports/a-name-that-is-long/an',
          'd-more-of-it.html), then go on',
        ], width: 55),
        {0: 'example', 1: 'more'},
        'https://example.com/reports/a-name-that-is-long/and-more-of-it.html',
      );
    });

    test('takes no words of the next line', () {
      const whole = 'https://example.com/a-page-of-32';
      // It would have gone to a line of its own unbroken.
      opens(screen(['the page is here: $whole', 'page-2 is next'], width: 50), {
        0: 'example',
      }, whole);
      for (final next in [
        'and then go on',
        'и дальше',
        '',
        r'$ ls',
        'https://example.com/b',
        'http://example.com/b and more',
      ]) {
        opens(screen([whole, next], width: 32), {0: 'example'}, whole);
      }
      // Short of the edge.
      opens(screen([whole, 'b-2.html'], width: 40), {0: 'example'}, whole);
    });

    // The first review of task 487: an address that fills its line exactly
    // looks broken there, and the line under it is read for what it is.
    group('that fills its line', () {
      const whole = 'https://example.com/a-page-of-32';

      test('takes no sentence, no prompt and no other link for its end', () {
        for (final next in [
          'Done',
          'page-2 is next',
          'Готово',
          'готово',
          r'$',
          'user@Mac dir %',
          'file:///work/app/handoff.md',
          'ftp://example.org/x',
        ]) {
          for (final width in [32, 33]) {
            final terminal = screen([whole, next], width: width);
            opens(terminal, {0: 'example'}, whole);
            if (next == 'file:///work/app/handoff.md') {
              opens(terminal, {1: 'handoff'}, next);
            }
          }
        }
      });

      test('takes no file under it', () {
        for (final next in ['docs/handoff.md', 'docs/handoff.md is ready']) {
          opens(screen([whole, next], width: 32), {0: 'example'}, whole);
          opens(screen([whole, next], width: 32), {
            1: 'handoff',
          }, 'docs/handoff.md');
        }
      });

      test('goes on in what no sentence has', () {
        for (final (next, end) in [
          ('ort', 'ort'),
          ('ort.html now', 'ort.html'),
          ('/отчёт.html', '/отчёт.html'),
          ('?q=a now', '?q=a'),
        ]) {
          opens(screen([whole, next], width: 32), {
            0: 'example',
            1: end,
          }, '$whole$end');
        }
      });
    });

    test('takes a last word of letters once it was broken before', () {
      opens(
        screen([
          'https://example.com/downloads/20',
          '26/december/a-rather-long-name/r',
          'eport now',
        ], width: 32),
        {0: 'example', 1: 'rather', 2: 'eport'},
        'https://example.com/downloads/2026/december/a-rather-long-name/report',
      );
    });

    test('with another in it opens whole from each of its lines', () {
      opens(
        screen([
          'https://example.com/aaaaaaaaaaaa',
          '/link?url=https://example.org/ab',
          'cdefghijklmn',
        ], width: 32),
        {0: 'example', 1: 'link', 2: 'defg'},
        'https://example.com/aaaaaaaaaaaa/link?url=https://example.org/ab'
        'cdefghijklmn',
      );
    });

    test('wrapped by the terminal takes no line after it', () {
      const whole = 'https://example.com/a-page-of-32';
      opens(screen([whole, 'b-2.html'], width: 16), {
        0: 'https',
        1: 'page',
      }, whole);
    });
  });

  test('a name the terminal itself wrapped opens as before', () {
    const name = '.git/wip/2026-11-05-human-motion-preview.html';
    final terminal = screen(['см. $name'], width: 20);

    expect(terminal.buffer.lines[1].isWrapped, isTrue);
    expect(clicked(terminal, cellOf(terminal, 1, 'human')), name);
  });

  /// A file named both whole and as a joined name: the line's own link is
  /// taken, as before.
  test("the line's own link comes first when it names something", () {
    final terminal = screen(['see docs/handoff.md', '  handoff.md']);

    expect(clicked(terminal, cellOf(terminal, 0, 'docs')), 'docs/handoff.md');
  });

  /// A listing has a folder over a file, and the two are not one path: the
  /// folder opens alone, and the file is read from the folder by its name.
  test('no name is joined after a slash', () {
    final terminal = screen(['docs/', '  handoff.md']);

    expect(clicked(terminal, cellOf(terminal, 0, 'docs')), 'docs/');
    expect(
      clicked(terminal, cellOf(terminal, 1, 'handoff')),
      'handoff.md',
      reason: 'a bare name, read from the folder, not joined to docs/',
    );
  });

  /// The owner on 2026-11-09: a Command-click on a folder opens it in the
  /// Finder. A folder of the project has no dot, and the pattern did not
  /// take it for a link.
  test('a folder with no dot in its name opens when it is there', () {
    final terminal = screen(['см. lib/console и docs/records/, но не and/or']);

    expect(clicked(terminal, cellOf(terminal, 0, 'console')), 'lib/console');
    expect(clicked(terminal, cellOf(terminal, 0, 'records')), 'docs/records/');
    expect(clicked(terminal, cellOf(terminal, 0, 'and/')), isNull);
  });

  /// A path with no dot takes the words after it on its line.
  test('a path followed by words opens without them', () {
    final terminal = screen(['see ~/development/my here', '/work/app now']);

    expect(
      clicked(terminal, cellOf(terminal, 0, 'development')),
      '~/development/my',
    );
    expect(
      clicked(terminal, cellOf(terminal, 0, 'here')),
      '~/development/my here',
      reason: 'a click on the word after it names nothing: the no',
    );
    expect(clicked(terminal, cellOf(terminal, 1, 'work')), '/work/app');
  });

  test('a joined name that names nothing leaves the half for the no', () {
    final terminal = screen([
      'see .git/wip/2026-11-05-other-',
      '  preview.html',
    ]);

    expect(
      clicked(terminal, cellOf(terminal, 0, '.git')),
      '.git/wip/2026-11-05-other-',
      reason: 'the console beeps at it, as before',
    );
    expect(
      clicked(terminal, cellOf(terminal, 1, 'preview')),
      'preview.html',
      reason: 'alone, a bare name the project is searched for',
    );
  });

  /// The owner on 2026-12-23: a path with spaces and `—` in it, printed by
  /// a command with no colour of its own, did not open.
  test('a path with spaces in it opens whole, wrapped by the terminal too', () {
    const name =
        '/work/app/deck/local/Нужны ли программисты, если есть ИИ.html';
    final terminal = screen(['см. $name, там'], width: 40);

    expect(terminal.buffer.lines[1].isWrapped, isTrue);
    expect(clicked(terminal, cellOf(terminal, 0, 'deck')), name);
    expect(clicked(terminal, cellOf(terminal, 1, 'есть')), name);
  });

  /// The owner on 2026-11-12: `notes.md`, as a conversation wrote it, did
  /// not open, though it lay in its folder. The pattern takes no name
  /// without a slash, and the search in the project passes over a name
  /// that is there. Outside git the folder is the project, and a name that
  /// is not in it is looked for there (2026-11-18).
  test('a bare name of a file in the folder opens it', () {
    final terminal = screen(['Записал в handoff.md, см. notes.md и words']);

    expect(clicked(terminal, cellOf(terminal, 0, 'handoff')), 'handoff.md');
    expect(
      links.target('handoff.md', folder: folder),
      Uri.file('/work/app/handoff.md'),
    );
    expect(
      clicked(terminal, cellOf(terminal, 0, 'notes')),
      'notes.md',
      reason: 'not in the folder, it is looked for under it',
    );
    expect(clicked(terminal, cellOf(terminal, 0, 'words')), isNull);
  });

  test('a blank line between the halves keeps them apart', () {
    final terminal = screen([
      '(.git/wip/2026-11-05-human-motion-',
      '',
      'preview.html)',
    ]);

    expect(
      clicked(terminal, cellOf(terminal, 0, '.git')),
      '.git/wip/2026-11-05-human-motion-',
    );
    expect(
      clicked(terminal, cellOf(terminal, 2, 'preview')),
      'preview.html',
      reason: 'alone, a bare name the project is searched for',
    );
  });

  /// The owner on 2026-11-24: Claude Code wrote
  /// `deck/local/Нужны ли программисты, если есть ИИ.html` in backticks,
  /// which it shows without them in the colour of code, and the console
  /// showed the name whole in its colour but did not open it: the pattern
  /// takes no path with a space before its first dot.
  group('a name in the colour of code', () {
    const name = 'deck/local/Нужны ли программисты, если есть ИИ.html';
    const code = '\x1b[38;2;177;185;249m';
    const plain = '\x1b[0m';

    test('opens whole from any of its words', () {
      final terminal = screen([
        '⏺ Готово: файл $code$name$plain — открой',
      ], width: 80);

      for (final word in ['deck', 'Нужны', 'ли', 'если', 'ИИ', 'html']) {
        expect(
          clicked(terminal, cellOf(terminal, 0, word)),
          name,
          reason: word,
        );
      }
      expect(
        clicked(terminal, cellOf(terminal, 0, 'Готово')),
        isNull,
        reason: 'the plain text around it names nothing',
      );
    });

    test('opens whole when its program broke it over two lines', () {
      final terminal = screen([
        '⏺ Готово: файл ${code}deck/local/Нужны ли$plain',
        '  $codeпрограммисты, если есть ИИ.html$plain — открой',
      ]);

      expect(clicked(terminal, cellOf(terminal, 0, 'Нужны')), name);
      expect(clicked(terminal, cellOf(terminal, 1, 'если')), name);
    });

    test('opens whole when the colour is let go between its words', () {
      final words = name.split(' ').map((word) => '$code$word$plain');
      final terminal = screen([
        '⏺ Готово: файл ${words.join(' ')} — открой',
      ], width: 80);

      expect(clicked(terminal, cellOf(terminal, 0, 'если')), name);
    });

    test('opens whole in plain text too, where the disk has it', () {
      final terminal = screen(['⏺ Готово: файл $name'], width: 80);

      expect(clicked(terminal, cellOf(terminal, 0, 'если')), name);
    });

    test(
      'a coloured line that names nothing leaves its path to the pattern',
      () {
        final terminal = screen(['${code}see docs/handoff.md for more$plain']);

        expect(
          clicked(terminal, cellOf(terminal, 0, 'docs')),
          'docs/handoff.md',
        );
      },
    );
  });
}
