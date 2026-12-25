import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/markdown/md_layout.dart';
import 'package:saqlume/markdown/md_text.dart';

void main() {
  // A text file's lines are counted from their text (mdTextLineCount), not
  // from the lines built to draw them: the two must agree, or a line is
  // drawn twice or lost.
  test('a text file\'s lines are counted as many as are drawn', () {
    final random = Random(7);
    final pieces = [
      'word',
      ' ',
      '  ',
      '\t',
      'a',
      '世界',
      '😀',
      '\u{1F469}\u{200D}\u{1F4BB}',
      '👍🏽',
      '\u{1F1F0}\u{1F1FF}',
      'x' * 30,
      '\r',
      'é',
      'longerword',
      '-',
      '{"k":"v"}',
      '\x01',
      '   x',
    ];
    // A log's lines are ASCII and counted on their own path: half of these.
    final ascii = [
      for (final piece in pieces)
        if (piece.codeUnits.every((unit) => unit < 0x80)) piece,
    ];
    final lines = [
      for (var i = 0; i < 600; i++)
        [
          for (var j = random.nextInt(i.isEven ? 24 : 60); j > 0; j--)
            if (i.isEven)
              pieces[random.nextInt(pieces.length)]
            else
              ascii[random.nextInt(ascii.length)],
        ].join(),
    ];
    final doc = MdDoc.plain('${lines.join('\n')}\n');
    for (final columns in [1, 5, 13, 40, 80]) {
      final layout = MdLayout(doc, look: MdLook.source, columns: columns);
      final drawn = List.generate(doc.sourceLines.length, (_) => <int>{});
      final counts = List.filled(doc.sourceLines.length, 0);
      var node = -1;
      for (var i = 0; i < layout.lineCount; i++) {
        final line = layout.line(i);
        expect(line.node, greaterThanOrEqualTo(node), reason: '$columns: $i');
        node = line.node;
        drawn[node].addAll(line.sources);
        counts[node]++;
      }
      for (final (n, text) in doc.sourceLines.indexed) {
        expect(
          mdTextLineCount(text, columns),
          counts[n],
          reason: '$columns columns: ${jsonEncode(text)}',
        );
        for (var u = 0; u < text.length; u++) {
          if (text[u] == ' ' || text[u] == '\t') continue;
          expect(
            drawn[n],
            contains(doc.lineStarts[n] + u),
            reason: '$columns columns, unit $u of ${jsonEncode(text)}',
          );
        }
      }
    }
  });

  MdLayout layout(String text, {int columns = 80}) =>
      MdLayout(MdDoc.parse(text), look: MdLook.text, columns: columns);

  List<MdScreenLine> linesOf(MdLayout layout) => [
    for (var i = 0; i < layout.lineCount; i++) layout.line(i),
  ];

  List<String> drawn(String text, {int columns = 80}) => [
    for (final line in linesOf(layout(text, columns: columns))) line.text,
  ];

  /// The text of [line] between screen columns [from] and [to].
  String between(MdScreenLine line, int from, int to) => [
    for (var unit = 0; unit < line.text.length; unit++)
      if (line.columns[unit] >= from && line.columns[unit] < to)
        line.text[unit],
  ].join();

  // «наверху сделай оступ в одну строку - и в беседе, и в задаче» (the
  // owner, 2026-11-29).
  test('start lines stand blank over the first node, at any width', () {
    final doc = MdDoc.parse('first\n\nsecond');
    final plain = MdLayout(doc, look: MdLook.text, columns: 40);
    final down = MdLayout(doc, look: MdLook.text, columns: 40, startLines: 1);
    expect(down.lineCount, plain.lineCount + 1);
    expect(linesOf(down).map((line) => line.text), [
      '',
      ...linesOf(plain).map((line) => line.text),
    ]);
    expect(down.firstLineOf(0), 1);
    expect(down.topLineOf(0), 0);
    expect(down.lineOfNodeAt(0), 1);
    expect(down.at(20).startLines, 1);
    expect(down.at(20).line(0).text, '');
  });

  test('a place in the text is a line at any width, and gives it back', () {
    final text = [for (var i = 0; i < 200; i++) 'w$i'].join(' ');
    final wide = layout(text, columns: 40);
    final source = wide.sourceAtLine(5);
    expect(text[source], 'w');
    expect(wide.lineNear(source), 5);
    final narrow = wide.at(20);
    final line = narrow.lineNear(source);
    expect(narrow.line(line).sources, contains(source));
    expect(narrow.sourceAtLine(line), lessThanOrEqualTo(source));
  });

  test('a place on a mark or between blocks is the line drawn after it', () {
    const text = 'one\n\n**two**';
    final doc = layout(text);
    expect([for (final line in linesOf(doc)) line.text], ['one', '', 'two']);
    expect(doc.lineNear(text.indexOf('*')), 2);
    expect(doc.lineNear(text.indexOf('\n')), 2);
    expect(doc.sourceAtLine(1), text.indexOf('t'));
    expect(doc.lineNear(text.length), doc.lineCount - 1);
    expect(layout('').lineNear(0), 0);
  });

  test('a heading loses its hashes', () {
    final lines = linesOf(layout('# Заголовок'));
    expect([for (final line in lines) line.text], ['Заголовок']);
    expect(lines.single.inks.toSet(), {
      MdInk.heading | MdInk.bold | MdInk.title,
    });
  });

  test('only a first-level heading is a title, as in the console', () {
    final lines = linesOf(layout('## Раздел'));
    expect(lines.single.inks.toSet(), {MdInk.heading | MdInk.bold});
  });

  test('a paragraph wraps by words at the width', () {
    final lines = linesOf(layout('один два три', columns: 8));
    expect([for (final line in lines) line.text], ['один два', 'три']);
    expect([for (final line in lines) line.continues], [false, true]);
  });

  test('a word longer than the line is cut', () {
    expect(drawn('абвгдеёжз', columns: 4), ['абвг', 'деёж', 'з']);
  });

  test('a hard break starts a line of its own', () {
    final lines = linesOf(layout('a  \nb'));
    expect([for (final line in lines) line.text], ['a', 'b']);
    expect(lines.last.continues, isFalse);
  });

  test('an item hangs its wrap under its text', () {
    expect(drawn('- один два три', columns: 8), ['- один', '  два', '  три']);
    expect(drawn('1. a\n   b\n\n   c'), ['1. a b', '', '   c']);
  });

  test('a task box takes its marker\'s place', () {
    expect(drawn('- [ ] a\n- [x] b'), ['☐ a', '☑ b']);
  });

  test('a quote has its bar on every line', () {
    final lines = linesOf(layout('> один два три', columns: 8));
    expect([for (final line in lines) line.text], ['│ один', '│ два', '│ три']);
    expect(lines.first.inks.first, MdInk.quiet);
    expect(drawn('> > a'), ['│ │ a']);
  });

  test('a fence draws its code without fences', () {
    final lines = linesOf(layout('```\nx  y\n```'));
    expect([for (final line in lines) line.text], ['x  y']);
    expect(lines.single.inks.toSet(), {MdInk.codeBlock});
    expect(drawn('```\nabcdef\n```', columns: 4), ['abcd', 'ef']);
    expect(drawn('```\n\tx\n```'), ['    x']);
  });

  test('a rule spans the width', () {
    expect(drawn('a\n\n---', columns: 5), ['a', '', '─────']);
  });

  test('blank lines between nodes are one', () {
    expect(drawn('a\n\n\n\nb'), ['a', '', 'b']);
    expect(drawn('- a\n- b'), ['- a', '- b']);
    expect(drawn('\n\na'), ['a']);
  });

  test('a table is drawn in frames', () {
    final lines = linesOf(
      layout('| Файл | Строк |\n|---|--:|\n| main.dart | 120 |'),
    );
    expect(
      [for (final line in lines) line.text],
      [
        '┌───────────┬───────┐',
        '│ Файл      │ Строк │',
        '├───────────┼───────┤',
        '│ main.dart │   120 │',
        '└───────────┴───────┘',
      ],
    );
    expect(
      [for (final line in lines) line.table?.edge],
      [
        MdTableEdge.top,
        MdTableEdge.header,
        MdTableEdge.rule,
        MdTableEdge.body,
        MdTableEdge.bottom,
      ],
    );
    expect([for (final line in lines) line.table?.row], [-1, 0, 0, 1, -1]);
    final header = lines[1];
    expect(header.inks[header.text.indexOf('Ф')], MdInk.bold);
    expect(header.inks.first, MdInk.quiet);
    final columns = header.table!.columns;
    expect(between(header, columns[1].textStart, columns[1].textEnd), 'Строк');
  });

  /// What the cells of [column] in the body's rows draw, a string a line.
  List<String> cellsOf(MdLayout doc, int column) => [
    for (final line in linesOf(doc))
      if (line.table?.edge == MdTableEdge.body)
        between(
          line,
          line.table!.columns[column].textStart,
          line.table!.columns[column].textEnd,
        ).trim(),
  ];

  group('a narrow table', () {
    test('wraps inside its cells, its words whole', () {
      final doc = layout(
        '| Файл | Строк |\n|---|--:|\n| один достопримечательность | 120 |',
        columns: 34,
      );
      expect(doc.sideways(0), isFalse);
      expect(linesOf(doc).every((line) => line.width <= 34), isTrue);
      expect(cellsOf(doc, 0), ['один', 'достопримечательность']);
      expect(cellsOf(doc, 1), ['120', '']);
      final body = linesOf(doc)
          .where((line) => line.table?.edge == MdTableEdge.body);
      expect(body.skip(1).every((line) => line.continues), isTrue);
    });

    test('takes from its widest column first, none under its longest word', () {
      final doc = layout(
        '| a | b |\n|---|---|\n'
        '| administration | one two three four five six |',
        columns: 32,
      );
      expect(doc.sideways(0), isFalse);
      expect(cellsOf(doc, 0).first, 'administration');
      expect(cellsOf(doc, 1), ['one two', 'three four', 'five six']);
      expect(linesOf(doc).first.width, 31, reason: 'to its longest line');
    });

    test('cuts a path after its signs before it scrolls sideways', () {
      const text =
          '| Файл | Слово |\n|---|---|\n'
          '| lib/markdown/md_layout.dart | достопримечательность |';
      final doc = layout(text, columns: 40);
      expect(doc.sideways(0), isFalse);
      expect(cellsOf(doc, 0), ['lib/', 'markdown/md_', 'layout.dart']);
      expect(cellsOf(doc, 1).first, 'достопримечательность');
      expect(layout(text, columns: 34).sideways(0), isTrue);
    });

    test('scrolled sideways, keeps short cells on a line and wraps long text '
        'at a third of the view', () {
      final word = 'достопримечательность';
      final doc = layout(
        '| a | b | c | d |\n|---|---|---|---|\n'
        '| $word | $word | по одной | ${'слово за словом ' * 8}|',
        columns: 60,
      );
      expect(doc.sideways(0), isTrue);
      final columns = linesOf(doc).first.table!.columns;
      expect(
        [for (final column in columns) column.textEnd - column.textStart],
        // «слово за словом», of the 20 it may take.
        [word.length, word.length, 8, 15],
      );
      expect(cellsOf(doc, 2).first, 'по одной');
      expect(doc.widthOf(0), linesOf(doc).first.width);
    });

    // «в тестовой таблице последняя колонка шире, чем содержимое» (the
    // owner, 2026-12-23): the third of the view it was given.
    for (final (kind, columns, row) in [
      ('scrolled sideways', 60, '| ${'достопримечательность | ' * 3}'),
      ('that fits', 80, '| ${'one | ' * 3}'),
    ]) {
      test('$kind, has no column wider than its longest line', () {
        for (final long in [
          'длинный текст переносится в своём столбце, а короткие ячейки '
              'стоят в одну строку, и так до самого конца',
          'lib/markdown/md_layout.dart и `packages/xterm2/lib/src/ui.dart` '
              'рядом  с двумя пробелами',
          '中文表格的单元格在汉字之间换行，这里有很长的一段文字用来检查列的宽度是否合适'
              '中文表格的单元格在汉字之间换行，这里有很长的一段文字用来检查列的宽度',
        ]) {
          final doc = layout(
            '| a | b | c | d |\n|---|---|---|---|\n$row$long |',
            columns: columns,
          );
          expect(doc.sideways(0), kind == 'scrolled sideways');
          final last = linesOf(doc).first.table!.columns.last;
          final cells = cellsOf(doc, 3);
          expect(cells.length, greaterThan(1), reason: 'it wraps');
          expect(
            last.textEnd - last.textStart,
            [
              for (final cell in cells)
                cell.runes.fold(
                  0,
                  (sum, rune) => sum + (rune < 0x2E80 ? 1 : 2),
                ),
            ].reduce(max),
            reason: long,
          );
        }
      });
    }

    // The lines are counted in the room a column may take and drawn in the
    // width of the longest: cut elsewhere, they would be more or fewer.
    test('draws as many lines as it counts', () {
      final random = Random(445);
      const pieces = [
        'a',
        'word ',
        ' ',
        'достопримечательность',
        'lib/markdown/',
        'md_layout.dart ',
        '中文表格',
        '，',
        '😀 ',
        '`code  here` ',
        '**bold**',
        '-',
        '<br>',
        'ภาษาไทยไม่มี',
      ];
      String cell() => [
        for (var i = random.nextInt(14); i >= 0; i--)
          pieces[random.nextInt(pieces.length)],
      ].join();
      for (var n = 0; n < 200; n++) {
        String row() => '| ${cell()} | ${cell()} | ${cell()} |';
        final text = '${row()}\n|---|:-:|--:|\n${row()}\n${row()}';
        for (final columns in [12, 30, 60, 100]) {
          final doc = layout(text, columns: columns);
          final lines = linesOf(doc);
          expect(
            [
              for (final (index, line) in lines.indexed)
                if (line.table?.edge == MdTableEdge.bottom) index,
            ],
            [lines.length - 1],
            reason: '$columns: $text',
          );
          expect({for (final line in lines) line.width}, hasLength(1));
        }
      }
    });

    // The column was the word's width, and the word could not be seen whole
    // at any scroll.
    test('never draws a column wider than the view', () {
      final doc = layout(
        '| a | b |\n|---|---|\n| ${'x' * 100} | y |',
        columns: 40,
      );
      expect(doc.sideways(0), isTrue);
      final column = linesOf(doc).first.table!.columns.first;
      expect(column.end - column.start + 1, 40);
      expect(cellsOf(doc, 0).join(), 'x' * 100);
    });
  });

  group('rules between rows', () {
    // «сейчас в Беседе, в md-файле таблицы отличаются от того, что выводит
    // консоль claude. в ней все строки разделены линиями. наш вариант
    // компактнее, консольный вариант читабельней» (the owner's task 91,
    // variant Б chosen 2026-12-14): a rule between the body rows when one
    // of them wraps, none when every row is a line.
    const text =
        '| Задача | Что сделано |\n'
        '|---|---|\n'
        '| #91 | таблица |\n'
        '| #296 | Беседа всегда на диске |\n'
        '| #299 | страница |\n'
        '\n'
        'after';

    test('a table with a wrapped row draws a rule between its body rows', () {
      final doc = layout(text, columns: 24);
      final lines = linesOf(doc);
      final table = lines.where((line) => line.table != null).toList();
      expect(
        [for (final line in table) line.table!.edge],
        [
          MdTableEdge.top,
          MdTableEdge.header,
          MdTableEdge.rule,
          MdTableEdge.body,
          MdTableEdge.rule,
          MdTableEdge.body,
          MdTableEdge.body,
          MdTableEdge.body,
          MdTableEdge.rule,
          MdTableEdge.body,
          MdTableEdge.bottom,
        ],
      );
      // A rule's row is the row over it.
      expect(
        [for (final line in table) line.table!.row],
        [-1, 0, 0, 1, 1, 2, 2, 2, 2, 3, -1],
      );
      final rule = table[4];
      expect(rule.text, table[2].text, reason: "the header's rule's");
      expect(rule.sources.every((source) => source < 0), isTrue);
      expect(rule.inks.every((ink) => ink == MdInk.quiet), isTrue);
      // The lines counted are the lines built: the text after the table
      // stands right under it, a blank line between.
      expect(lines.length, doc.lineCount);
      expect(
        [for (final line in lines.reversed.take(3)) line.text],
        ['after', '', table.last.text],
      );
    });

    test('a table of a line a row draws no rule between its rows', () {
      final lines = linesOf(layout(text));
      final table = lines.where((line) => line.table != null).toList();
      expect(table, hasLength(7));
      expect(
        table.where((line) => line.table!.edge == MdTableEdge.rule),
        hasLength(1),
        reason: "the header's alone",
      );
    });

    test("a wrapped header draws no rule between the body's rows", () {
      final lines = linesOf(
        layout(
          '| Очень длинная шапка колонки | b |\n|---|---|\n'
          '| x | y |\n| z | w |',
          columns: 16,
        ),
      );
      expect(
        lines.where((line) => line.table?.edge == MdTableEdge.header).length,
        greaterThan(1),
        reason: 'the header wraps',
      );
      expect(
        lines.where((line) => line.table?.edge == MdTableEdge.rule),
        hasLength(1),
      );
    });

    test('a table scrolled sideways draws a rule too once a row wraps', () {
      Iterable<MdScreenLine> rules(String cell) {
        final doc = layout(
          '| a | b | c |\n|---|---|---|\n| $cell | x | y |\n| z | w | v |',
          columns: 10,
        );
        expect(doc.sideways(0), isTrue);
        return linesOf(doc)
            .where((line) => line.table?.edge == MdTableEdge.rule);
      }

      expect(rules('long'), hasLength(1));
      expect(rules('long long'), hasLength(2));
    });
  });

  test('a table too wide for its columns scrolls sideways', () {
    final doc = layout('| a | b | c |\n|---|---|---|', columns: 10);
    expect(doc.sideways(0), isTrue);
    expect(linesOf(doc).first.text, '┌─────┬─────┬─────┐');
  });

  test('wide characters keep the frames in line', () {
    final lines = linesOf(
      layout('| 中文 | 😀 | ёж |\n|---|---|---|\n| a | b | c |'),
    );
    final widths = {for (final line in lines) line.width};
    expect(widths, hasLength(1));
    List<int> bars(MdScreenLine line) => [
      for (var unit = 0; unit < line.text.length; unit++)
        if ('│┌┬┐├┼┤└┴┘'.contains(line.text[unit])) line.columns[unit],
    ];
    expect({for (final line in lines) bars(line).join(',')}, hasLength(1));
  });

  test('a mark of no width stands with its letter', () {
    final line = layout('ёж 😀x').line(0);
    expect(line.columns, [0, 0, 1, 2, 3, 3, 5]);
    expect(line.width, 6);
  });

  // Task 502: the parts were drawn side by side, and a line could end
  // between them.
  test('an emoji of joined parts is one character two cells wide', () {
    const coder = '\u{1F469}\u{200D}\u{1F4BB}';
    final line = layout('a${coder}b').line(0);
    expect(line.columns, [0, 1, 1, 1, 1, 1, 3]);
    expect(line.width, 4);
    expect(
      [
        for (final line in linesOf(layout('ab$coder$coder', columns: 5)))
          line.text,
      ],
      ['ab$coder', coder],
    );
  });

  test('a cut answer draws what it has', () {
    expect(drawn('```\nx\n…'), ['x', '…']);
    expect(drawn('| a |\n|---|\n| b…').join('\n'), contains('b…'));
  });

  test('each cell knows its source', () {
    final doc = layout('**b**');
    expect(doc.placeOf(2), (line: 0, unit: 0));
    expect(doc.placeOf(0), isNull);
    expect(doc.sourceNear(0, 0), 2);
    final item = layout('- a\n- b');
    expect(item.line(1).sources, [4, -1, 6]);
    expect(item.sourceNear(1, 1), 4);
  });

  test('a table cell knows its source', () {
    const text = '| a | b |\n|---|---|\n| c | d |';
    final doc = layout(text);
    final place = doc.placeOf(text.indexOf('d'))!;
    expect(doc.line(place.line).text[place.unit], 'd');
    expect(place.line, 3);
  });

  test('a new width recounts lines only', () {
    final wide = layout('один два три');
    final narrow = wide.at(4);
    expect(identical(narrow.doc, wide.doc), isTrue);
    expect(wide.lineCount, 1);
    expect(narrow.lineCount, 3);
    expect(narrow.columns, 4);
  });

  test('firstLineOf skips the blank line before a node', () {
    final doc = layout('a\n\n# b');
    expect(doc.firstLineOf(1), 2);
    expect(doc.line(1).text, '');
  });

  group('the source look', () {
    MdLayout source(String text, {int columns = 80}) =>
        MdLayout(MdDoc.parse(text), look: MdLook.source, columns: columns);

    List<String> shown(MdLayout layout) => [
      for (final line in linesOf(layout)) line.text,
    ];

    test('the source view draws every mark', () {
      final line = source('# A **b**').line(0);
      expect(shown(source('# A **b**')), ['# A **b**']);
      expect(line.inks[0] & MdInk.heading, MdInk.heading);
      expect(line.inks[4] & MdInk.quiet, MdInk.quiet, reason: '*');
      expect(line.inks[6] & MdInk.quiet, 0, reason: 'b');
      expect(line.inks[6] & MdInk.bold, MdInk.bold);
      expect(line.inks[6] & MdInk.title, MdInk.title);
      expect(source('## A').line(0).inks[3] & MdInk.title, 0);
      expect(shown(source('a\n\n\n\nb')), ['a', '', '', '', 'b']);
      expect(shown(source('a\n\n[x]: y')), ['a', '', '[x]: y']);
      expect(shown(source('\n\na')), ['', '', 'a']);
    });

    test('a source table is aligned and never wraps', () {
      const text = '| a | bb |\n|---|:-:|\n| ccc | d |';
      final table = readMarkdown(text).single as MdTable;
      final wide = source(text);
      expect(
        shown(wide),
        mdTableText(table.header, table.rows, table.aligns).split('\n'),
      );
      expect(wide.sideways(0), isFalse);
      expect(wide.line(0).table?.edge, MdTableEdge.header);
      expect(wide.line(2).table?.row, 1);
      final narrow = source(text, columns: 8);
      expect(narrow.lineCount, 3);
      expect(narrow.sideways(0), isTrue);
      final place = wide.placeOf(text.indexOf('d'))!;
      expect(wide.line(place.line).text[place.unit], 'd');
    });

    test('source code never wraps', () {
      final long = 'x' * 30;
      final layout = source('```\n$long\n```', columns: 10);
      expect(shown(layout), ['```', long, '```']);
      expect(layout.sideways(0), isTrue);
      expect(layout.line(1).inks.toSet(), {MdInk.codeBlock});
    });

    test('plain text is drawn as written, in plain ink', () {
      const text = '# a **b**\n```\n| c | d |\n|---|---|';
      final layout = MdLayout(
        MdDoc.plain(text),
        look: MdLook.source,
        columns: 80,
      );
      expect(shown(layout), text.split('\n'));
      for (var line = 0; line < layout.lineCount; line++) {
        expect(layout.line(line).inks.toSet(), {0}, reason: '$line');
      }
      final wrapped = MdLayout(
        MdDoc.plain('один два три'),
        look: MdLook.source,
        columns: 8,
      );
      expect(shown(wrapped), ['один два', 'три']);
      final place = layout.placeOf(text.indexOf('d'))!;
      expect(layout.line(place.line).text[place.unit], 'd');
    });

    test('a long text line wraps', () {
      final lines = linesOf(source('один два три', columns: 8));
      expect([for (final line in lines) line.text], ['один два', 'три']);
      expect([for (final line in lines) line.continues], [false, true]);
    });

    test('every character is its own source', () {
      const text = '- a **b** [c](d) `e`';
      final layout = source(text);
      for (var i = 0; i < text.length; i++) {
        expect(layout.placeOf(i), (line: 0, unit: i), reason: '$i');
      }
      const reference = 'a\n\n[x]: y';
      expect(source(reference).placeOf(reference.indexOf('y')), (
        line: 2,
        unit: 5,
      ));
    });
  });

  test('cell ranges match the cells', () {
    for (final line in [
      '| a | b |',
      '  |x|  y  |',
      r'| a \| b | `c|d` |',
      'a | b',
      '| b…',
      '| a ||',
    ]) {
      expect(
        [
          for (final range in mdCellRanges(line))
            line.substring(range.start, range.end),
        ],
        mdCells(line),
        reason: line,
      );
    }
  });

  /// A conversation's entries, each in a frame of its own (the owner's word
  /// of 2026-11-12): its mark in the first column, its lines two columns in,
  /// its time on the right of its first line, which with the line after it
  /// stops before the time; a prompt's lines, blank ones too, on its ground,
  /// and a plain line between two entries.
  group('frames', () {
    MdLayout framed(String text, List<MdFrame> frames, {int columns = 20}) =>
        MdLayout(
          MdDoc.parse(text, frames: frames),
          look: MdLook.text,
          columns: columns,
        );

    List<String> texts(MdLayout layout) => [
      for (final line in linesOf(layout)) line.text.trimRight(),
    ];

    test('a frame draws its mark, its lead, its time and its ground', () {
      const prompt = 'почини\n\nпанель';
      final drawn = framed('$prompt\n\nПочинил.', const [
        MdFrame(start: 0, mark: '❯', ground: MdGround.said, aside: '10:00'),
        MdFrame(start: prompt.length + 2, mark: '⏺', aside: '10:01'),
      ]);
      expect(texts(drawn), [
        '${'❯ почини'.padRight(15)}10:00',
        '',
        '  панель',
        '',
        '${'⏺ Починил.'.padRight(15)}10:01',
      ]);
      expect(
        [for (final line in linesOf(drawn)) line.ground],
        [
          MdGround.said,
          MdGround.said,
          MdGround.said,
          MdGround.none,
          MdGround.none,
        ],
      );
      final first = drawn.line(0);
      expect(first.sources[0], -1, reason: "the mark is the view's");
      expect(first.sources[first.text.indexOf('1')], -1);
    });

    test('the first two lines stop before the time, the rest do not', () {
      expect(
        texts(
          framed('aaaa bbbb cccc dddd eeee ffff gggg', const [
            MdFrame(start: 0, mark: '⏺', aside: '10:00'),
          ]),
        ),
        [
          '${'⏺ aaaa bbbb'.padRight(15)}10:00',
          '  cccc dddd',
          '  eeee ffff gggg',
        ],
      );
    });

    // Room for what stands over the page in a frame's first lines, as
    // a tracker entry's pictures: its words come under it.
    test(
      "a frame's room stands before its words, its mark and aside on it",
      () {
        final drawn = framed('hi\n\nok', const [
          MdFrame(
            start: 0,
            mark: '❯',
            aside: '10:00',
            room: 3,
            ground: MdGround.said,
          ),
          MdFrame(start: 4, mark: '⏺'),
        ]);
        expect(texts(drawn), [
          '${'❯'.padRight(15)}10:00',
          '',
          '',
          '  hi',
          '',
          '⏺ ok',
        ]);
        expect(
          [for (final line in linesOf(drawn)) line.ground],
          [
            MdGround.said,
            MdGround.said,
            MdGround.said,
            MdGround.said,
            MdGround.none,
            MdGround.none,
          ],
        );
        expect(drawn.line(1).sources, isEmpty);
        expect(drawn.line(1).node, 0);
      },
    );

    test("a frame's room of one keeps the aside off one line of words", () {
      expect(
        texts(
          framed('aaaa bbbb cccc dddd eeee ffff gggg', const [
            MdFrame(start: 0, mark: '⏺', aside: '10:00', room: 1),
          ]),
        ),
        [
          '${'⏺'.padRight(15)}10:00',
          '  aaaa bbbb',
          '  cccc dddd eeee',
          '  ffff gggg',
        ],
      );
    });

    test("a frame's room counted from the end is the same as all at once", () {
      final text = [for (var i = 0; i < 30; i++) 'w$i'].join('\n\n');
      final frames = <MdFrame>[];
      var at = 0;
      for (var i = 0; i < 30; i++) {
        frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00', room: i % 3));
        at += 'w$i'.length + 2;
      }
      final doc = MdDoc.parse(text, frames: frames);
      final all = MdLayout(doc, look: MdLook.text, columns: 20);
      final some = MdLayout(doc, look: MdLook.text, columns: 20, atLeast: 5);
      while (!some.complete) {
        some.countMore(const Duration(seconds: 1));
      }
      expect(some.lineCount, all.lineCount);
      expect(
        [for (var i = 0; i < some.lineCount; i++) some.line(i).text],
        [for (var i = 0; i < all.lineCount; i++) all.line(i).text],
      );
    });

    test('two entries of one kind have a plain line between them', () {
      final drawn = framed('раз\n\nдва', const [
        MdFrame(start: 0, mark: '❯', ground: MdGround.said),
        MdFrame(start: 5, mark: '❯', ground: MdGround.said),
      ]);
      expect(texts(drawn), ['❯ раз', '', '❯ два']);
      expect(
        [for (final line in linesOf(drawn)) line.ground],
        [MdGround.said, MdGround.none, MdGround.said],
      );
    });

    test('a frame without a mark leads its lines alike, in its ink', () {
      final drawn = framed('**Задача:** чиню', const [
        MdFrame(start: 0, ink: MdInk.accent, aside: '10:00'),
      ], columns: 30);
      final line = drawn.line(0);
      expect(texts(drawn), ['${'  Задача: чиню'.padRight(25)}10:00']);
      final word = line.text.indexOf('ч');
      expect(line.inks[word] & MdInk.accent, MdInk.accent);
      final label = line.text.indexOf('З');
      expect(line.inks[label] & MdInk.bold, MdInk.bold);
      expect(line.inks[label] & MdInk.accent, MdInk.accent);
    });

    // «время и имя тоже жёлтым» (the owner, 2026-12-10, task 252): the
    // aside of another session's entry is quiet in its yellow; another
    // frame's aside keeps its own.
    test("another session's aside wears its yellow, quiet", () {
      final drawn = framed('чиню\n\nдело', const [
        MdFrame(
          start: 0,
          mark: '▪',
          ink: MdInk.otherSession,
          aside: 'b · 10:00',
        ),
        MdFrame(start: 6, mark: '⏺', ink: MdInk.accent, aside: '10:01'),
      ], columns: 30);
      final theirs = drawn.line(0);
      final name = theirs.text.indexOf('b ·');
      expect(theirs.inks[name], MdInk.quiet | MdInk.otherSession);
      final word = theirs.text.indexOf('ч');
      expect(theirs.inks[word] & MdInk.otherSession, MdInk.otherSession);
      final ours = drawn.line(2);
      expect(ours.inks[ours.text.indexOf('10:01')], MdInk.quiet | MdInk.accent);
    });

    test("a frame's mark wears its ink", () {
      final drawn = framed('чиню', const [
        MdFrame(start: 0, mark: '◆', ink: MdInk.accent | MdInk.bold),
      ]);
      expect(texts(drawn), ['◆ чиню']);
      expect(drawn.line(0).inks[0], MdInk.accent | MdInk.bold);
    });

    // «знак вопроса от пикера в Беседе сделать тоже бирюзовым», «и сделай
    // знак вопроса жирным» (the owner's task 120, 2026-12-05).
    test("a frame's mark wears its mark's ink over its own, its words not", () {
      final drawn = framed('чиню', const [
        MdFrame(
          start: 0,
          mark: '?',
          ink: MdInk.accent,
          markInk: MdInk.question | MdInk.bold,
        ),
      ]);
      expect(texts(drawn), ['? чиню']);
      expect(drawn.line(0).inks[0], MdInk.accent | MdInk.question | MdInk.bold);
      final word = drawn.line(0).text.indexOf('ч');
      expect(drawn.line(0).inks[word], MdInk.accent);
    });

    test('a table in a frame stands two columns in', () {
      final drawn = framed('| a | b |\n|---|---|\n| 1 | 2 |', const [
        MdFrame(start: 0, mark: '⏺'),
      ]);
      expect(drawn.line(0).text, startsWith('⏺ ┌'));
      expect(drawn.line(1).text, startsWith('  │'));
      expect(drawn.line(0).table!.columns.first.start, 2);
    });
  });

  // The owner's TODO.md, 2026-11-15: «последнее время стало очень долго
  // происходить переключение на другую сессию» — a long conversation was
  // counted whole before its end showed.
  group('counted from the end', () {
    final entries = [
      for (var i = 0; i < 40; i++)
        i.isEven ? 'entry $i ${'word ' * 12}' : 'entry $i\n\nsecond part',
    ];
    final text = entries.join('\n\n');
    final frames = <MdFrame>[];
    var at = 0;
    for (final (i, entry) in entries.indexed) {
      frames.add(
        MdFrame(start: at, mark: i.isEven ? '⏺' : '❯', aside: '10:0$i'),
      );
      at += entry.length + 2;
    }
    final doc = MdDoc.parse(text, frames: frames);
    final whole = MdLayout(doc, look: MdLook.text, columns: 30);
    List<String> texts(MdLayout layout) => [
      for (final line in linesOf(layout)) line.text,
    ];

    test('its end first, the frames above it as they are counted', () {
      final lazy = MdLayout(doc, look: MdLook.text, columns: 30, atLeast: 10);
      expect(lazy.complete, isFalse);
      expect(lazy.lineCount, inInclusiveRange(10, whole.lineCount - 1));
      final tail = texts(whole).sublist(whole.lineCount - lazy.lineCount);
      expect(texts(lazy), tail);

      final added = lazy.countMore(Duration.zero);
      expect(added, greaterThan(0), reason: 'a frame at least');
      expect(texts(lazy).sublist(added), tail, reason: 'counted above them');
      while (!lazy.complete) {
        lazy.countMore(const Duration(milliseconds: 1));
      }
      expect(texts(lazy), texts(whole));
    });

    test('a node asked for is counted, and says so', () {
      var told = 0;
      final lazy = MdLayout(doc, look: MdLook.text, columns: 30, atLeast: 10)
        ..onGrown = () => told++;
      final counted = lazy.lineCount;
      expect(lazy.lineNear(0), 0, reason: 'above, not counted for it');
      expect(lazy.lineOfNodeAt(0), 0);
      expect(lazy.countedAt(0), isFalse, reason: 'its 0 is not its line');
      expect(lazy.countedAt(frames.last.start), isTrue);
      expect(lazy.lineCount, counted);
      expect(told, 0);

      expect(lazy.firstLineOf(0), whole.firstLineOf(0));
      expect(lazy.complete, isTrue);
      expect(told, 1);
      expect(
        lazy.lineOfNodeAt(frames.last.start),
        whole.lineNear(frames.last.start),
      );
    });

    test('a place to keep is counted up to', () {
      final lazy = MdLayout(doc, look: MdLook.text, columns: 30, atLeast: 10);
      final place = frames[20].start;
      lazy.reachSource(place);
      expect(lazy.complete, isFalse);
      expect(
        lazy.line(lazy.lineNear(place)).text,
        whole.line(whole.lineNear(place)).text,
      );
    });
  });

  // The owner, 2026-11-30: «делай сразу и досчёт кусками».
  // Task 302: a markdown file in the text look has no frames, and a doc
  // without them was counted whole before its first lines showed
  // (`docs/architecture.md`, 1.4 s on a debug build).
  group('a markdown text counted from its start', () {
    final text = [
      for (var i = 0; i < 60; i++) ...[
        '# Part $i',
        'Words of part $i ${'and more ' * (i % 5 * 4)}',
        '- an item of $i\n- another, ${'long ' * (i % 3 * 6)}',
        '| a | b |\n|---|---|\n| $i | ${'cell ' * (i % 4)} |',
        '```\ncode $i\n```',
      ],
    ].join('\n\n');
    final doc = MdDoc.parse(text);
    final whole = MdLayout(doc, look: MdLook.text, columns: 30, startLines: 1);
    List<String> texts(MdLayout layout) => [
      for (final line in linesOf(layout)) line.text,
    ];
    MdLayout lazy() => MdLayout(
      doc,
      look: MdLook.text,
      columns: 30,
      atLeast: 20,
      startLines: 1,
      fromStart: true,
    );

    test('its start first, the rest below, drawn as when counted at once', () {
      final layout = lazy();
      expect(layout.countsDown, isTrue);
      expect(layout.complete, isFalse);
      expect(layout.lineCount, inInclusiveRange(20, whole.lineCount - 1));
      final head = texts(whole).sublist(0, layout.lineCount);
      expect(texts(layout), head);
      expect(layout.linesAbove, 0);
      while (!layout.complete) {
        layout.countMore(Duration.zero);
        expect(layout.linesAbove, 0, reason: 'nothing moved down');
      }
      expect(texts(layout), texts(whole));
      expect(
        layout.firstLineOf(doc.nodes.length - 1),
        whole.firstLineOf(doc.nodes.length - 1),
      );
    });

    test('a text read from its end, or framed, counts from its end', () {
      expect(
        MdLayout(doc, look: MdLook.text, columns: 30, atLeast: 20).countsDown,
        isFalse,
      );
      final framed = MdDoc.parse(text, frames: const [MdFrame(start: 0)]);
      final layout = MdLayout(
        framed,
        look: MdLook.text,
        columns: 30,
        atLeast: 20,
        fromStart: true,
      );
      expect(layout.countsDown, isFalse);
    });

    test('the last node ends at the last line, counted down to it', () {
      final layout = lazy();
      var told = 0;
      layout.onGrown = () => told++;
      final last = doc.nodes.length - 1;
      expect(layout.lastLineOf(last), whole.lineCount - 1);
      expect(layout.complete, isTrue);
      expect(told, 1);
      expect(layout.lastLineOf(3), whole.lastLineOf(3));
      expect(layout.lastLineOf(3), whole.firstLineOf(4) - 1);
    });

    test('all is counted when asked, once', () {
      final layout = lazy();
      var told = 0;
      layout.onGrown = () => told++;
      layout.countAll();
      expect(layout.complete, isTrue);
      expect(texts(layout), texts(whole));
      layout.countAll();
      expect(told, 1, reason: 'nothing more to tell');
    });
  });

  group('a file counted from its start', () {
    final lines = [
      for (var i = 0; i < 400; i++) 'line $i ${'word ' * (i % 7 * 9)}',
    ];
    final doc = MdDoc.plain('${lines.join('\n')}\n');
    final whole = MdLayout(doc, look: MdLook.source, columns: 30);
    List<String> texts(MdLayout layout) => [
      for (final line in linesOf(layout)) line.text,
    ];

    test('its start first, the lines below as they are counted', () {
      final lazy = MdLayout(doc, look: MdLook.source, columns: 30, atLeast: 20);
      expect(lazy.complete, isFalse);
      expect(lazy.lineCount, inInclusiveRange(20, whole.lineCount - 1));
      final head = texts(whole).sublist(0, lazy.lineCount);
      expect(texts(lazy), head);
      expect(lazy.linesAbove, 0);

      final added = lazy.countMore(Duration.zero);
      expect(added, greaterThan(0), reason: 'a node at least');
      expect(texts(lazy).sublist(0, head.length), head, reason: 'below them');
      expect(lazy.linesAbove, 0, reason: 'nothing moved down');
      while (!lazy.complete) {
        lazy.countMore(const Duration(milliseconds: 1));
      }
      expect(texts(lazy), texts(whole));
      expect(lazy.countMore(Duration.zero), 0);
    });

    test('a place far down is counted down to, a node asked for says so', () {
      var told = 0;
      final lazy = MdLayout(doc, look: MdLook.source, columns: 30, atLeast: 20)
        ..onGrown = () => told++;
      final counted = lazy.lineCount;
      final place = doc.lineStarts[300] + 5;
      expect(lazy.lineNear(place), counted - 1, reason: 'not counted for it');
      expect(lazy.lineOfNodeAt(place), counted);
      expect(lazy.countedAt(place), isFalse);
      expect(lazy.countedAt(0), isTrue);
      expect(lazy.lineCount, counted);

      lazy.reachSource(place);
      expect(lazy.complete, isFalse);
      expect(told, 0, reason: 'the one laying out moves its lines itself');
      for (var i = 0; i < 3; i++) {
        // Read again, more counted between: the lines above stay.
        expect(lazy.lineNear(place), whole.lineNear(place));
        expect(lazy.lineOfNodeAt(place), whole.lineOfNodeAt(place));
        expect(lazy.placeOf(place), whole.placeOf(place));
        lazy.countMore(Duration.zero);
      }
      expect(told, 0);

      expect(lazy.firstLineOf(350), whole.firstLineOf(350));
      expect(told, 1);
      final last = doc.lineStarts[399] + 5;
      expect(lazy.placeOf(last), whole.placeOf(last));
      expect(lazy.complete, isTrue);
      expect(told, 2);
      expect(texts(lazy), texts(whole));
    });
  });

  // Task 35: dragging the thumb down a log of 140 thousand lines grew the
  // window by 800 MB, the doc keeping every line it had drawn.
  group('the doc keeps what it drew of a long text', () {
    String lineOf(int i) => 'line $i ${'word ' * (i % 40)}';

    test('no more of it once the lines run past what it keeps', () {
      const count = 120000;
      final doc = MdDoc.plain(
        [for (var i = 0; i < count; i++) lineOf(i)].join('\n'),
      );
      final layout = MdLayout(doc, look: MdLook.source, columns: 80);
      layout.countAll();
      final half = layout.lineCount ~/ 2;
      for (var i = 0; i < half; i++) {
        layout.line(i);
      }
      final halfway = doc.cache.length;
      for (var i = half; i < layout.lineCount; i++) {
        layout.line(i);
      }
      expect(doc.cache.length, halfway, reason: 'grew with the lines drawn');
      expect(doc.cache.length, lessThan(count ~/ 10));
    });

    test('a line it let go is laid out again as it was', () {
      const count = 10000;
      final doc = MdDoc.plain(
        [for (var i = 0; i < count; i++) lineOf(i)].join('\n'),
      );
      final layout = MdLayout(doc, look: MdLook.source, columns: 80);
      layout.countAll();
      Object drawn(MdScreenLine line) => (
        line.node,
        line.text,
        line.columns,
        line.sources,
        line.inks,
        line.width,
        line.continues,
        line.ground,
      ).toString();
      final first = [for (var i = 0; i < 60; i++) drawn(layout.line(i))];
      for (var i = 60; i < layout.lineCount; i++) {
        layout.line(i);
      }
      expect(doc.cache.length, lessThan(count), reason: 'none let go');
      expect([for (var i = 0; i < 60; i++) drawn(layout.line(i))], first);
      final again = MdLayout(doc, look: MdLook.source, columns: 80)..countAll();
      expect([for (var i = 0; i < 60; i++) drawn(again.line(i))], first);
    });

    test('a table it let go is drawn again as it was', () {
      const count = 5000;
      final doc = MdDoc.parse(
        [
          for (var i = 0; i < count; i++)
            '| a $i | b |\n|---|---|\n| **${'x' * (i % 9)}** | $i |\n',
        ].join('\n'),
      );
      final layout = MdLayout(doc, look: MdLook.text, columns: 40);
      layout.countAll();
      String drawn(int i) {
        final line = layout.line(i);
        return '${line.text} ${line.columns} ${line.sources} ${line.inks}';
      }

      final first = [for (var i = 0; i < 12; i++) drawn(i)];
      for (var i = 12; i < layout.lineCount; i++) {
        layout.line(i);
      }
      expect(doc.cache.length, lessThan(count), reason: 'none let go');
      expect([for (var i = 0; i < 12; i++) drawn(i)], first);
    });
  });
}
