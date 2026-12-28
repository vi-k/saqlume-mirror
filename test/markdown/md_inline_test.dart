import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_inline.dart';

void main() {
  /// The runs of [text]'s first node.
  List<MdRun> runs(String text) => mdRuns(MdDoc.parse(text), 0);

  String shown(String text) => runs(text).map((run) => run.text).join();

  /// The ink of the run holding [word].
  int inkOf(List<MdRun> runs, String word) =>
      runs.firstWhere((run) => run.text.contains(word)).ink;

  test('marks go, their words keep their ink', () {
    final all = runs('a **b** *c* ~~d~~ `e`');
    expect(all.map((run) => run.text).join(), 'a b c d e');
    expect(inkOf(all, 'b'), MdInk.bold);
    expect(inkOf(all, 'c'), MdInk.italic);
    expect(inkOf(all, 'd'), MdInk.strike);
    expect(inkOf(all, 'e'), MdInk.code);
    expect(inkOf(all, 'a'), 0);
  });

  test('what is no mark stays', () {
    for (final text in [
      '2*3*4',
      'snake_case_name',
      'a * b',
      '**open',
      '`not closed',
      'a ~ b ~ c',
      'x_1 and y_2',
    ]) {
      expect(shown(text), text, reason: text);
      expect(runs(text).every((run) => run.ink == 0), isTrue, reason: text);
    }
  });

  test('paths, addresses and file names stay as written', () {
    for (final text in [
      'Created pkg/__init__.py and src/__tests__/a.test.ts',
      'https://example.com/_private_/x',
      'https://x.io/a*b*c',
      'see __init__.py, then __main__.py.',
      'all *.md and *.dart files',
      'file_*.dart',
      '(lib/_x_/a.dart)',
    ]) {
      expect(shown(text), text, reason: text);
    }
  });

  test('marks around a path or a file name still mark', () {
    final all = runs('**src/a_b_c.dart**, *README.md* and _pkg/x_');
    expect(
      all.map((run) => run.text).join(),
      'src/a_b_c.dart, README.md and pkg/x',
    );
    expect(inkOf(all, 'src/'), MdInk.bold);
    expect(inkOf(all, 'README'), MdInk.italic);
    expect(inkOf(all, 'pkg/'), MdInk.italic);
  });

  test('emphasis nests and counts by threes', () {
    final all = runs('***a** b*');
    expect(all.map((run) => run.text).join(), 'a b');
    expect(inkOf(all, 'a'), MdInk.bold | MdInk.italic);
    expect(inkOf(all, 'b'), MdInk.italic);
    expect(shown('_a_b'), '_a_b');
    expect(shown('*a**b*'), 'a**b');
  });

  test('emphasis crosses a soft break', () {
    final all = runs('*a\nb*');
    expect(all.map((run) => run.text).join(), 'a b');
    expect(all.every((run) => run.ink == MdInk.italic), isTrue);
  });

  test('a hard break is a line break', () {
    expect(shown('a  \nb'), 'a\nb');
    expect(shown('a\\\nb'), 'a\nb');
    expect(shown('a \nb'), 'a b');
    expect(shown('a  '), 'a');
  });

  test('a link shows its words and keeps its address', () {
    const text = '[t](/p "x") z';
    final all = runs(text);
    expect(all.map((run) => run.text).join(), 't z');
    final link = all.first;
    expect(link.ink, MdInk.link);
    expect(link.target, '/p');
    expect(
      text.substring(link.wraps.first.start, link.wraps.first.end),
      '[t](/p "x")',
    );
    expect(all.last.target, isNull);
  });

  test('a link holds its emphasis inside', () {
    final all = runs('[**t** u](a)');
    expect(all.map((run) => run.text).join(), 't u');
    expect(inkOf(all, 't'), MdInk.link | MdInk.bold);
    expect(all.every((run) => run.target == 'a'), isTrue);
    final t = all.first;
    expect(t.wraps, hasLength(2));
    expect((t.wraps[0].start, t.wraps[0].end), (1, 6));
  });

  test('a reference link reads its definition', () {
    final doc = MdDoc.parse('[t][r], [R][], [r] and [none]\n\n[r]: /p');
    final all = mdRuns(doc, 0);
    expect(all.map((run) => run.text).join(), 't, R, r and [none]');
    expect(
      [
        for (final run in all)
          if (run.target != null) run.target,
      ],
      ['/p', '/p', '/p'],
    );
  });

  test('an autolink shows its address', () {
    final all = runs('see <https://a.b/c>');
    expect(all.map((run) => run.text).join(), 'see https://a.b/c');
    expect(all.last.target, 'https://a.b/c');
    expect(all.last.ink, MdInk.link);
  });

  // As GFM's extended autolinks, which Claude Code shows as links in the
  // console: «посмотри, как в claude выводятся ссылки. сделай также
  // в истории и сводке» (the owner, 2026-11-13).
  test('an address written bare is a link, the stops after it are not', () {
    List<(String, String?)> links(String text) => [
      for (final run in runs(text))
        if (run.ink & MdInk.link != 0) (run.text, run.target),
    ];
    expect(links('see https://a.b/c.'), [('https://a.b/c', 'https://a.b/c')]);
    expect(links('(see https://a.b/c_(d)), then'), [
      ('https://a.b/c_(d)', 'https://a.b/c_(d)'),
    ]);
    expect(links('at www.a.b/c?, http://x.y:8080/z!'), [
      ('www.a.b/c', 'http://www.a.b/c'),
      ('http://x.y:8080/z', 'http://x.y:8080/z'),
    ]);
    expect(links('**https://a.b** and https://a.b&amp;'), [
      ('https://a.b', 'https://a.b'),
      ('https://a.b', 'https://a.b'),
    ]);
    expect(inkOf(runs('**https://a.b** x'), 'a.b'), MdInk.bold | MdInk.link);
    // Not an address: a word before it, a scheme alone, code, a link's own.
    expect(links('xhttps://a.b'), isEmpty);
    expect(links('https:// and www.'), isEmpty);
    // A code span that is an address whole is a link, as Claude Code's:
    // «в истории ничего не подчеркивается» (the owner, 2026-11-13).
    expect(links('see `https://a.b/c?d=1`.'), [
      ('https://a.b/c?d=1', 'https://a.b/c?d=1'),
    ]);
    expect(
      inkOf(runs('`https://a.b`'), 'https://a.b'),
      MdInk.code | MdInk.link,
    );
    // Not one: more than the address, `www.`, another scheme, a link's own.
    expect(links('`see https://a.b`'), isEmpty);
    expect(links('`www.a.b`'), isEmpty);
    expect(links('`file:///a`'), isEmpty);
    expect(links('[`https://a.b`](https://c.d)'), [
      ('https://a.b', 'https://c.d'),
    ]);
    expect(links('[t](https://a.b) <https://c.d>'), [
      ('t', 'https://a.b'),
      ('https://c.d', 'https://c.d'),
    ]);
    final all = runs('a https://a.b/_c_/d b');
    expect(all.map((run) => run.text).join(), 'a https://a.b/_c_/d b');
    expect([for (final run in all) run.sources.length], [2, 17, 2]);
    expect(all[1].sources.first, 2);
  });

  test('an image shows its alt', () {
    final all = runs('![картинка](a.png)');
    expect(all.map((run) => run.text).join(), 'картинка');
    expect(all.single.ink, MdInk.link);
    expect(all.single.target, 'a.png');
  });

  // Task 517: a badge's address was its picture's, `target ??= target` of
  // the bracket closed first.
  test('a picture in a link leads where the link does', () {
    final all = runs('[![build](b.svg)](https://ci.dev) and ![x](y.png)');
    expect(all.first.text, 'build');
    expect(all.first.target, 'https://ci.dev');
    expect(all.first.picture, 'b.svg');
    expect(all.last.target, 'y.png');
    expect(all.last.picture, 'y.png');
    expect(runs('[t](u)').single.picture, isNull);
    // An address of the link's own words stays theirs.
    final inner = runs('[![a](p.png) <https://c.d>](u)');
    expect(inner.last.target, 'https://c.d');
  });

  test('a picture without a caption is its file name, asked for', () {
    List<MdRun> pictured(String text) =>
        mdRuns(MdDoc.parse(text, pictures: true), 0);
    void name(String text, String shown, {String? target}) {
      final run = pictured(text).single;
      expect(run.text, shown, reason: text);
      expect(run.standIn, isTrue, reason: text);
      expect(
        [for (final at in run.sources) text[at]].join(),
        shown,
        reason: 'each unit at its place in $text',
      );
      if (target != null) expect(run.target, target, reason: text);
    }

    name('![](docs/shots/a.png)', 'a.png', target: 'docs/shots/a.png');
    name('![ ](a.png "title")', 'a.png');
    name('![](<my shots/a b.png>)', 'a b.png', target: 'my shots/a b.png');
    name('[![](img/b.svg)](https://ci.dev)', 'b.svg', target: 'https://ci.dev');
    name('![](data:image/png;base64,AAAA/BB)', 'data:image/png');
    name('![](https://x.dev/y/)', 'y');
    name('![][shot]\n\n[shot]: a.png', 'shot', target: 'a.png');
    expect(pictured('![cap](a.png)').single.standIn, isFalse);
    expect(pictured('![]()'), isEmpty);
    expect(runs('![](a.png)'), isEmpty, reason: 'only where asked for');
  });

  test('escapes lose their backslash', () {
    final all = runs(r'\*a\*');
    expect(all.map((run) => run.text).join(), '*a*');
    expect(all.single.sources, [1, 2, 4]);
  });

  test('each unit knows its source', () {
    expect(runs('**b**').single.sources, [2]);
    final soft = runs('a\n  b');
    expect(soft.single.text, 'a b');
    expect(soft.single.sources, [0, 1, 4]);
  });

  test('a code span keeps its inside as written', () {
    final all = runs('`` a*b*`c ``');
    expect(all.single.text, 'a*b*`c');
    expect(all.single.ink, MdInk.code);
  });

  test('a heading is inked a heading', () {
    final all = runs('## a *b*');
    expect(all.map((run) => run.text).join(), 'a b');
    expect(inkOf(all, 'a'), MdInk.heading);
    expect(inkOf(all, 'b'), MdInk.heading | MdInk.italic);
  });

  test('code keeps its lines as written', () {
    final doc = MdDoc.parse('```\n*a*\n  b\n```');
    final all = mdRuns(doc, 0);
    expect(all.map((run) => run.text).join(), '*a*\n  b');
    expect(all.every((run) => run.ink == MdInk.codeBlock), isTrue);
  });

  test('runs are kept by the doc', () {
    final doc = MdDoc.parse('a *b*');
    expect(identical(mdRuns(doc, 0), mdRuns(doc, 0)), isTrue);
  });

  test('mdPlain', () {
    expect(mdPlain('**a** [b](c)'), 'a b');
    expect(mdPlain(r'a \| b'), 'a | b');
  });
}
