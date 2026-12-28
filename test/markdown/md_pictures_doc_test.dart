import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_find.dart';
import 'package:saqlume/markdown/md_inline.dart';

/// Task 517: a file's lines of pictures are nodes of their own.
void main() {
  /// Each node of [text] as its words, its pictures' addresses before them.
  List<String> shape(String text) {
    final doc = MdDoc.parse(text, pictures: true);
    return [
      for (final (index, node) in doc.nodes.indexed)
        [
          if (node.pictures.isNotEmpty)
            '<${node.pictures.map((picture) => picture.address).join(' ')}>',
          if (node.kind == MdNodeKind.table)
            'table'
          else
            mdRuns(doc, index).map((run) => run.text).join(),
        ].join(),
    ];
  }

  /// Every source line is in as many nodes as without the pictures, once,
  /// and a line is where the node says.
  void covers(String text) {
    Set<int> lines(MdDoc doc) => {
      for (final node in doc.nodes)
        for (var i = 0; i < node.lineCount; i++) node.firstLine + i,
    };
    final doc = MdDoc.parse(text, pictures: true);
    expect(lines(doc), lines(MdDoc.parse(text)), reason: text);
    var last = -1;
    for (final node in doc.nodes) {
      expect(node.firstLine, greaterThan(last), reason: text);
      expect(node.start, doc.lineStarts[node.firstLine], reason: text);
      last = node.firstLine + node.lineCount - 1;
      expect(node.end, doc.lineStarts[last] + doc.sourceLines[last].length);
      expect(node.content.length, node.lineCount, reason: text);
    }
  }

  test('a line of pictures is a node, the words about it are theirs', () {
    void cut(String text, List<String> nodes) {
      expect(shape(text), nodes, reason: text);
      covers(text);
    }

    cut('![cap](a.png)', ['<a.png>cap']);
    cut('words\n![cap](a.png)\nmore\nwords', [
      'words',
      '<a.png>cap',
      'more words',
    ]);
    cut('![a](a.png) ![b](b.png)', ['<a.png b.png>a b']);
    cut('![a](a.png)\n![b](b.png)', ['<a.png>a', '<b.png>b']);
    cut('**![a](a.png)**', ['<a.png>a']);
    cut('![a *b* c](a.png)', ['<a.png>a b c']);
    cut('![](a.png)', ['<a.png>a.png']);
    cut('see ![a](a.png) here', ['see a here']);
    cut('![a](a.png), and', ['a, and']);
    cut('`![a](a.png)`', ['![a](a.png)']);
    cut(r'\![a](a.png)', ['!a']);
    cut('![no such][x]', ['![no such][x]']);
    cut('![]()', ['']);
  });

  test('a line ending in a break is cut without the mark of it', () {
    expect(shape('words\\\n![a](a.png)\\\nmore'), [
      'words',
      '<a.png>a',
      'more',
    ]);
    expect(shape('words  \n![a](a.png)  \nmore'), [
      'words',
      '<a.png>a',
      'more',
    ]);
    expect(shape('one\\\ntwo\n![a](a.png)'), ['one\ntwo', '<a.png>a']);
    expect(shape('end\\\\\n![a](a.png)'), [r'end\', '<a.png>a']);
  });

  test('an item, a quote and a heading keep their marks', () {
    final item = MdDoc.parse(
      'before\n\n- [ ] ![a](a.png)\n  words\n  ![b](b.png)\n',
      pictures: true,
    ).nodes;
    expect(item, hasLength(4));
    expect(item[1].item?.marker, '-');
    expect(item[1].item?.task, isFalse);
    expect(item[1].gapBefore, isTrue);
    expect([for (final node in item.skip(2)) node.item], [null, null]);
    expect([for (final node in item.skip(2)) node.gapBefore], [false, false]);
    expect([for (final node in item.skip(1)) node.indent], [2, 2, 2]);

    final quote = MdDoc.parse('> words\n> ![a](a.png)\n', pictures: true).nodes;
    expect([for (final node in quote) node.quotes], [1, 1]);
    expect(quote.last.pictures, hasLength(1));

    final heading = MdDoc.parse('# ![a](a.png)\n', pictures: true).nodes;
    expect(heading.single.kind, MdNodeKind.heading);
    expect(heading.single.level, 1);
    expect(heading.single.pictures.single.alt, 'a');
  });

  test('a picture says its caption, its place and where it leads', () {
    const text =
        'x\n[![b *c* d](b.svg)](https://ci.dev) ![](d/e.png) ![r]\n'
        '\n[r]: f.png\n';
    final node = MdDoc.parse(text, pictures: true).nodes[1];
    expect(
      [
        for (final (:address, :alt, :target, :start, :end) in node.pictures)
          (address, alt, target, text.substring(start, end)),
      ],
      [
        ('b.svg', 'b c d', 'https://ci.dev', '![b *c* d](b.svg)'),
        ('d/e.png', '', 'd/e.png', '![](d/e.png)'),
        ('f.png', 'r', 'f.png', '![r]'),
      ],
    );
  });

  test('a mark reaching past the line keeps it with its words', () {
    expect(shape('**words\n![a](a.png)\nmore**'), ['words a more']);
    expect(shape('[\n![a](a.png)\n](u)'), [' a ']);
    expect(shape('![a\nb](a.png)'), ['a b']);
    // Another line, outside of the mark, is still cut out.
    expect(shape('![z](z.png)\n**words\n![a](a.png)**'), [
      '<z.png>z',
      'words a',
    ]);
  });

  test('a table and a doc read without pictures are as they were', () {
    expect(shape('| a |\n|---|\n| ![x](a.png) |\n'), ['table']);
    const text = 'words\n![](a.png)\nmore\n';
    final doc = MdDoc.parse(text);
    expect(doc.nodes, hasLength(1));
    expect(mdRuns(doc, 0).map((run) => run.text).join(), 'words  more');
  });

  test('comments alone, kept, keep their pictures', () {
    final doc = MdDoc.parse(
      '<!--\n![a](a.png)\n-->',
      hideComments: true,
      pictures: true,
    );
    expect(doc.pictures, isTrue);
    expect(doc.nodes, isNotEmpty);
  });

  test('the search finds a caption and no file name in its place', () {
    const text =
        '![shot](shot.png)\n\n![](shot.png)\n\n| ![](shot.png) |\n'
        '|---|\n';
    final doc = MdDoc.parse(text, pictures: true);
    expect(mdFind(doc, MdLook.text, 'shot'), [(start: 2, end: 6)]);
    expect(mdFind(doc, MdLook.source, 'shot'), hasLength(4));
  });

  test('a long file with a picture at its end is read as fast as one', () {
    // Each line looked for the mark to the file's end: a file of 700 KB took
    // four seconds instead of a tenth.
    final text =
        '${[for (var i = 0; i < 20000; i++) 'line $i of a long file'].join('\n\n')}'
        '\n\n![cap](a.png)\n';
    int took({required bool pictures}) {
      final watch = Stopwatch()..start();
      MdDoc.parse(text, pictures: pictures);
      return watch.elapsedMilliseconds;
    }

    took(pictures: true);
    final plain = took(pictures: false);
    expect(took(pictures: true), lessThan(4 * plain + 200));
    expect(MdDoc.parse(text, pictures: true).nodes.last.pictures, hasLength(1));
  });
}
