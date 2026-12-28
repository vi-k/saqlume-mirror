import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_layout.dart';

/// Task 517: the blank lines the text look keeps for a file's pictures.
void main() {
  MdDoc read(String text) => MdDoc.parse(text, pictures: true);

  MdLayout laid(
    MdDoc doc,
    Map<int, MdPictureRows> rows, {
    int columns = 20,
    bool down = false,
  }) => MdLayout(
    doc,
    look: MdLook.text,
    columns: columns,
    pictureRows: rows,
    fromStart: down,
    atLeast: down ? 1 : null,
  );

  List<String> drawn(MdLayout layout) => [
    for (var i = 0; i < layout.lineCount; i++) layout.line(i).text.trimRight(),
  ];

  const text =
      'before\n\n![cap](a.png)\nafter\n\n- ![item](b.png)\n  words\n'
      '\n> ![](c.png)\n';

  test('the lines stand over the captions, after the blank line', () {
    final layout = laid(read(text), const {
      1: (rows: 2, words: true),
      3: (rows: 2, words: true),
      5: (rows: 3, words: false),
    });
    expect(drawn(layout), [
      'before',
      '',
      '',
      '',
      'cap',
      'after',
      '',
      '-',
      '',
      '  item',
      '  words',
      '',
      '│',
      '│',
      '│',
    ]);
    expect(
      [
        for (var i = 0; i < layout.lineCount; i++)
          if (layout.line(i).picture) i,
      ],
      [2, 3, 7, 8, 12, 13, 14],
    );
    expect(layout.firstLineOf(1), 2);
    expect(layout.nodeAt(3), 1);
    expect(layout.nodeAt(7), 3);
  });

  test('the lines counted are the lines built, from either end', () {
    final doc = read(text);
    const rows = {
      1: (rows: 4, words: true),
      3: (rows: 2, words: false),
      5: (rows: 3, words: false),
    };
    final whole = laid(doc, rows);
    final down = laid(doc, rows, down: true);
    expect(down.complete, isFalse);
    down.countAll();
    expect(drawn(down), drawn(whole));
    expect(whole.at(20).lineCount, whole.lineCount);
    for (var node = 0; node < doc.nodes.length; node++) {
      expect(down.firstLineOf(node), whole.firstLineOf(node));
    }
    // A picture not shown is its caption, nothing kept.
    expect(laid(doc, const {}).lineCount, whole.lineCount - 9 + 2);
  });

  test('a place in the source goes to the picture', () {
    final doc = read(text);
    final layout = laid(doc, const {
      1: (rows: 3, words: true),
      5: (rows: 3, words: false),
    });
    // `file.md:3`: its line starts at the picture's own mark.
    expect(layout.lineNear(text.indexOf('![cap')), 2);
    expect(layout.lineNear(text.indexOf('cap')), 5, reason: 'the caption');
    expect(layout.lineNear(text.indexOf('![](c')), layout.firstLineOf(5));
    expect(layout.lineNear(text.indexOf('> ![](c') - 1), layout.firstLineOf(5));
    // The lines of a picture are its own source, not its caption's or the
    // next node's: a page left in the middle of one comes back there.
    expect(layout.sourceAtLine(2), text.indexOf('![cap'));
    expect(layout.sourceAtLine(4), text.indexOf('![cap'));
    expect(layout.sourceAtLine(5), text.indexOf('cap'));
    final last = layout.firstLineOf(5);
    expect(layout.lineNear(layout.sourceAtLine(last + 2)), last);
    expect(mdCaretAt(layout, 3, 4), text.indexOf('cap'));
  });

  group('a copy beside a picture', () {
    final doc = read(text);
    final layout = laid(doc, const {
      1: (rows: 3, words: true),
      3: (rows: 2, words: true),
      5: (rows: 3, words: false),
    });
    final all = MdSelection(0, text.length);

    test('as shown has the captions and no lines of the pictures', () {
      expect(
        mdCopyShown(layout, all),
        'before\n\ncap\nafter\n\n- item\n  words',
      );
      expect(
        mdCopyShown(layout, all),
        mdCopyShown(laid(doc, const {5: (rows: 3, words: false)}), all),
        reason: 'the same as with the pictures not shown',
      );
      // A marker whose picture has no caption takes no words after it.
      final bare = read('- ![](a.png)\n\nwords\n');
      expect(
        mdCopyShown(
          laid(bare, const {0: (rows: 2, words: false)}),
          MdSelection(0, bare.text.length),
        ),
        '-\n\nwords',
      );
    });

    test('as Markdown has the pictures', () {
      expect(mdCopyMarkdown(layout, all), text);
      final from = text.indexOf('fore'), to = text.indexOf('ter');
      expect(
        mdCopyMarkdown(layout, MdSelection(from, to)),
        contains('![cap](a.png)'),
      );
    });

    test('as Markdown has whole the picture it ends on', () {
      for (final written in ['![cap](a.png)', '[![cap](a.png)](https://x)']) {
        final doc = read('above\n\n$written\n\nbelow');
        final layout = laid(doc, const {1: (rows: 3, words: true)});
        final line = layout.firstLineOf(1);
        for (var row = 0; row < 3; row++) {
          final caret = mdCaretAt(layout, line + row, 5);
          expect(
            mdCopyMarkdown(layout, MdSelection(0, caret)),
            'above\n\n$written',
          );
        }
      }
      // A link's words it stops before are not selected, as before.
      final link = read('to [it](x)');
      expect(
        mdCopyMarkdown(laid(link, const {}), const MdSelection(0, 3)),
        'to ',
      );
    });
  });
}
