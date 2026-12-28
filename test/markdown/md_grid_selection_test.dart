import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_layout.dart';

void main() {
  MdLayout layout(String text, {int columns = 80}) =>
      MdLayout(MdDoc.parse(text), look: MdLook.text, columns: columns);

  MdSelection all(MdLayout layout) => MdSelection(0, layout.doc.text.length);

  test('a selection orders its ends', () {
    const selection = MdSelection(5, 2);
    expect((selection.start, selection.end), (2, 5));
    expect(selection.isEmpty, isFalse);
    expect(const MdSelection(3, 3).isEmpty, isTrue);
  });

  test('shown copy loses marks and joins wraps', () {
    final doc = layout('**один** два три', columns: 8);
    expect(doc.lineCount, 2);
    expect(mdCopyShown(doc, all(doc)), 'один два три');
  });

  // The review of task 580: the space went where the next line began with
  // marks, and the two words ran together.
  test('shown copy keeps the space of a wrap before marks', () {
    for (final (text, said) in [
      ('ab cd **ef** gh', 'ab cd ef gh'),
      ('ab cd `ef` gh', 'ab cd ef gh'),
      ('ab cd [ef](u) gh', 'ab cd ef gh'),
      ('ab cd\n**ef** gh', 'ab cd ef gh'),
      ('> ab cd **ef** gh', 'ab cd ef gh'),
      ('abcde**fghij**', 'abcdefghij'),
      ('[abcde](u "a b")fghij', 'abcdefghij'),
    ]) {
      for (var columns = 5; columns < 14; columns++) {
        final doc = layout(text, columns: columns);
        expect(mdCopyShown(doc, all(doc)), said, reason: '$text at $columns');
      }
    }
  });

  test('shown copy joins a cut word without a space', () {
    final doc = layout('абвгдеёжз', columns: 4);
    expect(mdCopyShown(doc, all(doc)), 'абвгдеёжз');
  });

  // Task 502: the emoji is copied as written, by all of its parts.
  test('shown copy keeps an emoji of joined parts whole', () {
    const joined = '\u{1F469}\u200D\u{1F4BB}';
    for (final text in [
      '- $joined, a',
      'a **$joined**',
      '| a |\n|---|\n| $joined |',
    ]) {
      final doc = layout(text);
      final at = text.indexOf(joined);
      for (final selection in [all(doc), MdSelection(at, at + joined.length)]) {
        final copied = mdCopyShown(doc, selection);
        expect(copied, contains(joined), reason: '$text: $selection');
      }
    }
  });

  test('shown copy keeps an item\'s marker and lines', () {
    final doc = layout('- один два\n- три', columns: 6);
    expect(mdCopyShown(doc, all(doc)), '- один два\n- три');
  });

  test('shown copy of wrapped code is the same at any width', () {
    const text = '```\naaaa bbbb cccc\n```';
    for (final look in MdLook.values) {
      for (final columns in [5, 7, 40]) {
        final doc = MdLayout(MdDoc.parse(text), look: look, columns: columns);
        final code = MdSelection(4, 18);
        expect(
          mdCopyShown(doc, code),
          'aaaa bbbb cccc',
          reason: '$look at $columns',
        );
      }
    }
  });

  test('shown copy in the source keeps the lines between nodes', () {
    const text = 'Para one\n\n[a]: http://a\n[b]: http://b\n\nPara two\n';
    final doc = MdLayout(MdDoc.parse(text), look: MdLook.source, columns: 80);
    final a = text.indexOf('[a]');
    final defs = MdSelection(a, text.indexOf('http://b') + 8);
    expect(mdCopyShown(doc, defs), '[a]: http://a\n[b]: http://b');
    expect(
      mdCopyShown(doc, MdSelection(a, text.length)),
      '[a]: http://a\n[b]: http://b\n\nPara two',
    );
    expect(mdCopyShown(doc, MdSelection(0, text.length)), text.trimRight());
    const end = 'Para\n\n[a]: http://a';
    final last = MdLayout(MdDoc.parse(end), look: MdLook.source, columns: 80);
    expect(
      mdCopyShown(last, MdSelection(end.indexOf('['), end.length)),
      '[a]: http://a',
    );
  });

  test('markdown copy widens to whole marks', () {
    const text = '**один** два три';
    final doc = layout(text);
    expect(mdCopyMarkdown(doc, const MdSelection(2, 6)), '**один**');
    expect(mdCopyMarkdown(doc, const MdSelection(4, 12)), '**один** два');
    expect(mdCopyMarkdown(doc, const MdSelection(9, 12)), 'два');
  });

  test('markdown copy takes a whole node\'s marks from its start', () {
    const text = '## Раздел\n\n```dart\nx\n```';
    final doc = layout(text);
    expect(mdCopyMarkdown(doc, MdSelection(3, text.indexOf('x') + 1)), text);
  });

  test('a selection through a table copies its frames', () {
    final doc = layout('до\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nпосле');
    expect(
      mdCopyShown(doc, all(doc)),
      [
        'до',
        '',
        '┌─────┬─────┐',
        '│ a   │ b   │',
        '├─────┼─────┤',
        '│ 1   │ 2   │',
        '└─────┴─────┘',
        '',
        'после',
      ].join('\n'),
    );
  });

  // The owner's words of 2026-12-27: «если копирование начинается с |, то
  // и выделять и копировать вместе с |. а если с текста, то выделять
  // и копировать без |».
  group("a quote's bars", () {
    MdLayout framed(String text, {int columns = 40}) => MdLayout(
      MdDoc.parse(text, frames: const [MdFrame(start: 0, mark: '⏺')]),
      look: MdLook.text,
      columns: columns,
    );

    /// What is copied of [text] from [from] on, with the bars and without.
    (String, String) both(MdLayout layout, int from) {
      final to = layout.doc.text.length;
      return (
        mdCopyShown(layout, MdSelection(from, to, on: MdStart.bars)),
        mdCopyShown(layout, MdSelection(from, to)),
      );
    }

    test('go with every line or with none, in a frame too', () {
      const text = '> один\n\n> - два\n> - три';
      for (final doc in [layout(text), framed(text)]) {
        expect(both(doc, 2), (
          '│ один\n\n│ - два\n│ - три',
          'один\n\n- два\n- три',
        ));
      }
    });

    test('of a quote in a quote go together', () {
      expect(both(framed('> > a\n\n> b'), 4), ('│ │ a\n\n│ b', 'a\n\nb'));
    });

    test('stand once before a line the room wraps', () {
      final doc = framed('> один два три четыре', columns: 12);
      expect(doc.lineCount, greaterThan(1));
      expect(both(doc, 2), ('│ один два три четыре', 'один два три четыре'));
      // From the bar of a line wrapped too.
      final from = doc.line(1).sources.firstWhere((source) => source >= 0);
      final rest = doc.doc.text.substring(from);
      expect(both(doc, from), ('│ $rest', rest));
    });

    // The review of task 580: a new width put the start inside a line, and
    // the bars went from the copy, painted on the lines after it still.
    test('stay in the copy at a new width', () {
      final narrow = framed(
        '> one two three four five six seven eight nine ten',
        columns: 14,
      );
      final from = narrow.line(1).sources.firstWhere((source) => source >= 0);
      final to = narrow.doc.text.length;
      final wide = narrow.at(24);
      final starts = [
        for (var i = 0; i < wide.lineCount; i++)
          wide.line(i).sources.firstWhere((source) => source >= 0),
      ];
      expect(starts, isNot(contains(from)), reason: 'the start is inside');
      final rest = '│ ${narrow.doc.text.substring(from)}';
      for (final doc in [narrow, wide]) {
        expect(mdCopyShown(doc, MdSelection(from, to, on: MdStart.bars)), rest);
      }
    });

    // The review of task 580: the line of a lone `>` lost its bar.
    test("go with a quote's blank line", () {
      for (final (text, withBars, without) in [
        ('> one\n\n>\n> - a', '│ one\n\n│\n│ - a', 'one\n\n\n- a'),
        ('> one\n\n>\n\n> two', '│ one\n\n│\n\n│ two', 'one\n\n\n\ntwo'),
      ]) {
        for (final doc in [layout(text), framed(text)]) {
          final (taken, left) = both(doc, 2);
          final lines = [for (final l in taken.split('\n')) l.trimRight()];
          expect(lines.join('\n'), withBars);
          expect(left, without);
          // Not when the selection ends before it.
          final one = MdSelection(2, text.indexOf('one') + 3, on: MdStart.bars);
          expect(mdCopyShown(doc, one), '│ one');
        }
      }
    });

    // The second round of the review of task 580: a blank line was known by
    // its node's start, another line's as well as its own.
    test("of a blank line go by the line's own place", () {
      const broken = '> one\n\n> two  \n>';
      const lone = '> one\n\n>\n\n>\n\n> two';
      const first = '>\n\n> two';
      String copied(MdLayout doc, (int, double) from, (int, double) to) {
        final said = mdCopyShown(
          doc,
          MdSelection(
            mdCaretAt(doc, from.$1, from.$2),
            mdCaretAt(doc, to.$1, to.$2),
            on: mdStartOn(doc.line(from.$1), from.$2),
          ),
        );
        return [for (final l in said.split('\n')) l.trimRight()].join('\n');
      }

      for (final of in [layout, framed]) {
        // The bar, on a line of a frame or of none.
        final doc = of(broken);
        final bar = doc.line(0).bars!.from + 0.5;
        expect(doc.line(3).blankAt, broken.length - 1);
        expect(copied(doc, (0, bar), (2, 40)), '│ one\n\n│ two');
        expect(copied(doc, (0, bar), (3, 40)), '│ one\n\n│ two\n│');

        final two = of(lone);
        expect(copied(two, (4, bar), (6, 40)), '│\n\n│ two');
        expect(copied(two, (2, bar), (6, 40)), '│\n\n│\n\n│ two');
        expect(copied(two, (2, bar), (2, 40)), '│');
        expect(copied(two, (0, bar), (2, bar)), '│ one');
        expect(copied(two, (0, bar + 1.5), (6, 40)), 'one\n\n\n\n\n\ntwo');

        expect(copied(of(first), (0, bar), (2, 40)), '│\n\n│ two');
        expect(copied(of(first), (0, bar + 1.5), (2, 40)), 'two');
      }
    });

    test('are the start of a press on them or left of them', () {
      final line = framed('> a').line(0);
      expect(line.text, '⏺ │ a');
      expect(mdStartOn(line, 1.1), MdStart.bars);
      expect(mdStartOn(line, 2.9), MdStart.bars);
      expect(mdStartOn(line, 3.1), MdStart.words);
      expect(mdStartOn(framed('> a\n\n> b').line(2), 0), MdStart.bars);
    });
  });

  // The owner's words of 2026-12-27, of `⏺` and the other marks: «если
  // выделение начинается с них, то выделать и копировать и вместе с ними,
  // и отступами. если без них - то и без отступов».
  group("a message's mark", () {
    /// Messages of [texts], a mark and a time each.
    MdLayout messages(List<String> texts, {int columns = 40, int room = 0}) {
      final frames = <MdFrame>[];
      var at = 0;
      for (final text in texts) {
        frames.add(MdFrame(start: at, mark: '⏺', aside: '18:55', room: room));
        at += text.length + 2;
      }
      return MdLayout(
        MdDoc.parse(texts.join('\n\n'), frames: frames),
        look: MdLook.text,
        columns: columns,
      );
    }

    /// What is copied of all of [layout] from each start.
    (String, String, String) each(MdLayout layout) {
      String from(MdStart on) =>
          mdCopyShown(layout, MdSelection(0, layout.doc.text.length, on: on));
      return (from(MdStart.words), from(MdStart.bars), from(MdStart.marks));
    }

    test('goes with every message and its indent, or with none', () {
      expect(each(messages(['one\n\nmore', 'two'])), (
        'one\n\nmore\n\ntwo',
        'one\n\nmore\n\ntwo',
        '⏺ one\n\n  more\n\n⏺ two',
      ));
    });

    test('takes the bars of a quote with it, and no bar takes it', () {
      expect(each(messages(['a\n\n> b', '> c'])), (
        'a\n\nb\n\nc',
        'a\n\n│ b\n\n│ c',
        '⏺ a\n\n  │ b\n\n⏺ │ c',
      ));
    });

    test('leaves the markers and the indents of a list to the text', () {
      expect(each(messages(['a\n\n- b\n  - c', '1. d'])), (
        'a\n\n- b\n  - c\n\n1. d',
        'a\n\n- b\n  - c\n\n1. d',
        '⏺ a\n\n  - b\n    - c\n\n⏺ 1. d',
      ));
    });

    test('leaves the common indent of code out', () {
      final (words, _, marks) = each(messages(['a\n\n```\n  b\n\n    c\n```']));
      expect(words, 'a\n\nb\n\n  c');
      expect(marks, '⏺ a\n\n  b\n\n    c');
    });

    test('goes with a table, whose time stays out', () {
      final (words, _, marks) = each(messages(['| abc |\n|---|\n| b |', 'c']));
      expect(words, '┌─────┐\n│ abc │\n├─────┤\n│ b   │\n└─────┘\n\nc');
      expect(
        marks,
        '⏺ ┌─────┐\n  │ abc │\n  ├─────┤\n  │ b   │\n  └─────┘\n\n⏺ c',
      );
    });

    test('goes from its line over the room for pictures', () {
      final doc = messages(['one', 'two'], room: 2);
      expect(doc.line(0).text, startsWith('⏺ '));
      final (words, _, marks) = each(doc);
      expect(words, isNot(contains('⏺')));
      expect(words, isNot(contains('18:55')));
      expect('⏺'.allMatches(marks), hasLength(2));
      expect(marks, startsWith('⏺'));
      expect(marks, isNot(contains('18:55')));
    });

    test('is copied with no lines of the room for pictures', () {
      final (words, bars, marks) = each(messages(['one', 'two'], room: 3));
      expect(words, 'one\n\ntwo');
      expect(bars, 'one\n\ntwo');
      expect(marks, '⏺ \n  one\n\n⏺ \n  two');
    });

    test('over the room for pictures starts its own message, not the one '
        'before', () {
      const table = '| a |\n|---|\n| b |';
      final doc = messages([table, 'two'], room: 3);
      final two = doc.doc.text.indexOf('two');
      final head = [
        for (var i = 0; i < doc.lineCount; i++)
          if (doc.line(i).text.startsWith('⏺')) i,
      ].last;
      for (var line = head; line < head + 3; line++) {
        for (final column in [0.5, 1.5, 30.0]) {
          expect(mdCaretAt(doc, line, column), two, reason: '$line $column');
        }
      }
      final selection = mdWholeTables(
        doc.doc,
        MdSelection(
          mdCaretAt(doc, head, 0.5),
          doc.doc.text.length,
          on: mdStartOn(doc.line(head), 0.5),
        ),
      );
      expect(mdCopyShown(doc, selection), '⏺ \n  two');
      // Dragged down to the picture, the message before is all there is.
      expect(
        mdCopyShown(doc, mdWholeTables(doc.doc, MdSelection(0, two))),
        isNot(contains('two')),
      );
    });

    test('stands once before a line the room wraps', () {
      final doc = messages(['one two three four five'], columns: 16);
      expect(doc.lineCount, greaterThan(1));
      expect(each(doc).$3, '⏺ one two three four five');
    });

    test('is the start of a press on it, not beside it nor under it', () {
      final doc = messages(['one\n\nmore']);
      expect(mdStartOn(doc.line(0), 0.9), MdStart.marks);
      expect(mdStartOn(doc.line(0), 1.1), MdStart.words);
      expect(mdStartOn(doc.line(2), 0), MdStart.words);
      expect(mdStartOn(messages(['> a']).line(0), 0.5), MdStart.marks);
    });

    // What is painted is what is copied: a wrap's lead alone is not, as the
    // copy joins it to the line before.
    test('and all else is painted as it is copied', () {
      final doc = messages([
        'a\n\n- b\n  - c\n\n> d\n>\n> - e',
        '| f |\n|---|\n| g |',
        '- h\n\n  ```\n  i\n\n    j\n  ```',
      ]);
      for (final on in MdStart.values) {
        for (final (from, to) in [(0, doc.doc.text.length), (0, 9), (6, 30)]) {
          final selection = mdWholeTables(
            doc.doc,
            MdSelection(from, to, on: on),
          );
          final indents = mdCommonIndents(doc, selection);
          int? before;
          final painted = StringBuffer();
          for (var i = 0; i < doc.lineCount; i++) {
            final taken = mdTaken(doc, i, selection, indents, before);
            before = taken.before;
            for (var u = 0; u < taken.units.length; u++) {
              if (taken.units[u]) painted.write(doc.line(i).text[u]);
            }
          }
          expect(
            mdCopyShown(doc, selection).replaceAll('\n', ''),
            '$painted',
            reason: '$selection',
          );
        }
      }
    });
  });

  test('a selection keeps its text at a new width', () {
    const text = 'один два три четыре';
    final wide = layout(text);
    const selection = MdSelection(5, 12);
    expect(mdCopyShown(wide, selection), 'два три');
    expect(mdCopyShown(wide.at(5), selection), 'два три');
  });

  test('a caret stands by the half of a character pressed', () {
    final doc = layout('**ab** c');
    expect(mdCaretAt(doc, 0, 0.2), 2);
    expect(mdCaretAt(doc, 0, 0.7), 3);
    expect(mdCaretAt(doc, 0, 1.2), 3);
    expect(mdCaretAt(doc, 0, 40), 8);
    final item = layout('- a\n  b');
    expect(mdCaretAt(item, 0, 0.2), 0);
  });

  test('a word and a node around a caret', () {
    final doc = layout('a\n\n**один** два');
    expect(mdWordAt(doc, 5), const MdSelection(5, 9));
    expect(mdNodeAround(doc, 5), MdSelection(3, doc.doc.text.length));
  });

  // A line across a table has no characters of its own: it goes with a
  // selection only when the selection goes on past it. A row's last word
  // took the rule under it into the copy, a header's the header's rule, a
  // table's last word its bottom (review of the owner's task 91).
  group('a line across a table in a selection', () {
    const text =
        '| Задача | Что сделано |\n'
        '|---|---|\n'
        '| #91 | таблица |\n'
        '| #296 | Беседа всегда на диске |\n'
        '| #299 | страница |';
    // At 24 columns #296 wraps, and rules stand between the body rows.
    final doc = layout(text, columns: 24);
    MdSelection word(String word) {
      final at = text.indexOf(word);
      return MdSelection(at, at + word.length);
    }

    test("a row's last word takes no rule under it", () {
      final copied = mdCopyShown(doc, word('таблица'));
      expect(copied, contains('таблица'));
      expect(copied, isNot(contains('├')));
    });

    test("a header's last word takes no rule under it", () {
      final copied = mdCopyShown(doc, word('сделано'));
      expect(copied, contains('сделано'));
      expect(copied, isNot(contains('├')));
    });

    test("a table's last word takes no bottom", () {
      final copied = mdCopyShown(doc, word('страница'));
      expect(copied, contains('страница'));
      expect(copied, isNot(contains('└')));
    });

    test('two rows take the rule between them', () {
      final from = text.indexOf('таблица');
      final copied = mdCopyShown(
        doc,
        MdSelection(from, text.indexOf('#296') + 4),
      );
      expect(copied.split('\n'), hasLength(3));
      expect(copied.split('\n')[1], startsWith('├'));
    });

    test('the whole table takes every line across', () {
      final copied = mdCopyShown(doc, all(doc)).split('\n');
      expect(copied.first, startsWith('┌'));
      expect(copied.last, startsWith('└'));
      expect(copied.where((line) => line.startsWith('├')), hasLength(3));
    });

    // The source look is as it was: its `|---|` is text, and a selection
    // from the header to the first row's start takes it (requirement 6;
    // review of task 91).
    test('the source look keeps the delimiter row', () {
      final source = MdLayout(
        MdDoc.parse(text),
        look: MdLook.source,
        columns: 80,
      );
      final copied = mdCopyShown(source, MdSelection(0, text.indexOf('| #91')));
      expect(copied.split('\n'), hasLength(2));
      expect(copied.split('\n').last, startsWith('|---'));
    });
  });
}
