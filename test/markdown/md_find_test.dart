import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_find.dart';
import 'package:saqlume/markdown/md_inline.dart' show MdRange;

void main() {
  List<String> found(String text, String query, {MdLook look = MdLook.text}) {
    final doc = MdDoc.parse(text);
    return [
      for (final range in mdFind(doc, look, query))
        text.substring(range.start, range.end),
    ];
  }

  test('a search going up stops first at the last match at its place or '
      'before it, round to the last of all', () {
    const List<MdRange> found = [
      (start: 10, end: 12),
      (start: 20, end: 22),
      (start: 30, end: 32),
    ];
    expect(mdFoundUpFrom(found, 25), 1);
    expect(mdFoundUpFrom(found, 20), 1);
    expect(mdFoundUpFrom(found, 99), 2);
    expect(mdFoundUpFrom(found, 9), 2);
    expect(mdFoundUpFrom(const [], 9), isNull);
  });

  test('finds every place, case not told apart', () {
    expect(found('Alpha beta ALPHA\n\nalpha', 'alpha'), [
      'Alpha',
      'ALPHA',
      'alpha',
    ]);
  });

  test('the text look reads past the marks', () {
    expect(found('one **two** three', 'one two three'), ['one **two** three']);
    expect(found('see [the docs](https://x.org/docs)', 'x.org'), isEmpty);
    expect(found('# Heading', '#'), isEmpty);
  });

  test('the source look reads the marks', () {
    expect(found('one **two**', '**two', look: MdLook.source), ['**two']);
    expect(found('# Heading', '# h', look: MdLook.source), ['# H']);
  });

  test('a soft break is a space; a match stays in its node', () {
    expect(found('one\ntwo', 'one two'), ['one\ntwo']);
    expect(found('one\n\ntwo', 'one two'), isEmpty);
  });

  test('a table cell is searched on its own', () {
    const table = '| a | b |\n|---|---|\n| left | right |\n';
    expect(found(table, 'right'), ['right']);
    expect(found(table, 'left right'), isEmpty);
    expect(found(table, 'a'), ['a']);
  });

  test('code is searched as written', () {
    expect(found('```\nfoo(bar)\n```', 'o(b'), ['o(b']);
  });

  test('a lowercase longer than its letter keeps the places', () {
    final text = 'İx then x';
    expect(found(text, 'x'), ['x', 'x']);
  });

  test('mdFoundAt and mdFoundFrom', () {
    const found = [(start: 2, end: 4), (start: 10, end: 12)];
    expect(mdFoundAt(found, 1), isNull);
    expect(mdFoundAt(found, 2), 0);
    expect(mdFoundAt(found, 3), 0);
    expect(mdFoundAt(found, 4), isNull);
    expect(mdFoundAt(found, 11), 1);
    expect(mdFoundFrom(found, 0), 0);
    expect(mdFoundFrom(found, 3), 1);
    expect(mdFoundFrom(found, 10), 1);
    expect(mdFoundFrom(found, 11), 0);
    expect(mdFoundFrom(const [], 0), isNull);
  });
}
