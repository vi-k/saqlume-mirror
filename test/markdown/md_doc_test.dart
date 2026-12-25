import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_text.dart';

void main() {
  test("a line's start, as a link names the line", () {
    const text = 'a\nbb\n\nccc\n';
    expect(mdLineStart(text, 1), 0);
    expect(mdLineStart(text, 2), 2);
    expect(mdLineStart(text, 3), 5);
    expect(mdLineStart(text, 4), 6);
    expect(mdLineStart(text, 5), 6, reason: 'past the end: the last line');
    expect(mdLineStart(text, 99), 6);
    expect(mdLineStart('', 3), 0);
  });

  /// The text of each content range of [node], by its source line.
  List<String> content(MdDoc doc, MdNode node) => [
    for (final range in node.content)
      doc.text.substring(range.start, range.end),
  ];

  test('lines in a row make one paragraph', () {
    final doc = MdDoc.parse('a\nb\n\nc');
    expect(doc.nodes, hasLength(2));
    expect(doc.nodes[0].kind, MdNodeKind.paragraph);
    expect(content(doc, doc.nodes[0]), ['a', 'b']);
    expect(doc.nodes[0].gapBefore, isFalse);
    expect(doc.nodes[1].gapBefore, isTrue);
    expect(content(doc, doc.nodes[1]), ['c']);
    expect((doc.nodes[0].start, doc.nodes[0].end), (0, 3));
  });

  test('an item holds its continuation and nests by indent', () {
    final doc = MdDoc.parse('- a\n  b\n  - c\n- [x] d');
    expect(doc.nodes, hasLength(3));
    final [first, nested, task] = doc.nodes;
    expect(first.item?.marker, '-');
    expect(first.item?.column, 0);
    expect(first.indent, 2);
    expect(content(doc, first), ['a', 'b']);
    expect(nested.item?.marker, '-');
    expect(nested.item?.column, 2);
    expect(nested.item?.start, 10);
    expect(nested.indent, 4);
    expect(content(doc, nested), ['c']);
    expect(task.item?.task, isTrue);
    expect(task.indent, 2);
    expect(content(doc, task), ['d']);
    expect(first.item?.task, isNull);
  });

  /// Task 490: a tab stands to the next fourth column, as in CommonMark.
  test('an item indented by a tab nests as one indented by spaces', () {
    final doc = MdDoc.parse('- a\n\t- b\n\n\t  c\n\t\t1.\td\n-\t[x] e');
    expect(doc.nodes, hasLength(5));
    final [first, nested, under, deep, task] = doc.nodes;
    expect(content(doc, first), ['a']);
    expect((nested.item?.column, nested.indent), (4, 6));
    expect(nested.item?.start, 5);
    expect(content(doc, nested), ['b']);
    expect((under.item, under.indent), (null, 6));
    expect(content(doc, under), ['c']);
    expect((deep.item?.column, deep.indent), (8, 12));
    expect(content(doc, deep), ['d']);
    expect((task.item?.column, task.item?.task, task.indent), (0, true, 4));
    expect(content(doc, task), ['e']);
  });

  test('code fenced under a tab belongs to its item', () {
    final doc = MdDoc.parse('1. a\n\t```\n\tx\n\t```');
    expect(doc.nodes, hasLength(2));
    expect(doc.nodes[1].indent, 3);
    expect(content(doc, doc.nodes[1]), ['x']);
  });

  test('a paragraph after a blank line inside an item keeps its indent', () {
    final doc = MdDoc.parse('1. a\n\n   b\n\nc');
    expect(doc.nodes, hasLength(3));
    expect(doc.nodes[0].item?.marker, '1.');
    expect(doc.nodes[0].indent, 3);
    expect(doc.nodes[1].item, isNull);
    expect(doc.nodes[1].indent, 3);
    expect(doc.nodes[1].gapBefore, isTrue);
    expect(content(doc, doc.nodes[1]), ['b']);
    expect(doc.nodes[2].indent, 0);
  });

  test('a quote counts its depth', () {
    final doc = MdDoc.parse('> a\n> > b');
    expect([for (final node in doc.nodes) node.quotes], [1, 2]);
    expect(content(doc, doc.nodes[0]), ['a']);
    expect(content(doc, doc.nodes[1]), ['b']);
  });

  test('a heading keeps its words without its hashes', () {
    final doc = MdDoc.parse('## Раздел  ');
    expect(doc.nodes.single.kind, MdNodeKind.heading);
    expect(doc.nodes.single.level, 2);
    expect(content(doc, doc.nodes.single), ['Раздел']);
  });

  test('a fence is one code node, unclosed to the end', () {
    final doc = MdDoc.parse('```dart\nx\n');
    expect(doc.nodes.single.kind, MdNodeKind.code);
    expect(content(doc, doc.nodes.single), ['x']);
    final closed = MdDoc.parse('```\n  y\n```\nz');
    expect(closed.nodes.map((node) => node.kind), [
      MdNodeKind.code,
      MdNodeKind.paragraph,
    ]);
    expect(content(closed, closed.nodes.first), ['  y']);
  });

  test('a fence in an item loses the item\'s indent', () {
    final doc = MdDoc.parse('- a\n  ```\n  if b\n    c\n  ```');
    final code = doc.nodes[1];
    expect(code.kind, MdNodeKind.code);
    expect(code.indent, 2);
    expect(content(doc, code), ['if b', '  c']);
  });

  test('four spaces and an underline stay text', () {
    final doc = MdDoc.parse('    a\nb\n---');
    expect(doc.nodes.map((node) => node.kind), [
      MdNodeKind.paragraph,
      MdNodeKind.rule,
    ]);
    expect(content(doc, doc.nodes.first), ['a', 'b']);
  });

  test('a reference is kept by its label as a link reads it', () {
    expect(MdDoc.parse('[ My  Label ]: /p').references, {'my label': '/p'});
  });

  test('a reference definition makes no node', () {
    final doc = MdDoc.parse('[x][r]\n\n[R]: /p "title"');
    expect(doc.nodes, hasLength(1));
    expect(doc.references, {'r': '/p'});
  });

  /// A file's text look hides an HTML comment, as GitHub and VS Code do,
  /// and its source look keeps it: «прячь комментарии в режиме Текст,
  /// в Исходнике пусть остаются» (the owner, task 77, 2026-12-04).
  group('an HTML comment', () {
    MdDoc hidden(String text) => MdDoc.parse(text, hideComments: true);
    List<List<String>> read(MdDoc doc) => [
      for (final node in doc.nodes) content(doc, node),
    ];

    test('makes no node, and the line after it starts its own', () {
      final doc = hidden(
        '# Workflow\n<!-- saqlume-workflow: 4 -->\nFirst thing: read.\n',
      );
      expect(doc.hidesComments, isTrue);
      expect(doc.nodes.map((node) => node.kind), [
        MdNodeKind.heading,
        MdNodeKind.paragraph,
      ]);
      expect(content(doc, doc.nodes.last), ['First thing: read.']);
      expect(doc.nodes.last.firstLine, 2);
      expect(doc.nodes.last.gapBefore, isFalse);
      // The source look's lines are the file's, the comment among them.
      expect([
        for (final block in doc.blocks) (block as MdLine).text,
      ], contains('<!-- saqlume-workflow: 4 -->'));
    });

    test('is text where comments are not hidden', () {
      final doc = MdDoc.parse('<!-- note -->\nb');
      expect(doc.hidesComments, isFalse);
      expect(read(doc), [
        ['<!-- note -->', 'b'],
      ]);
    });

    test('ends a paragraph it stands under', () {
      expect(read(hidden('a\n<!-- note -->\nb')), [
        ['a'],
        ['b'],
      ]);
    });

    test('runs over lines, blank and marked ones too, to its close', () {
      final doc = hidden(
        '<!-- An addition to the common workflow.\n'
        '     # not a heading\n'
        '\n'
        '- not an item -->\n'
        '\n'
        '## Build\n',
      );
      expect(doc.nodes, hasLength(1));
      expect(doc.nodes.single.kind, MdNodeKind.heading);
      expect(doc.nodes.single.gapBefore, isTrue);
    });

    test('closes as it opens when written <!--> or <!--->', () {
      expect(read(hidden('<!-->\na\n-->\nb')), [
        ['a', '-->', 'b'],
      ]);
      expect(read(hidden('<!--->\na')), [
        ['a'],
      ]);
    });

    test('is text when nothing closes it', () {
      expect(read(hidden('a\n\n<!-- open\nstill text')), [
        ['a'],
        ['<!-- open', 'still text'],
      ]);
    });

    test('is text when words follow its close', () {
      expect(read(hidden('a\n\n<!-- TODO --> check it\nb')), [
        ['a'],
        ['<!-- TODO --> check it', 'b'],
      ]);
    });

    test('is text when a fence stands in it', () {
      final doc = hidden('<!--\n```\n-->\nafter\nmore\n```\n');
      expect(doc.nodes.map((node) => node.kind), [
        MdNodeKind.paragraph,
        MdNodeKind.code,
      ]);
      expect(content(doc, doc.nodes.last), ['-->', 'after', 'more']);
    });

    test('hides a table in it, and reads the one after it', () {
      final doc = hidden(
        '<!--\n| a | b |\n|---|---|\n| 1 | 2 |\n-->\n'
        '| c | d |\n|---|---|\n| 3 | 4 |\n',
      );
      expect(doc.nodes.single.kind, MdNodeKind.table);
      expect(doc.nodes.single.table?.header, ['c', 'd']);
    });

    test('is text when a table runs out of it', () {
      final doc = hidden(
        'a\n\n<!--\n| a | b |\n|---|---|\n| 1 | 2 -->\n| 3 | 4 |',
      );
      expect(doc.nodes.map((node) => node.kind), [
        MdNodeKind.paragraph,
        MdNodeKind.paragraph,
        MdNodeKind.table,
      ]);
      expect(doc.nodes.last.lineCount, 4);
    });

    test('is text in a code fence', () {
      final doc = hidden('```\n<!-- kept -->\n```');
      expect(doc.nodes.single.kind, MdNodeKind.code);
      expect(content(doc, doc.nodes.single), ['<!-- kept -->']);
    });

    test('alone in a text is kept, for the source look to draw', () {
      final doc = hidden('<!-- draft -->\n\n<!-- hint -->\n');
      // Asked by a view that hides them: found in its reads again.
      expect(doc.hidesComments, isTrue);
      expect(read(doc), [
        ['<!-- draft -->'],
        ['<!-- hint -->'],
      ]);
    });
  });

  test('a table is a node with its table', () {
    final doc = MdDoc.parse('text\n\n| a | b |\n|---|---|\n| 1 | 2 |');
    final table = doc.nodes.last;
    expect(table.kind, MdNodeKind.table);
    expect(table.table?.header, ['a', 'b']);
    expect((table.firstLine, table.lineCount), (2, 3));
  });

  test('plain text reads no marks, a node to a line', () {
    const text = '# no heading\n- no item\n\n```\n| a | b |\n|---|---|\n';
    final doc = MdDoc.plain(text);
    expect(doc.plain, isTrue);
    expect(MdDoc.parse(text).plain, isFalse);
    expect(doc.sourceLines, [
      '# no heading',
      '- no item',
      '',
      '```',
      '| a | b |',
      '|---|---|',
    ]);
    expect(doc.nodes, hasLength(6));
    expect({for (final node in doc.nodes) node.kind}, {MdNodeKind.paragraph});
    expect(
      {for (final block in doc.blocks) (block as MdLine).kind},
      {MdLineKind.plain},
    );
    final second = doc.nodes[1];
    expect((second.firstLine, second.lineCount), (1, 1));
    expect(text.substring(second.start, second.end), '- no item');
    expect(MdDoc.plain('').nodes, isEmpty);
  });

  test('an empty text has no nodes', () {
    expect(MdDoc.parse('').nodes, isEmpty);
    expect(MdDoc.parse('\n\n').nodes, isEmpty);
  });
}
