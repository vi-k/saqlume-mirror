import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_text.dart';

/// The pieces of [line] as text and mark, for a compare.
List<(String, MdMark)> _pieces(String line) => [
  for (final span in mdInline(line)) (span.text, span.mark),
];

void main() {
  test('every piece of a line joins back to the line', () {
    for (final line in [
      'a **b** *c*',
      'run `x | y` and [the doc](docs/a.md) now',
      '> - quoted item with __strong__ and _soft_',
      '1. first ``code with ` inside`` end',
      'snake_case_name stays one word',
      '**unclosed and *also',
      '',
    ]) {
      expect(mdInline(line).map((span) => span.text).join(), line);
    }
  });

  test('a heading keeps its hashes', () {
    final blocks = readMarkdown('## Раздел');
    expect(blocks, hasLength(1));
    final line = blocks.single as MdLine;
    expect(line.kind, MdLineKind.heading);
    expect(line.level, 2);
    expect(line.text, '## Раздел');
    expect(line.line, 0);
  });

  test('bold and italic keep their marks', () {
    expect(_pieces('a **b** *c*'), [
      ('a ', MdMark.text),
      ('**b**', MdMark.bold),
      (' ', MdMark.text),
      ('*c*', MdMark.italic),
    ]);
  });

  test('code and a link are pieces of their own, the link with its target', () {
    final spans = mdInline('see `a*b*` in [doc](docs/a.md)');
    expect(
      [for (final span in spans) (span.text, span.mark, span.target)],
      [
        ('see ', MdMark.text, null),
        ('`a*b*`', MdMark.code, null),
        (' in ', MdMark.text, null),
        ('[doc](docs/a.md)', MdMark.link, 'docs/a.md'),
      ],
    );
  });

  test('an underscore inside a word marks nothing', () {
    expect(_pieces('snake_case_name'), [('snake_case_name', MdMark.text)]);
  });

  test('list and quote markers are muted', () {
    final quote = readMarkdown('> - item').single as MdLine;
    expect(quote.kind, MdLineKind.quote);
    expect(quote.spans.first.mark, MdMark.marker);
    expect(quote.spans.map((span) => span.text).join(), '> - item');
    final item = readMarkdown('12. item').single as MdLine;
    expect(item.kind, MdLineKind.list);
    expect(item.spans.first, isA<MdSpan>());
    expect(
      (item.spans.first.text, item.spans.first.mark),
      ('12.', MdMark.marker),
    );
  });

  test('a rule is a rule', () {
    final rule = readMarkdown('---').single as MdLine;
    expect(rule.kind, MdLineKind.rule);
  });

  test('a table is aligned to its widest cell, nothing cut', () {
    expect(
      mdTableText(
        ['Файл', 'Строк', 'Автор'],
        [
          ['main.dart', '120', 'я'],
          ['app.dart', '45', 'агент'],
        ],
        [MdAlign.none, MdAlign.none, MdAlign.none],
      ),
      '| Файл      | Строк | Автор |\n'
      '|-----------|-------|-------|\n'
      '| main.dart | 120   | я     |\n'
      '| app.dart  | 45    | агент |',
    );
  });

  test('a table is read with its header, alignments and rows', () {
    final blocks = readMarkdown(
      'before\n'
      '| A | B |\n'
      '|:--|--:|\n'
      '| x | y |\n'
      '| p | q |\n'
      'after',
    );
    expect(blocks, hasLength(3));
    final table = blocks[1] as MdTable;
    expect(table.firstLine, 1);
    expect(table.lineCount, 4);
    expect(table.header, ['A', 'B']);
    expect(table.aligns, [MdAlign.left, MdAlign.right]);
    expect(table.rows, [
      ['x', 'y'],
      ['p', 'q'],
    ]);
    expect((blocks[2] as MdLine).line, 5);
  });

  test('a line with a pipe and no rule under it is no table', () {
    final blocks = readMarkdown('a | b\nc | d');
    expect(blocks.whereType<MdTable>(), isEmpty);
    expect(blocks, hasLength(2));
  });

  // Review focus 1.
  // GFM: «include a pipe in a cell's content by escaping it, including
  // inside other inline spans» — a pipe in code splits, as on GitHub.
  test('an escaped pipe splits no cell, a pipe in code does', () {
    final table =
        readMarkdown('| `a|b` | c\\|d |\n|---|---|---|').single as MdTable;
    expect(table.header, ['`a', 'b`', 'c\\|d']);
  });

  test('a line with a pipe over a rule without one is no table', () {
    final blocks = readMarkdown('see a |\n---');
    expect(blocks.whereType<MdTable>(), isEmpty);
    expect(
      [for (final block in blocks) (block as MdLine).kind],
      [MdLineKind.plain, MdLineKind.rule],
    );
  });

  test('a fence indented in a list holds code', () {
    final blocks = readMarkdown(
      '- item\n    ```\n    | a | b |\n    |---|---|\n    ```\nafter',
    );
    expect(blocks.whereType<MdTable>(), isEmpty);
    expect(
      [for (final block in blocks) (block as MdLine).kind],
      [
        MdLineKind.list,
        MdLineKind.fence,
        MdLineKind.code,
        MdLineKind.code,
        MdLineKind.fence,
        MdLineKind.plain,
      ],
    );
  });

  // Review focus 2.
  test('short and long rows are padded, nothing lost', () {
    final table =
        readMarkdown('| a | b |\n|---|---|\n| x |\n| p | q | r |').single
            as MdTable;
    expect(table.header, ['a', 'b', '']);
    expect(table.aligns, hasLength(3));
    expect(table.rows, [
      ['x', '', ''],
      ['p', 'q', 'r'],
    ]);
  });

  // Review focus 3.
  test('a fence holds code, not a table or a heading', () {
    final blocks = readMarkdown('```\n| a | b |\n|---|---|\n# x\n```');
    expect(blocks.whereType<MdTable>(), isEmpty);
    expect(
      [for (final block in blocks) (block as MdLine).kind],
      [
        MdLineKind.fence,
        MdLineKind.code,
        MdLineKind.code,
        MdLineKind.code,
        MdLineKind.fence,
      ],
    );
    final code = blocks[3] as MdLine;
    expect(code.spans.single.mark, MdMark.code);
  });

  test('a fence closes only on its own mark, at least as long', () {
    final blocks = readMarkdown('~~~~\n```\n~~~\n~~~~\nafter');
    expect(
      [for (final block in blocks) (block as MdLine).kind],
      [
        MdLineKind.fence,
        MdLineKind.code,
        MdLineKind.code,
        MdLineKind.fence,
        MdLineKind.plain,
      ],
    );
  });

  // Task 297: the README's install line, a fence and its command joined
  // into one, held the rest of the file as code.
  test("a backtick in a fence's info string makes it no fence", () {
    final blocks = readMarkdown('```bash x -y```\n# after\n~~~ a`b\ncode\n~~~');
    expect(
      [for (final block in blocks) (block as MdLine).kind],
      [
        MdLineKind.plain,
        MdLineKind.heading,
        MdLineKind.fence,
        MdLineKind.code,
        MdLineKind.fence,
      ],
    );
  });

  // Review focus 4.
  test('widths count columns, not characters', () {
    expect(mdColumns('日本'), 4);
    expect(mdColumns('Файл'), 4);
    // An emoji of several joined parts is one, two cells wide (task 502).
    expect(mdColumns('\u{1F469}\u{200D}\u{1F4BB}'), 2);
    expect(mdColumns('\u{1F937}\u{1F3FD}\u{200D}\u{2642}\u{FE0F}'), 2);
    expect(mdColumns('\u{2764}\u{FE0F}\u{200D}\u{1F525}'), 2);
    expect(mdColumns('\u{1F44D}\u{1F3FD}'), 2);
    expect(mdColumns('\u{1F1F0}\u{1F1FF}\u{1F1F7}\u{1F1FA}'), 4);
    expect(mdColumns('\u{1F469}\u{1F4BB}'), 4);
    expect(mdColumns('می\u{200C}روم'), 5);
    expect(
      mdTableText(
        ['日本'],
        [
          ['Файл'],
        ],
        [MdAlign.none],
      ),
      '| 日本 |\n|------|\n| Файл |',
    );
  });

  test('a word cut at the edge keeps an emoji of joined parts whole', () {
    const coder = '\u{1F469}\u{200D}\u{1F4BB}';
    expect(consoleWrap('ab$coder$coder', 5), ['ab$coder', coder]);
    expect(consoleWrap(coder * 3, 3), [coder, coder, coder]);
  });

  test('the rule keeps alignment colons', () {
    expect(mdRule([3, 5], [MdAlign.left, MdAlign.right]), '|:----|------:|');
    expect(mdRule([3], [MdAlign.centre]), '|:---:|');
  });

  test('cells are padded by the alignment of their column', () {
    expect(
      mdRow(['a', 'b', 'c'], [3, 3, 3], [
        MdAlign.none,
        MdAlign.right,
        MdAlign.centre,
      ]),
      '| a   |   b |  c  |',
    );
  });

  test('a cell starts where its text is drawn', () {
    // | main.dart | 120   | я     |
    expect(mdCellStart([9, 5, 5], 0), 2);
    expect(mdCellStart([9, 5, 5], 1), 14);
    expect(mdCellStart([9, 5, 5], 2), 22);
  });

  test('the slug of a heading', () {
    expect(mdSlug('## Копирование из таблицы'), 'копирование-из-таблицы');
    expect(mdSlug('# A, b & C!'), 'a-b--c');
  });

  test('a file ending in a line break has no empty last line', () {
    expect(readMarkdown('a\nb\n'), hasLength(2));
  });
}
