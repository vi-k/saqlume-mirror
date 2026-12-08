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

  test('shown copy joins a cut word without a space', () {
    final doc = layout('абвгдеёжз', columns: 4);
    expect(mdCopyShown(doc, all(doc)), 'абвгдеёжз');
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
}
