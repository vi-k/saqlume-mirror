import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/markdown/md_layout.dart';

/// A task's number written `#N` as a link the page's Markdown makes
/// ([MdNumberLinks]): «оставить ссылкой, но выводить только в виде #NNN»
/// (the owner's task 159, 2026-12-06). Read where the prose is told from
/// code and other links, so a number in them stays theirs (codex's reviews
/// of task 159).
void main() {
  const known = {3, 12};
  const routines = {'check-mail', 'whats-new'};
  final numbers = MdNumberLinks(
    (number) => known.contains(number) ? 'task:$number' : null,
    routine: (key) => routines.contains(key) ? 'routine:$key' : null,
    key: known,
  );

  /// The links of [text] read with [numbers], each as its words → address.
  List<String> links(String text) {
    final doc = MdDoc.parse(text, numbers: numbers);
    return [
      for (var node = 0; node < doc.nodes.length; node++)
        for (final run in mdRuns(doc, node))
          if (run.target case final target?) '${run.text} → $target',
    ];
  }

  /// The visible text of [text]'s first node.
  String shown(String text) => mdRuns(
    MdDoc.parse(text, numbers: numbers),
    0,
  ).map((run) => run.text).join();

  test('a number becomes a link to its task, the number alone', () {
    expect(links('see #12 now'), ['#12 → task:12']);
    expect(shown('see #12 now'), 'see #12 now');
    expect(links('(#12), #3.'), ['#12 → task:12', '#3 → task:3']);
    expect(links('«#12» "#3" —#12'), [
      '#12 → task:12',
      '#3 → task:3',
      '#12 → task:12',
    ]);
    // In bold, in a heading, in a list's item, in a quote.
    expect(links('**#12**'), ['#12 → task:12']);
    expect(links('## #12'), ['#12 → task:12']);
    expect(links('- #12'), ['#12 → task:12']);
    expect(links('> #12'), ['#12 → task:12']);
  });

  test('a number the page is not told of stays words', () {
    expect(links('see #7'), isEmpty);
    expect(links('see #9223372036854775808'), isEmpty);
    expect(MdDoc.parse('see #12').numbers, isNull);
    expect(
      [for (final run in mdRuns(MdDoc.parse('see #12'), 0)) run.target],
      [null],
    );
  });

  test('a number inside a word, with a zero first, or before a letter '
      'stays', () {
    for (final text in ['a#12', '#012', '#12a', 'x/#12', '##12', 'a_#12']) {
      expect(links(text), isEmpty, reason: text);
    }
  });

  // «в TT-3342 номера задач вывелись в Беседу без ссылок» (the owner,
  // 2026-12-26): that session wrote most of its numbers in backticks.
  test('a code span that is a number whole is its link, drawn as one', () {
    expect(links('run `#12` here'), ['#12 → task:12']);
    expect(shown('run `#12` here'), 'run #12 here');
    expect(links('**`#12`** (`#3`)'), ['#12 → task:12', '#3 → task:3']);
    expect(links('| a |\n|---|\n| b |\n\n- `#12`'), ['#12 → task:12']);
    final run = mdRuns(
      MdDoc.parse('`#12`', numbers: numbers),
      0,
    ).single;
    expect(run.ink & MdInk.link, isNot(0));
    expect(run.ink & MdInk.code, 0);
    // A Markdown copy takes the backticks still.
    expect(run.wraps, [(start: 0, end: 5)]);
  });

  test('code stays code', () {
    for (final text in [
      '`#7`',
      '`see #12`',
      '`#12, #3`',
      '`#12a`',
      '`#012`',
      '` #12  `',
      '`a#12`',
    ]) {
      expect(links(text), isEmpty, reason: text);
    }
    expect(
      mdRuns(MdDoc.parse('`#7`', numbers: numbers), 0).single.ink & MdInk.code,
      isNot(0),
    );
    expect(links('[`#12`](x)'), ['#12 → x']);
    expect(links('<!-- `#12` -->'), isEmpty);
    expect(links('```\n#12\n```\n\n#12'), ['#12 → task:12']);
    expect(links('~~~\n#12\n~~~'), isEmpty);
    // A bracket in code inside another link's words: the code is shown as
    // written (finding 1 of the second review).
    const example = '[пример `array[0] #12`](https://target)';
    expect(links(example), [
      'пример  → https://target',
      'array[0] #12 → https://target',
    ]);
  });

  test("a number in another link is that link's", () {
    expect(links('[see](#12)'), ['see → #12']);
    expect(links('[#12](x)'), ['#12 → x']);
    expect(links('<http://a/#12>'), ['http://a/#12 → http://a/#12']);
    expect(links('[#12][t]\n\n[t]: https://x'), ['#12 → https://x']);
    expect(links('[#12][]\n\n[#12]: y'), ['#12 → y']);
    expect(links('see [#12]\n\n[#12]: y'), ['#12 → y']);
    // Its words over two lines, a bracket inside them (finding 3).
    expect(links('[обсудили\n#12][t]\n\n[t]: https://x'), [
      'обсудили #12 → https://x',
    ]);
    expect(links('[из [заметки] про #12][t]\n\n[t]: https://x'), [
      'из [заметки] про #12 → https://x',
    ]);
    // A definition in another entry of the page (finding 6).
    expect(links('см. [#12]\n\nещё\n\n[#12]: https://x'), ['#12 → https://x']);
  });

  test('a bracket no definition names is words: its numbers link', () {
    expect(links('see [#12]'), ['#12 → task:12']);
    expect(shown('see [#12]'), 'see [#12]');
    // Two together, as a link by a label no definition has (finding 5).
    expect(links('[#12][#3]'), ['#12 → task:12', '#3 → task:3']);
    expect(links('[#12][]'), ['#12 → task:12']);
  });

  // «[Image #6] - в ленте задачи вставляется ссылка на задачу #6» (the
  // owner, 2026-12-17, task 401): the mark's number is the picture's.
  test("the number of a picture's or a paste's mark is no task's", () {
    expect(links('[Image #12]'), isEmpty);
    expect(shown('[Image #12] see'), '[Image #12] see');
    expect(
      links('**[Image #12]** [Image #3] и [Pasted text #12 +5 lines]'),
      isEmpty,
    );
    expect(links('[Image #12] - see #12, as on [Image #3]'), ['#12 → task:12']);
    // Words of their own in brackets, and a mark never closed.
    expect(links('[Images #12] [see Image #12] [Image #12'), [
      '#12 → task:12',
      '#12 → task:12',
      '#12 → task:12',
    ]);
  });

  test('a line like a definition that is none is words (finding 2)', () {
    expect(links('[status]: см. #12'), ['#12 → task:12']);
  });

  test('an address written bare stays whole', () {
    expect(links('see https://example.org/?ref=#12 and #12'), [
      'https://example.org/?ref=#12 → https://example.org/?ref=#12',
      '#12 → task:12',
    ]);
    // In capitals, right after a quote's mark (finding 7).
    expect(links('HTTPS://x.org/?ref=#12'), [
      'HTTPS://x.org/?ref=#12 → HTTPS://x.org/?ref=#12',
    ]);
    expect(links('>https://site.org/?q=#12'), [
      'https://site.org/?q=#12 → https://site.org/?q=#12',
    ]);
    // After a `[` GFM sees no address, and the number is still the
    // address's, not a task's (finding 7 of the delta's review).
    expect(links('[https://site.org/?q=#12]'), isEmpty);
    expect(links('[www.site.org/#12] #3'), ['#3 → task:3']);
    expect(links('see [#12] and (#3)'), ['#12 → task:12', '#3 → task:3']);
  });

  test('a title written after the number stays words, out of the link', () {
    expect(links('#12 Fix the heading'), ['#12 → task:12']);
  });

  test('a number written escaped stays words', () {
    expect(links(r'see \#12 and #3'), ['#3 → task:3']);
    expect(shown(r'see \#12'), 'see #12');
    expect(links(r'see \\#12'), ['#12 → task:12']);
  });

  test('raw HTML stays as written, its numbers too', () {
    expect(links('a <!--#12--> b'), isEmpty);
    expect(shown('a <!--#12--> b'), 'a <!--#12--> b');
    expect(links('<!--\n#12\n--> #3'), ['#3 → task:3']);
    // The attribute is the tag's; the words between the tags are prose.
    expect(links('<a href="#12">#3</a>'), ['#3 → task:3']);
    expect(shown('<a href="#12">#3</a>'), '<a href="#12">#3</a>');
    expect(links("<span title='see #12' data-x=#3>"), isEmpty);
    expect(links('<?php #12 ?> <!DOCTYPE #12> <![CDATA[#12]]>'), isEmpty);
    // A `<` that opens no tag is a sign, and the number after it prose.
    expect(links('a < #12 > b'), ['#12 → task:12']);
    expect(links('a <#12> b'), ['#12 → task:12']);
    expect(links('a <b #12> c'), ['#12 → task:12']);
    // A no-break space opens no tag in CommonMark (codex's review of task
    // 159's backlog, finding 6).
    expect(links('<a href="#12">'), ['#12 → task:12']);
  });

  test("raw HTML's own address is no link either (finding 5)", () {
    expect(links('<!-- see https://example.org #12 -->'), isEmpty);
    expect(links('<span title="see https://site.org">#12</span>'), [
      '#12 → task:12',
    ]);
    // Prose beside the HTML keeps its address.
    expect(links('<b>x</b> https://site.org'), [
      'https://site.org → https://site.org',
    ]);
  });

  test('a comment that blank lines cut stays whole (finding 6)', () {
    expect(links('<!-- start\n\n#12\n\n-->\n\n#3'), ['#3 → task:3']);
    // A page told no numbers reads it as before.
    expect(MdDoc.parse('<!-- start\n\n#12\n\n-->').numbers, isNull);
  });

  test("an address's end is the text's, not a run's (finding 4)", () {
    // A tag's attribute, or a bracket, ends the address before the number.
    expect(links('<a href="https://site.org">#12</a>'), ['#12 → task:12']);
    expect(links('[https://site.org],(#12)'), ['#12 → task:12']);
    // A mark inside the address cuts it into runs, not out of the address.
    expect(links('[https://site.org/~~old~~?q=#12]'), isEmpty);
  });

  test('only where the page says a number links', () {
    final text = 'mine #12\n\ntheirs #12';
    final where = text.indexOf('theirs');
    final doc = MdDoc.parse(
      text,
      numbers: MdNumberLinks(
        (number) => 'task:$number',
        key: 1,
        at: (source) => source >= where,
      ),
    );
    expect(
      [
        for (var node = 0; node < doc.nodes.length; node++)
          for (final run in mdRuns(doc, node))
            if (run.target != null) (node, run.text),
      ],
      [(1, '#12')],
    );
  });

  // As the grid draws it: the layout's cells read with the doc's numbers
  // (codex's review of task 159, finding 3).
  test("a table's cell drawn links its numbers", () {
    final layout = MdLayout(
      MdDoc.parse('| a |\n|---|\n| see #12 |', numbers: numbers),
      look: MdLook.text,
      columns: 40,
    );
    final line = [for (var i = 0; i < layout.lineCount; i++) layout.line(i)]
        .singleWhere((line) => line.text.contains('see #12'));
    final at = line.text.indexOf('#12');
    expect(line.inks[at] & MdInk.link, MdInk.link);
    expect(line.inks[at - 2] & MdInk.link, 0);
  });

  test("a table's cell links its numbers too", () {
    final runs = mdInlineRuns(
      'see #12',
      List.generate(7, (i) => i),
      numbers: numbers,
    );
    expect(
      [for (final run in runs) (run.text, run.target)],
      [('see ', null), ('#12', 'task:12')],
    );
  });

  test('two are equal by their keys', () {
    expect(
      MdNumberLinks((_) => null, key: 1),
      MdNumberLinks((_) => 'x', key: 1),
    );
    expect(
      MdNumberLinks((_) => null, key: 1),
      isNot(MdNumberLinks((_) => null, key: 2)),
    );
  });

  // Task 426: a routine's key written `@check-mail`.
  group('a routine\'s key', () {
    test('becomes a link to its routine, in the order written', () {
      expect(links('see @check-mail now'), [
        '@check-mail → routine:check-mail',
      ]);
      expect(links('#12 and @whats-new.'), [
        '#12 → task:12',
        '@whats-new → routine:whats-new',
      ]);
      expect(links('(@check-mail), «@whats-new»'), [
        '@check-mail → routine:check-mail',
        '@whats-new → routine:whats-new',
      ]);
      expect(links('**@check-mail**'), ['@check-mail → routine:check-mail']);
      expect(links('`@check-mail`'), ['@check-mail → routine:check-mail']);
    });

    test('a key the tracker has not, an @-word, mail and a path stay '
        'words', () {
      expect(links('ask @claude and @here'), isEmpty);
      expect(links('write to me@check-mail.com'), isEmpty);
      expect(links('me@check-mail'), isEmpty);
      expect(links('~/dev/@check-mail/a'), isEmpty);
      expect(links('@check-mail/a'), isEmpty);
      expect(links('@check-mail.com'), isEmpty);
      expect(links('@check-mailer'), isEmpty);
      expect(links('@check-mail-2'), isEmpty);
      expect(links('`run @check-mail`'), isEmpty);
      expect(links('`@check-mailer`'), isEmpty);
      expect(links('[x](@check-mail)'), ['x → @check-mail']);
    });

    test('a page told of no routines links none', () {
      final doc = MdDoc.parse(
        'see @check-mail',
        numbers: MdNumberLinks((_) => null, key: 1),
      );
      expect([for (final run in mdRuns(doc, 0)) run.target], [null]);
    });
  });
}
