import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:saqlume/changes/task_changes.dart' show ChangesNear;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_ansi.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/markdown/md_layout.dart';
import 'package:saqlume/tracker/tracker_folds.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_page.dart';

void main() {
  final words = lookupAppLocalizations(const Locale('en'));

  TrackerTask task(
    List<TrackerEntry> entries, {
    int read = 0,
    bool duplicate = false,
    bool headerBroken = false,
    List<String> files = const [],
    bool routine = false,
  }) => TrackerTask.fromJson({
    'item': {
      'number': 13,
      'folder': '13-feed',
      'is_epic': false,
      'epic': null,
      'title': 'The feed',
      'status': 'open',
      'order': 1024,
      'created': '2026-11-19T15:40:00+05:00',
      'closed': null,
      'entries': entries.length,
      'images': 0,
      'header_broken': headerBroken,
      'duplicate': duplicate,
      'is_routine': routine,
    },
    'folder': '/p/.saqlume/tracker/13-feed',
    'body': '',
    'entries': [
      for (final entry in entries)
        {
          'at': entry.at,
          'author': entry.author,
          'text': entry.text,
          'edited': entry.edited,
          'foreign': entry.foreign,
          'typed': entry.typed,
          'sent': entry.sent,
          'seen': entry.seen,
        },
    ],
    'files': files,
    'read': read,
  });

  TrackerEntry said(String author, String text, {String at = '15:10'}) =>
      TrackerEntry(at: '2026-11-19 $at', author: author, text: text);

  TrackerPage page(
    TrackerTask of, {
    int columns = 40,
    int rows = 3,
    Set<int> unfolded = const {},
    bool opened = false,
  }) => trackerPage(
    of,
    words: words,
    columns: columns,
    pictureRows: (_, _) => rows,
    when: (at) => at.substring(11),
    unfolded: unfolded,
    // Every row and card open: what the entries themselves say.
    opened: {if (opened) ...of.entries.map(trackerFoldKey)},
  );

  List<String> drawn(TrackerPage page, {int columns = 40}) {
    final layout = MdLayout(
      MdDoc.parse(page.text, frames: page.frames),
      look: MdLook.text,
      columns: columns,
    );
    return [
      for (var i = 0; i < layout.lineCount; i++)
        layout.line(i).text.trimRight(),
    ];
  }

  // Task 646.
  group('quotes of the feed', () {
    test('take the words of the entries and nothing the page adds', () {
      final shown = page(
        task(
          [
            said('owner', 'Какой **цвет**?\n\n![](img-1.png)'),
            said('session a', 'Синий.', at: '15:12'),
            said(
              'owner',
              '> 2026-11-19 15:12 · session a\n> Синий.\n\nБери.',
              at: '15:20',
            ),
            said('owner', '![](img-2.png)', at: '15:30'),
          ],
          files: ['design.md'],
        ),
      );
      final quoted = mdQuoted(
        MdLayout(
          MdDoc.parse(shown.text, frames: shown.frames),
          look: MdLook.text,
          columns: 40,
        ),
        MdSelection(0, shown.text.length),
      );
      expect(quoted, isNot(contains(trackerPictureFill)));
      for (final word in ['> Какой **цвет**?', '> Синий.', '> Бери.']) {
        expect(quoted.split('\n'), contains(word));
      }
      // The words of the entry it answers, without that one's sign.
      expect(quoted.split('\n'), contains('> > Синий.'));
      for (final replies in ['Replies', '1 reply', '◇', '⏺', '❯']) {
        expect(quoted, isNot(contains(replies)));
      }
    });

    // A line of code alone opens none, and a longer fence closes by its own
    // marks: the entry after it stays words.
    test('code in an entry does not run on into the next', () {
      for (final code in ['```echo hi```', '````\n```dart\na\n```', '```\na']) {
        final shown = page(
          task([said('owner', code), said('session a', 'Синий.', at: '15:12')]),
        );
        final doc = MdDoc.parse(shown.text, frames: shown.frames);
        final at = shown.text.indexOf('Синий.');
        expect(
          doc.nodes.lastWhere((node) => node.start <= at).kind,
          MdNodeKind.paragraph,
          reason: code,
        );
      }
    });

    test('a reply names itself by its own words', () {
      String gist(String text) => trackerGist(words, said('owner', text));
      const head = '> 2026-11-19 15:12 · session a\n> Синий.\n\n';
      expect(gist('$head> Синий\n\nБери.'), 'Бери.');
      expect(gist('$head> Синий'), '> Синий');
    });

    // The helper quotes an entry by its own words, and by all of them in
    // the replies written before.
    test('a reply finds the entry that quotes, by either of its starts', () {
      for (final line in ['Мои слова', '> кусок']) {
        final of = task([
          said('owner', 'Другое'),
          said('owner', '> кусок\n\nМои слова'),
          said('owner', 'И третье'),
          said(
            'session a',
            '> 2026-11-19 15:10 · owner\n> $line\n\nДа.',
            at: '15:20',
          ),
        ]);
        expect(trackerRepliesOf(of), {
          1: [3],
        }, reason: line);
      }
    });
  });

  group('the owner\'s words to the session (task 447)', () {
    TrackerEntry owner(
      String text, {
      bool typed = false,
      bool sent = false,
      bool seen = false,
      String at = '15:10',
    }) => TrackerEntry(
      at: '2026-11-19 $at',
      author: 'owner',
      text: text,
      typed: typed,
      sent: sent,
      seen: seen,
    );
    TrackerPage made(
      TrackerTask of, {
      bool shown = false,
      bool live = false,
      Set<int> near = const {},
      String? request,
    }) => trackerPage(
      of,
      words: words,
      columns: 60,
      pictureRows: (_, _) => 0,
      when: (at) => at.substring(11),
      typedShown: shown,
      toSession: live,
      acceptNear: near,
      request: request,
    );
    final feed = task([
      owner('blue', typed: true),
      said('session a', 'Blue it is.'),
      owner('and round', typed: true),
      owner('accept, round', typed: true),
      said('session a', 'Round too.'),
    ], read: 5);

    test('stand in the feed only when asked for, quieter, taking nothing', () {
      final hidden = made(feed);
      expect([for (final entry in hidden.entries) entry.index], [1, 4]);
      expect(hidden.text, isNot(contains('blue')));

      final all = made(feed, shown: true);
      expect([for (final entry in all.entries) entry.index], [0, 1, 2, 3, 4]);
      final first = all.entries.first;
      expect(all.frames[first.frame].aside, 'said to the session · 15:10 ');
      expect(all.frames[first.frame].ground, MdGround.none);
      expect(all.frames[first.frame].spans.single.ink, MdInk.quiet);
      expect(
        [first.canReply, first.canEdit, first.canDelete, first.read],
        [false, false, false, false],
      );
    });

    test('the ones that meant to accept stay, for «Accept» under them', () {
      final page = made(feed, near: {3});
      expect([for (final entry in page.entries) entry.index], [1, 3, 4]);
      expect(page.entry(3)!.acceptNear, isTrue);
      expect(page.entry(2), isNull);
    });

    test('hidden, they move no place: each entry keeps its own', () {
      final page = made(feed, request: 'Do it');
      final last = page.entries.last;
      expect(page.entryOfFrame(last.frame), same(last));
      expect(page.placeOfFrame(last.frame), 4);
      expect(page.frameOfPlace(4), last.frame);
      expect(page.count, 5);
      // Read last at one hidden since: the shown one before it, its end.
      expect(page.frameOfPlace(3), page.entry(1)!.frame);
      expect(page.sourceOf(3, 2), page.endOf(page.entry(1)!.frame));
      expect(page.frameOfPlace(0), page.request!.frame);

      // Shown and hidden again, the words at the top stay there.
      final all = made(feed, request: 'Do it', shown: true);
      final at = page.frames[last.frame].start + 4;
      final moved = page.sourceOn(all, at);
      expect(moved, all.frames[all.entry(4)!.frame].start + 4);
      expect(all.sourceOn(page, moved), at);
    });

    test('they are no replies, and a reply quotes none of them hidden', () {
      const quote = '> 2026-11-19 15:10 · session a\n> Blue it is.\n\n';
      final of = task([
        said('session a', 'Blue it is.'),
        owner('${quote}No.', typed: true, at: '15:11'),
        owner('${quote}Yes.', at: '15:12'),
      ]);
      expect(trackerRepliesOf(of), {
        0: [2],
      });
    });

    test('a comment sent to a live session says so, its check that '
        'session\'s', () {
      final of = task([
        owner('Friday?', sent: true),
        owner('Or later?', sent: true, seen: true),
      ], read: 2);
      final live = made(of, live: true);
      expect(live.frames.first.aside, 'sent to the session · 15:10 ');
      expect([for (final entry in live.entries) entry.read], [false, true]);
      expect(live.entries.first.canEdit, isTrue);

      // Nobody is to answer it: a comment as any other.
      final gone = made(of);
      expect(gone.frames.first.aside, '15:10 ');
      expect(gone.entries.first.read, isTrue);
    });
  });

  test('the next run the owner set once is said in the window\'s words', () {
    // The helper writes these as the owner's, with no words of theirs but the
    // reason (the review of task 361, finding 1).
    const plain = 'Next run 2026-12-13T17:00:00+05:00.';
    const why = 'Next run 2026-12-13T17:00:00+05:00: после: релиза';
    String feed(AppLocalizations words, TrackerTask of) => trackerPage(
      of,
      words: words,
      columns: 200,
      pictureRows: (_, _) => 0,
      when: (at) => '<${at.substring(5, 16)}>',
    ).text;
    final ru = lookupAppLocalizations(const Locale('ru'));
    final both = task([
      said('owner', '$plain\n'),
      said('owner', why),
    ], routine: true);
    final russian = feed(ru, both);
    expect(russian, contains('Следующий запуск — разово, <12-13T17:00>.'));
    expect(
      russian,
      contains(
        'Следующий запуск — разово, <12-13T17:00>. Почему: после: релиза',
      ),
    );
    expect(russian, isNot(contains('Next run')));
    final english = feed(words, both);
    expect(english, contains('Next run once, <12-13T17:00>.'));
    expect(
      english,
      contains('Next run once, <12-13T17:00>. Why: после: релиза'),
    );
    // The owner's own comment that only looks like one, and a session's.
    for (final (author, text) in [
      ('owner', 'Next run 2026-12-13 17:00.'),
      ('owner', 'Next run 2026-12-13T17:00:00+05:00'),
      ('owner', 'Next run 2026-12-13T17:00:00+05:00. Верно?'),
      ('owner', 'Next run 2026-13-45T17:00:00+05:00.'),
      ('owner', '$why\nи ещё строка'),
      ('owner', 'А вот $plain'),
      ('session claude 1', plain),
    ]) {
      expect(
        feed(ru, task([said(author, text)], routine: true)),
        contains(text.split('\n').first),
        reason: text,
      );
    }
    // A task with stages has no next run.
    expect(feed(ru, task([said('owner', plain)])), contains(plain));
  });

  group('the service notes fold (task 449)', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    const asked = 'question 1 by a: Which?\noption: A\noption: B\n\nPick one.';
    TrackerPage made(
      TrackerTask of, {
      AppLocalizations? inWords,
      Set<int> open = const {},
      String? request,
      bool typed = false,
    }) => trackerPage(
      of,
      words: inWords ?? words,
      columns: 80,
      pictureRows: (_, _) => 0,
      when: (at) => at.substring(11),
      stageName: (key) => key == 'build' ? 'Build' : null,
      request: request,
      typedShown: typed,
      opened: {for (final at in open) trackerFoldKey(of.entries[at])},
    );
    List<String> frames(TrackerPage page) => [
      for (final (at, frame) in page.frames.indexed)
        page.text.substring(frame.start, page.endOf(at)),
    ];

    final feed = task(
      [
        said('note', 'taken by a'),
        said('note', 'file r.md by a', at: '15:11'),
        said('session a', 'Read it.', at: '15:12'),
        said('note', 'stage build by a', at: '15:13'),
        said('note', 'file p.md by a', at: '15:14'),
        said('session a', 'Half.', at: '15:15'),
        said('note', 'ready for review by a', at: '15:16'),
        said('note', 'returned to stage build by owner', at: '15:17'),
        said('note', 'stage gone by a', at: '15:18'),
      ],
      files: ['p.md', 'r.md'],
    );

    test('into a row for a stay on a stage, one for a run before it', () {
      final page = made(feed);
      expect(frames(page), [
        '▸ 2 service entries',
        'Read it.',
        '▸ Build · 2 service entries',
        'Half.',
        'the owner returned it to stage “Build”',
        'Build',
        'gone',
      ]);
      expect(page.frames.first.aside, '15:10 ');
      expect(page.frames[2].aside, '15:13 ');
      expect(page.frames[2].mark, trackerSignOf('note'));
      // A row takes nothing but its press, and one with none no press.
      final row = page.row(3)!;
      expect([row.canReply, row.canEdit, row.canDelete], [false, false, false]);
      expect(row.opens, isNotNull);
      expect(page.row(7)!.opens, isNull);
      expect(frames(made(feed, inWords: ru)), [
        '▸ 2 служебные записи',
        'Read it.',
        '▸ Build · 2 служебные записи',
        'Half.',
        ru.trackerNoteReturnedToStage('Build'),
        'Build',
        'gone',
      ]);
    });

    test('and stand where they were once a row is open', () {
      expect(frames(made(feed, open: {3})), [
        '▸ 2 service entries',
        'Read it.',
        '▾ Build · 2 service entries',
        '· session a put the file [p.md](p.md)',
        'Half.',
        startsWith('· session a handed'),
        startsWith('the owner returned'),
        'Build',
        'gone',
      ]);
      // Its note is as it was: deleted from the feed still.
      expect(made(feed, open: {3}).entry(4)!.canDelete, isTrue);
    });

    test('a place names a row or an entry, though both stand at one', () {
      final page = made(feed, open: {0}, request: 'Do it');
      final row = page.row(0)!, entry = page.entry(0)!;
      expect(row.frame + 1, entry.frame);
      expect(page.placeOfFrame(row.frame), -3);
      expect(page.placeOfFrame(entry.frame), 0);
      expect(page.frameOfPlace(-3), row.frame);
      expect(page.frameOfPlace(0), entry.frame);
      // The owner's return, and the row under it.
      expect(page.entry(7)!.frame + 1, page.row(7)!.frame);
      expect(page.frameOfPlace(-10), page.row(7)!.frame);

      // At the top as rows open and fold: the same words, and for a note
      // folded away the end of what is shown before it.
      final folded = made(feed, request: 'Do it');
      final at = page.frames[page.row(3)!.frame].start + 3;
      final there = page.sourceOn(folded, at);
      expect(there, folded.frames[folded.row(3)!.frame].start + 3);
      expect(folded.sourceOn(page, there), at);
      final gone = page.frames[page.entry(1)!.frame].start + 3;
      expect(page.sourceOn(folded, gone), folded.endOf(folded.row(0)!.frame));
      expect(folded.entry(1), isNull);
    });

    test("a stage's outcome is the session's words", () {
      final page = made(
        task([said('note', 'outcome of stage build by a: It works.')]),
      );
      expect(page.frames.single.mark, trackerSessionSign);
      expect(page.frames.single.ink, 0);
      expect(page.text, contains('It works.'));
    });

    test('an answered question is the question and the answer', () {
      final of = task([
        said('note', asked),
        said(
          'note',
          'question 1 answered by the owner in words:\nA, *but*\nlater',
          at: '16:20',
        ),
      ]);
      final page = made(of);
      expect(
        page.text,
        '▸ Question 1. Which?\n\nAnswer: A, \\*but\\*  \nlater · 16:20',
      );
      expect(page.frames.single.spans.single.ink, MdInk.bold);
      // All its words open it.
      expect(page.entries.single.opens!.start, 0);
      expect(page.entries.single.opens!.end, page.text.length);

      final open = made(of, open: {0});
      expect(open.text, startsWith('▾ Question 1 from a  \n**Which?**'));
      expect(open.text, contains('Pick one.'));
      expect(open.text, endsWith('later · 16:20'));
      // Its first line folds it, the rest is read and copied.
      expect(open.entries.single.opens!.end, '▾ Question 1 from a'.length);
    });

    test('one closed by a session says so once open', () {
      final of = task([
        said('note', asked),
        said(
          'note',
          "question 1 answered by b on the owner's word: A\nthe first",
          at: '16:20',
        ),
      ]);
      expect(made(of).text, endsWith('Answer: A · 16:20'));
      expect(
        made(of, open: {0}).text,
        endsWith(
          'Answer: A · 16:20\n\n'
          'Closed by session b on your words: “the first”',
        ),
      );
    });

    test('one withdrawn is in its row, saying who took it back and when', () {
      final of = task([
        said('note', 'stage build by a'),
        said('note', asked),
        said('note', 'question 1 withdrawn by b: no need', at: '16:20'),
      ]);
      expect(frames(made(of)), ['▸ Build · 1 service entry']);
      final open = made(of, open: {0});
      expect(open.frames, hasLength(2));
      expect(open.text, contains('Question 1 from a  \n**Which?**'));
      expect(open.text, endsWith('Withdrawn by session b: no need · 16:20'));
    });

    group("a round's result is its count", () {
      const head = 'findings of round 2 at stage review by a: codex';
      String first(List<String> findings, {AppLocalizations? inWords}) => made(
        task([
          said('note', [head, 'models: reviewer m', ...findings].join('\n')),
        ]),
        inWords: inWords,
      ).text;

      test('with how grave its defects are', () {
        const findings = [
          '- defect - fix important: One',
          '- defect - fix minor: Two',
          '- defect - fix minor: Three',
          '- not_defect Н1 none: Four',
        ];
        expect(
          first(findings),
          '▸ Review, round 2 (codex): 3 defects: 1 important, 2 minor; '
          '1 not a defect',
        );
        expect(
          first(findings, inWords: ru),
          '▸ Ревью, круг 2 (codex): 3 дефекта: 1 важный, 2 мелких; '
          '1 не дефект',
        );
      });

      test('the ones of no severity by themselves, or none said', () {
        expect(
          first(['- defect - fix critical: One', '- defect - fix: Two']),
          endsWith(': 2 defects: 1 critical, 1 of no severity'),
        );
        expect(
          first(['- defect - fix: One', '- not_defect Н1 none: Two']),
          endsWith(': 1 defect, 1 not a defect'),
        );
      });

      test('the rest once open; one with no more to say opens nothing', () {
        final of = task([
          said('note', '$head\nmodels: reviewer m\n- defect - fix minor: One'),
        ]);
        final open = made(of, open: {0});
        expect(open.text, startsWith('▾ Review, round 2'));
        expect(open.text, contains('One'));
        expect(open.text, contains('models: reviewer m'));
        expect(open.entries.single.opens!.end, open.text.indexOf('\n') - 2);

        final bare = made(task([said('note', head)]));
        expect(bare.text, 'Review, round 2 (codex): no findings');
        expect(bare.entries.single.opens, isNull);
      });
    });
  });

  test('a file a session put is its picture or a link to it', () {
    final shown = page(
      task(
        [
          said('note', 'file shot.png by app\n'),
          said('note', 'file design.md by app\n', at: '15:11'),
          said('note', 'file my_notes.txt by app\n', at: '15:12'),
          said('note', 'file Shot.JPG by app\n', at: '15:13'),
        ],
        files: ['Shot.JPG', 'design.md', 'my_notes.txt', 'shot.png'],
      ),
      columns: 80,
      opened: true,
    );
    expect(shown.entry(0)!.pictures, ['shot.png']);
    expect(shown.text, contains('session app put the file shot.png'));
    expect(shown.text, isNot(contains('[shot.png]')));
    expect(shown.entry(1)!.pictures, isEmpty);
    expect(
      shown.text,
      contains('session app put the file [design.md](design.md)'),
    );
    // The name's own marks stay words; the link leads to the file itself.
    expect(shown.text, contains(r'[my\_notes.txt](my_notes.txt)'));
    expect(shown.entry(3)!.pictures, ['Shot.JPG']);
    // Drawn, the link reads as the name.
    expect(
      drawn(shown, columns: 80),
      contains(contains('session app put the file design.md')),
    );
  });

  // Task 388: the brief the tracker gave a reviewer lies in a folder of the
  // task's own, `briefs/<n>/`, which the list of its files does not show.
  test("a brief's number is a link to its file in the task's folder", () {
    final shown = page(
      task([said('note', 'brief 3 of stage review given to app\n')]),
      columns: 100,
      opened: true,
    );
    expect(
      shown.text,
      contains(
        "session app got the tracker's brief [3](briefs/3/brief.md) "
        'for a review on stage “review”',
      ),
    );
    expect(
      drawn(shown, columns: 100),
      contains(contains("session app got the tracker's brief 3")),
    );
    expect(trackerBriefGiven('brief 3 of stage design given to a: b'), (
      number: 3,
      stage: 'design',
      by: 'a: b',
      file: 'briefs/3/brief.md',
    ));
    expect(trackerBriefGiven('brief 0 of stage review given to app'), isNull);
    // A round's result names its brief by a link too (review of task 388,
    // round 1, finding 10): drawn, it reads as the number.
    final result = page(
      task([
        said(
          'note',
          'findings of round 1 at stage review by a: codex\n'
              'models: reviewer m\nbrief: 3\n',
        ),
      ]),
      columns: 100,
      opened: true,
    );
    expect(
      result.text,
      contains("by the tracker's brief [3](briefs/3/brief.md)"),
    );
    expect(
      drawn(result, columns: 100),
      contains(contains("by the tracker's brief 3")),
    );
  });

  // Task 389: the brief it gave a judge lies there too, and a round's
  // result names both on one line.
  test("a judge's brief's number is a link to its file too", () {
    final shown = page(
      task([said('note', 'judge brief 4 on brief 3 given to app\n')]),
      columns: 100,
      opened: true,
    );
    expect(
      shown.text,
      contains(
        "session app got the tracker's brief [4](briefs/4/brief.md) "
        "for the judge of the reviewer's report on brief 3",
      ),
    );
    expect(
      drawn(shown, columns: 100),
      contains(contains("session app got the tracker's brief 4 for")),
    );
    expect(trackerJudgeBriefGiven('judge brief 4 on brief 3 given to a: b'), (
      number: 4,
      on: 3,
      by: 'a: b',
      file: 'briefs/4/brief.md',
    ));
    expect(trackerJudgeBriefGiven('brief 4 of stage review given to a'), null);
    expect(trackerBriefGiven('judge brief 4 on brief 3 given to a'), null);
    final result = page(
      task([
        said(
          'note',
          'findings of round 1 at stage review by a: codex\n'
              'models: reviewer m\nbrief: 3\njudge brief: 4\n',
        ),
      ]),
      columns: 100,
      opened: true,
    );
    expect(
      result.text,
      contains(
        "by the tracker's brief [3](briefs/3/brief.md), "
        "the judge by the tracker's brief [4](briefs/4/brief.md)",
      ),
    );
    expect(
      drawn(result, columns: 100),
      contains(
        contains(
          "by the tracker's brief 3, the judge by the tracker's brief 4",
        ),
      ),
    );
  });

  test('a file no longer in the folder is named plain, deleted', () {
    final shown = page(
      task([
        said('note', 'file shot.png by app\n'),
        said('note', 'file design.md by app\n', at: '15:11'),
      ]),
      columns: 80,
      opened: true,
    );
    expect(shown.entries[0].pictures, isEmpty);
    expect(shown.text, contains('session app put the file shot.png (deleted)'));
    expect(
      shown.text,
      contains('session app put the file design.md (deleted)'),
    );
    expect(shown.text, isNot(contains('](design.md)')));
  });

  // «файлы в комментарии» (the owner, 2026-11-30, task 44): a comment's
  // file is a link while it is in the folder; deleted by the heading's ×,
  // its name stays, plain and marked.
  test("a comment's file is a link, and plain once deleted", () {
    final shown = page(
      task(
        [
          said(
            'owner',
            'see\n\n[a\\_b.md](a_b.md)\n[gone.txt](gone.txt)\n'
                '![](img-1.png)\n[site](https://example.com/x)\n[part](#top)',
          ),
        ],
        files: ['a_b.md', 'img-1.png'],
      ),
      columns: 80,
    );
    expect(shown.text, contains(r'[a\_b.md](a_b.md)'));
    expect(shown.text, contains('gone.txt (deleted)'));
    expect(shown.text, isNot(contains('](gone.txt)')));
    expect(shown.entries[0].pictures, ['img-1.png']);
    expect(shown.text, contains('[site](https://example.com/x)'));
    expect(shown.text, contains('[part](#top)'));

    // A number in a deleted file's words stays words, as the link's were
    // (codex's review of task 159, finding 2).
    final gone = page(task([said('owner', '[план #12](plan.md)')]));
    expect(gone.text, contains(r'план \#12 (deleted)'));
    final doc = MdDoc.parse(
      gone.text,
      frames: gone.frames,
      numbers: MdNumberLinks((_) => 'task', key: 1),
    );
    expect([
      for (var node = 0; node < doc.nodes.length; node++)
        for (final run in mdRuns(doc, node))
          if (run.target != null) run.text,
    ], isEmpty);
  });

  // A code span that is a number or a routine's key whole is a link (the
  // owner, 2026-12-26), but not in the words of a deleted file (codex's
  // review of it, finding 1).
  test("a deleted file's words link no number, key or code of one", () {
    String wordsOf(String label) {
      final gone = page(task([said('owner', '[$label](gone.md)')]));
      final doc = MdDoc.parse(
        gone.text,
        frames: gone.frames,
        numbers: MdNumberLinks((_) => 'task', routine: (_) => 'run', key: 1),
      );
      final runs = [
        for (var node = 0; node < doc.nodes.length; node++)
          ...mdRuns(doc, node),
      ];
      expect(
        [
          for (final run in runs)
            if (run.target != null) run.text,
        ],
        isEmpty,
        reason: label,
      );
      return runs.map((run) => run.text).join();
    }

    for (final (label, shown) in [
      ('`@mail`', '@mail (deleted)'),
      ('@mail', '@mail (deleted)'),
      ('`#12`', '#12 (deleted)'),
      (r'\#12', '#12 (deleted)'),
      ('план `tez#41`', 'план tez#41 (deleted)'),
      ('`a*b*.md`', 'a*b*.md (deleted)'),
    ]) {
      expect(wordsOf(label), contains(shown), reason: label);
    }
  });

  test('each writer has its sign and ink, its time aside', () {
    final shown = page(
      task([
        said('owner', 'fix it'),
        said('claude abc', 'Fixed.', at: '15:11'),
        said('note', 'created', at: '15:12'),
      ]),
    );
    expect([for (final f in shown.frames) f.mark], ['❯', '⏺', '◇']);
    expect(
      [for (final f in shown.frames) f.ink],
      [MdInk.said, 0, MdInk.accent | MdInk.step],
    );
    // The owner's words on the summary's ground, as the Conversation's
    // prompts: «промптам добавь фон как у сводки» (the owner, 2026-11-29).
    expect(
      [for (final f in shown.frames) f.ground],
      [MdGround.said, MdGround.none, MdGround.none],
    );
    expect(shown.frames.first.aside, '15:10 ');
    expect(drawn(shown), [
      '${'❯ fix it'.padRight(34)}15:10',
      '',
      '${'⏺ Fixed.'.padRight(34)}15:11',
      '',
      '${'◇ ${words.trackerNoteCreated('task')}'.padRight(34)}15:12',
    ]);
  });

  // Task 252: «маленький квадрат, желтый из палитры, текст тоже желтым»,
  // «время и имя тоже жёлтым» (the owner, 2026-12-10).
  test("another session's entry has a small square, its name aside, all "
      'in its ink', () {
    final shown = page(
      task([
        said('session app', 'Mine.'),
        TrackerEntry(
          at: '2026-11-19 15:11',
          author: 'session other',
          text: 'Theirs.',
          foreign: true,
        ),
        // Only a session's entry is drawn another's: the mark on the
        // owner's is passed over.
        TrackerEntry(
          at: '2026-11-19 15:12',
          author: 'owner',
          text: 'fix it',
          foreign: true,
        ),
      ]),
      columns: 60,
    );
    expect([for (final f in shown.frames) f.mark], ['⏺', '▪', '❯']);
    expect(
      [for (final f in shown.frames) f.ink],
      [0, MdInk.otherSession, MdInk.said],
    );
    expect([for (final f in shown.frames) f.markInk], [0, MdInk.bold, 0]);
    expect(shown.frames[1].aside, 'other · 15:11 ');
    expect(drawn(shown)[2], '${'▪ Theirs.'.padRight(26)}other · 15:11');
  });

  test("the owner's words are markdown, a note's are plain", () {
    final shown = page(
      task([said('owner', '**bold** _x_'), said('note', 'a_b by *c*')]),
    );
    expect(drawn(shown)[0], startsWith('❯ bold x'));
    expect(drawn(shown)[2], startsWith('◇ a_b by *c*'));
  });

  test('pictures stand in room at the top, the words under it', () {
    final shown = page(task([said('owner', '![](a.png)\n\nlook')]));
    final entry = shown.entries.single;
    expect(entry.pictures, ['a.png']);
    expect(entry.pictureRows, 3);
    expect(shown.frames.single.room, 3);
    expect(drawn(shown), ['${'❯'.padRight(34)}15:10', '', '', '  look']);
    expect(entry.caption, 'look');
  });

  test('an entry of pictures alone is as high as its pictures', () {
    final shown = page(task([said('owner', '![](a.png)')]));
    expect(shown.entries.single.pictureRows, 3);
    expect(drawn(shown), hasLength(3));
    expect(drawn(shown).last.trim(), trackerPictureFill);
    expect(shown.frames.single.room, 2);
  });

  test('a verdict says itself in words', () {
    final shown = page(task([said('verdict accepted', 'good')]));
    expect(
      drawn(shown).single,
      startsWith(
        '◇ ${words.trackerVerdictSays(words.trackerAuthorAccepted, 'good')}',
      ),
    );
  });

  test('a reply quotes two lines at most of what it answers', () {
    final long = List.filled(30, 'word').join(' ');
    final shown = page(
      task([
        said('claude abc', long),
        said(
          'owner',
          '> 2026-11-19 15:10 · claude abc\n> $long\n\nyes',
          at: '15:11',
        ),
      ]),
    );
    final reply = shown.entries[1];
    expect(reply.quoted, 0);
    expect(reply.quote, isNotNull);
    final lines = drawn(shown);
    final at = lines.lastIndexWhere((line) => line.contains('⏺ word'));
    expect(lines[at], startsWith('❯'));
    expect(lines[at + 1], endsWith('…'));
    expect(lines[at + 2], '');
    expect(lines[at + 3], '  yes');
    expect(shown.frames[1].spans.first, (
      start: reply.quote!.start,
      end: reply.quote!.end,
      ink: MdInk.quiet,
    ));
  });

  test('an entry answered says how many, its replies listed unfolded', () {
    final of = task([
      said('claude abc', 'plan'),
      said(
        'owner',
        '> 2026-11-19 15:10 · claude abc\n> plan\n\nok',
        at: '15:11',
      ),
      said(
        'owner',
        '> 2026-11-19 15:10 · claude abc\n> plan\n\nno',
        at: '15:12',
      ),
    ]);
    final folded = page(of);
    expect(folded.entries.first.replies, [1, 2]);
    expect(drawn(folded)[2], '  ${words.trackerReplies(2)}');
    expect(folded.entries.first.replyLines, isEmpty);
    final open = page(of, unfolded: {0});
    expect(drawn(open).sublist(2, 5), [
      '  ${words.trackerReplies(2)}',
      '  ↳ 15:11 ❯ ok',
      '  ↳ 15:12 ❯ no',
    ]);
    expect(
      [for (final line in open.entries.first.replyLines) line.reply],
      [1, 2],
    );
    final mark = open.entries.first.repliesMark!;
    expect(open.text.substring(mark.start, mark.end), words.trackerReplies(2));
  });

  // The view's Markdown makes it a link ([MdNumberLinks]): the page's
  // words do not change as the tracker comes to know a number.
  test("a task's number stays as written", () {
    final shown = page(task([said('claude abc', 'see #12')]));
    expect(shown.text, contains('see #12'));
    expect(shown.text, isNot(contains('saqlume-task')));
  });

  test("only the owner's entries change, and a note takes no reply", () {
    final shown = page(
      task([
        said('owner', 'a'),
        said('claude x', 'b'),
        said('note', 'created'),
      ]),
    );
    expect([for (final e in shown.entries) e.canEdit], [true, false, false]);
    expect([for (final e in shown.entries) e.canReply], [true, true, false]);
    expect([for (final e in shown.entries) e.canDelete], [true, true, true]);
    // The helper refuses every change of a duplicate and of a broken
    // header: the feed offers none (codex review 2026-11-30, finding 12).
    for (final refused in [
      task([said('owner', 'a')], duplicate: true),
      task([said('owner', 'a')], headerBroken: true),
    ]) {
      final entry = page(refused).entries.single;
      expect(entry.canEdit, isFalse);
      expect(entry.canReply, isFalse);
      expect(entry.canDelete, isFalse);
    }
  });

  test("the owner's entry a session read is read", () {
    final shown = page(task([said('owner', 'a'), said('owner', 'b')], read: 1));
    expect([for (final e in shown.entries) e.read], [true, false]);
  });

  group('the entries of the stages', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    String? name(String key) => const {
      'design': 'Design',
      'build': 'Build',
      'trial': 'Trial',
      'acceptance': 'Acceptance',
    }[key];

    test('are said in the window\'s words, the stages by their names', () {
      for (final (said, en, inRu) in [
        (
          'stage build by claude 1',
          words.trackerNoteStage('claude 1', 'Build'),
          ru.trackerNoteStage('claude 1', 'Build'),
        ),
        (
          'stage design skipped by claude 1: nothing to draw: it is a fix',
          words.trackerNoteStageSkipped(
            'claude 1',
            'Design',
            'nothing to draw: it is a fix',
          ),
          ru.trackerNoteStageSkipped(
            'claude 1',
            'Design',
            'nothing to draw: it is a fix',
          ),
        ),
        // A gate ahead passed over on the owner's words that name it (task
        // 127): the session's name stops before the words, colons and all.
        (
          'stage design skipped by claude 1 on the owner\'s word: '
              'принимаю: проектирование пропускай',
          words.trackerNoteStageSkippedQuoting(
            'claude 1',
            'Design',
            'принимаю: проектирование пропускай',
          ),
          ru.trackerNoteStageSkippedQuoting(
            'claude 1',
            'Design',
            'принимаю: проектирование пропускай',
          ),
        ),
        // A trial the owner accepted before, passed over again (task 188):
        // the mark stands before the name, the reason keeps its colons.
        (
          'stage trial skipped as accepted before by claude 1: '
              'only tests: nothing to look at',
          words.trackerNoteStageSkippedAccepted(
            'claude 1',
            'Trial',
            'only tests: nothing to look at',
          ),
          ru.trackerNoteStageSkippedAccepted(
            'claude 1',
            'Trial',
            'only tests: nothing to look at',
          ),
        ),
        // A plain skip by a session whose name says «as accepted before»
        // stays a plain skip (the codex review of task 188).
        (
          'stage plan skipped by Build as accepted before: only docs',
          words.trackerNoteStageSkipped(
            'Build as accepted before',
            'plan',
            'only docs',
          ),
          ru.trackerNoteStageSkipped(
            'Build as accepted before',
            'plan',
            'only docs',
          ),
        ),
        // A plain skip whose reason says «on the owner's word: » stays
        // a plain skip (the codex review of task 127, finding 5).
        (
          "stage design skipped by a: based on the owner's word: no plan",
          words.trackerNoteStageSkipped(
            'a',
            'Design',
            "based on the owner's word: no plan",
          ),
          ru.trackerNoteStageSkipped(
            'a',
            'Design',
            "based on the owner's word: no plan",
          ),
        ),
        (
          'stage design accepted by owner',
          words.trackerNoteStageAccepted('Design'),
          ru.trackerNoteStageAccepted('Design'),
        ),
        (
          'stage design accepted by claude 1 on the owner\'s word: '
              'дизайн #65 принимаю: by owner',
          words.trackerNoteStageAcceptedQuoting(
            'claude 1',
            'Design',
            'дизайн #65 принимаю: by owner',
          ),
          ru.trackerNoteStageAcceptedQuoting(
            'claude 1',
            'Design',
            'дизайн #65 принимаю: by owner',
          ),
        ),
        (
          'returned to stage build by owner',
          words.trackerNoteReturnedToStage('Build'),
          ru.trackerNoteReturnedToStage('Build'),
        ),
        (
          'review withdrawn by claude 1',
          words.trackerNoteReviewWithdrawn('claude 1'),
          ru.trackerNoteReviewWithdrawn('claude 1'),
        ),
        // A change the owner asked at the gate, a round of review begun
        // and one that was none (task 269).
        (
          'review withdrawn for rework by claude 1',
          words.trackerNoteReviewWithdrawnForRework('claude 1'),
          ru.trackerNoteReviewWithdrawnForRework('claude 1'),
        ),
        (
          'round 2 of stage design by claude 1',
          words.trackerNoteRoundBegun('claude 1', 2, 'Design'),
          ru.trackerNoteRoundBegun('claude 1', 2, 'Design'),
        ),
        (
          'no round at stage design by claude 1: codex: out of its limit',
          words.trackerNoteNoRound(
            'claude 1',
            'Design',
            'codex: out of its limit',
          ),
          ru.trackerNoteNoRound(
            'claude 1',
            'Design',
            'codex: out of its limit',
          ),
        ),
        (
          'gate design passed: mode auto',
          words.trackerNoteGatePassed('Design'),
          ru.trackerNoteGatePassed('Design'),
        ),
        (
          'closed at stage build',
          words.trackerNoteClosedAtStage('Build'),
          ru.trackerNoteClosedAtStage('Build'),
        ),
        (
          'at gate design by claude 1',
          words.trackerNoteAtGate('claude 1', 'Design'),
          ru.trackerNoteAtGate('claude 1', 'Design'),
        ),
        // The owner's deferral and its undoing (task 76).
        (
          'deferred by the owner',
          words.trackerNoteDeferred,
          ru.trackerNoteDeferred,
        ),
        (
          'put back in the plan by the owner',
          words.trackerNotePlanned,
          ru.trackerNotePlanned,
        ),
        // Put back by a session on the owner's order (task 187).
        (
          "put back in the plan by app on the owner's word: #2 верни в план",
          words.trackerNotePlannedQuoting('app', '#2 верни в план'),
          ru.trackerNotePlannedQuoting('app', '#2 верни в план'),
        ),
        // Its own decision, and a reason that has the words of a quote (task
        // 665).
        (
          "deferred by app: not on the owner's word: mine",
          words.trackerNoteDeferredItself(
            'app',
            "not on the owner's word: mine",
          ),
          ru.trackerNoteDeferredItself('app', "not on the owner's word: mine"),
        ),
        (
          "deferred by app on the owner's word: #2 отложи: рано",
          words.trackerNoteDeferredQuoting('app', '#2 отложи: рано'),
          ru.trackerNoteDeferredQuoting('app', '#2 отложи: рано'),
        ),
        (
          'put back in the plan by app: пора',
          words.trackerNotePlannedItself('app', 'пора'),
          ru.trackerNotePlannedItself('app', 'пора'),
        ),
      ]) {
        expect(
          trackerNoted(words, '$said\n', epic: false, stageName: name),
          en,
        );
        expect(trackerNoted(ru, said, epic: false, stageName: name), inRu);
        expect(inRu, isNot(en), reason: said);
      }
      expect(
        ru.trackerNoteStageAccepted('Design'),
        'владелец принял этап «Design»',
      );
    });

    // Task 269: the result of a round, its line with what the findings
    // came to, the models, and the findings with their verdicts.
    test('a round\'s result is said with its findings', () {
      const note =
          'findings of round 2 at stage review by sq-#207: codex\n'
          'models: reviewer gpt-6.2-sol xhigh, judge claude-opus-5-5, '
          'author claude-opus-5-5\n'
          'bar: Н1 Д1\n'
          '- defect Д1 fix: Карточка мигает\n'
          '- defect - task: Счёт врёт\n'
          '- not_defect Н1 none: Серый выпуск\n'
          '- unconfirmed - offer: Сама закрывается\n'
          'a line it does not know\n';
      final said = trackerNoted(ru, note, epic: false);
      expect(
        said,
        'Ревью, круг 2 (codex): 2 дефекта, 1 не дефект, 1 не подтвердилась  \n'
        'модели: ревьюер gpt-6.2-sol xhigh, судья claude-opus-5-5, '
        'автор claude-opus-5-5\n\n'
        '- дефект, Д1, чинится здесь: Карточка мигает\n'
        '- дефект, в задачу: Счёт врёт\n'
        '- не дефект, Н1: Серый выпуск\n'
        '- не подтвердилась, предложена тебе: Сама закрывается',
      );
      expect(
        trackerNoted(words, note, epic: false).split('\n').first,
        'Review, round 2 (codex): 2 defects, 1 not a defect, 1 unconfirmed  ',
      );
      // The tracker's brief the round reviewed by (task 388), a link.
      expect(
        trackerNoted(
          ru,
          'findings of round 1 at stage review by a: codex\n'
          'models: reviewer m\nbrief: 3\n',
          epic: false,
        ),
        'Ревью, круг 1 (codex): находок нет  \n'
        'модели: ревьюер m  \n'
        'по заданию трекера № [3](briefs/3/brief.md)',
      );
      // And the one its judge worked by (task 389), on the same line.
      expect(
        trackerNoted(
          ru,
          'findings of round 1 at stage review by a: codex\n'
          'models: reviewer m\nbrief: 3\njudge brief: 4\n',
          epic: false,
        ),
        'Ревью, круг 1 (codex): находок нет  \n'
        'модели: ревьюер m  \n'
        'по заданию трекера № [3](briefs/3/brief.md), '
        'судья — по заданию трекера № [4](briefs/4/brief.md)',
      );
      expect(
        trackerNoted(ru, 'judge brief 4 on brief 3 given to a', epic: false),
        'сессия a получила задание трекера судье № 4 '
        'по отчёту ревьюера на задание № 3',
      );
      expect(
        trackerNoted(
          ru,
          "result of stage review without the tracker's judge brief by a",
          epic: false,
        ),
        'сессия a сдала итог этапа «review» без задания трекера судье',
      );
      // Corrected, with no findings and no models.
      expect(
        trackerNoted(
          ru,
          'findings corrected of round 1 at stage review by a: claude\n',
          epic: false,
        ),
        'Ревью, круг 1 (claude), исправлено: находок нет',
      );
      // A verdict it does not know is shown as written.
      expect(
        trackerNoted(
          words,
          'findings of round 1 at stage review by a: codex\n- odd - none: x',
          epic: false,
        ),
        'Review, round 1 (codex): no findings\n\n- odd - none: x',
      );
      // A head that does not read leaves the note as it is.
      const crooked = 'findings of round zero at stage review by a: codex';
      expect(trackerNoted(words, crooked, epic: false), crooked);
    });

    // Task 390, finding 9 of round 1: the owner sees where the session did
    // otherwise than the judge advised, and why.
    test('a finding says the advice the session did not take', () {
      const note =
          'findings corrected of round 1 at stage review by a: codex\n'
          '- defect Д1 fix important: Мигает\n'
          '  number: 4\n'
          '  reason: Видно всем.\n'
          '  judge: offer\n'
          '  why: правка: в две строки\n'
          '- defect - task minor: Съехала\n'
          '  task: 12\n'
          '  reason: Есть задача.\n'
          '- not_defect - none: Серый\n'
          '  judge: fix\n'
          '  why: исчез с #1\n'
          '  by: owner\n'
          '- defect - task minor: Тень\n'
          '  task: 25\n'
          '  judge: task 12\n'
          '  why: там же\n'
          '- defect - fix minor: Рамка\n';
      expect(
        trackerNoted(ru, note, epic: false).split('\n\n').last,
        '- дефект, важный, Д1, чинится здесь: Мигает  \n'
        '  судья советовал предложить тебе; сделано иначе: '
        'правка: в две строки\n'
        '- дефект, мелкий, в задачу #12: Съехала\n'
        '- не дефект, по твоему ответу: Серый  \n'
        '  судья советовал чинить здесь; сделано иначе: исчез с #1\n'
        '- дефект, мелкий, в задачу #25: Тень  \n'
        '  судья советовал оставить задаче #12; сделано иначе: там же\n'
        '- дефект, мелкий, чинится здесь: Рамка',
      );
    });

    // Task 322: a finding with the severity its judge gave and the mark
    // of a fix that brought it in; the outcome a session wrote of a stage.
    test('a finding says its severity and a fix that brought it in', () {
      const note =
          'findings of round 2 at stage review by a: codex\n'
          '- defect Д1 fix important: Карточка мигает\n'
          '- defect - fix minor from-fix: Рамка съехала\n'
          '- defect - task from-fix: Старая запись\n'
          '- defect - fix P1: Прежняя шкала\n';
      expect(
        trackerNoted(ru, note, epic: false).split('\n\n').last,
        '- дефект, важный, Д1, чинится здесь: Карточка мигает\n'
        '- дефект, мелкий, чинится здесь, внесла правка: Рамка съехала\n'
        '- дефект, в задачу, внесла правка: Старая запись\n'
        '- дефект, критичный, чинится здесь: Прежняя шкала',
      );
      // A title that begins with a word of the scale and «: » is the
      // title: the fate takes no colon.
      expect(
        trackerNoted(
          ru,
          'findings of round 1 at stage review by a: codex\n'
          '- defect - fix: P1: карта исчезает\n',
          epic: false,
        ).split('\n\n').last,
        '- дефект, чинится здесь: P1: карта исчезает',
      );
      // A point of the bar with a colon, as post_review takes it.
      expect(
        trackerNoted(
          ru,
          'findings of round 1 at stage review by a: codex\n'
          '- defect UI:1 fix minor: Счёт\n',
          epic: false,
        ).split('\n\n').last,
        '- дефект, мелкий, UI:1, чинится здесь: Счёт',
      );
      expect(
        trackerNoted(
          ru,
          'outcome of stage review by sq-#322 - x: Два круга: P2 исправлена.',
          epic: false,
          stageName: (key) => key == 'review' ? 'Ревью' : null,
        ),
        'Итог этапа «Ревью»: Два круга: P2 исправлена.',
      );
      expect(
        trackerNoted(words, 'outcome of stage old by a: Done.', epic: false),
        'Outcome of stage “old”: Done.',
      );
    });

    test('the answers to comments on the changes are said one to a line', () {
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(
        trackerNoted(
          ru,
          'comments 4, 6 answered by saqlume#382:\n'
          '4 fixed\n'
          '6 not done: Порядок держит планка: она старше.',
          epic: false,
        ),
        'Ответы на комментарии к изменениям\n'
        '4 — исправлено\n'
        '6 — не сделано: Порядок держит планка: она старше.',
      );
      expect(
        trackerNoted(
          ru,
          'comment 1 answered by a:\n1 fixed: И рядом.\n',
          epic: false,
        ),
        'Ответ на комментарий к изменениям\n1 — исправлено: И рядом.',
      );
    });

    test('a key the workflow no longer has is said as it is', () {
      expect(
        trackerNoted(words, 'closed at stage old', epic: false),
        words.trackerNoteClosedAtStage('old'),
      );
      expect(
        trackerNoted(
          words,
          'closed at stage old',
          epic: false,
          stageName: name,
        ),
        words.trackerNoteClosedAtStage('old'),
      );
    });

    test('a known phrase inside another sentence stays as it is', () {
      const text = 'the stage build by claude 1';
      expect(trackerNoted(words, text, epic: false), text);
    });

    // A session of another project added the task (task 93): the window
    // names the project by its folder, the file keeps the whole path.
    test('a task added from another project names its folder', () {
      const said = 'added from /Users/me/dev/other-app by claude 1';
      expect(
        trackerNoted(words, '$said\n', epic: false),
        words.trackerNoteAddedFrom('claude 1', 'other-app'),
      );
      expect(
        trackerNoted(ru, said, epic: false),
        ru.trackerNoteAddedFrom('claude 1', 'other-app'),
      );
      expect(
        ru.trackerNoteAddedFrom('claude 1', 'other-app'),
        'задачу завела сессия claude 1 из проекта other-app',
      );
      expect(
        trackerNoted(words, 'added by claude 1', epic: false),
        words.trackerNoteAdded('task', 'claude 1'),
      );
    });

    test('the page says them with the names it is given', () {
      final shown = trackerPage(
        task([
          said('note', 'stage build by claude 1'),
          said('note', 'returned to stage build by owner'),
        ]),
        words: words,
        columns: 80,
        pictureRows: (_, _) => 0,
        when: (at) => at.substring(11),
        stageName: name,
      );
      // The step is the stage's row; who took it is of no matter to the
      // story (task 449).
      expect(shown.text.split('\n\n').first, 'Build');
      expect(shown.text, isNot(contains('claude 1')));
      expect(shown.text, contains(words.trackerNoteReturnedToStage('Build')));
    });
  });

  // A session's edit of a request (task 155): who and why, then only what
  // changed, by words where one line took another's place.
  group('a session edits the request', () {
    final came =
        MdInk.accent |
        mdAnsiInk((foreground: 2, background: MdAnsiColour.none, flags: 0));
    const note =
        'request edited by claude 1: the owner: in the epic\n'
        '  Refund a card.\n'
        '\n'
        '- Pay by card\n'
        '+ Pay by card or cash\n'
        '  Keep the receipts.\n'
        '- Ask twice.\n'
        '-\n'
        '+ Ask once.\n'
        '+ Log it.\n';

    test('the note is read line by line', () {
      final edit = trackerRequestEdit(note)!;
      expect(edit.by, 'claude 1');
      expect(edit.reason, 'the owner: in the epic');
      expect(edit.lines.map((line) => line.fate), [
        TrackerRequestLineFate.kept,
        TrackerRequestLineFate.kept,
        TrackerRequestLineFate.gone,
        TrackerRequestLineFate.came,
        TrackerRequestLineFate.kept,
        TrackerRequestLineFate.gone,
        TrackerRequestLineFate.gone,
        TrackerRequestLineFate.came,
        TrackerRequestLineFate.came,
      ]);
      expect(edit.lines[2].text, 'Pay by card');
      expect(edit.lines[1].text, '');
      expect(edit.lines[6].text, '');
      expect(trackerRequestEdit('request edited by claude 1'), isNull);
      expect(trackerRequestEdit('moved into epic 3 by claude 1'), isNull);
    });

    test('its first line is said in the window\'s words', () {
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(
        trackerNoted(words, note, epic: false),
        words.trackerNoteRequestEdited('claude 1', 'the owner: in the epic'),
      );
      expect(
        trackerNoted(ru, note, epic: false),
        'сессия claude 1 изменила запрос: the owner: in the epic',
      );
    });

    // Task 669.
    test('a new title is read as a line that went and one that came', () {
      const titles = '\n- Pay by card\n+ Pay by card or cash\n';
      final own = trackerRenamed('renamed by claude 1: it: grew$titles')!;
      expect((own.by, own.quoted, own.said), ('claude 1', false, 'it: grew'));
      expect(own.lines.map((line) => line.text), [
        'Pay by card',
        'Pay by card or cash',
      ]);
      final asked = trackerRenamed(
        "renamed by claude 1 on the owner's word: call it: so$titles",
      )!;
      expect(
        (asked.by, asked.quoted, asked.said),
        ('claude 1', true, 'call it: so'),
      );
      const pressed = 'renamed by the owner: question 2$titles';
      expect(trackerRenamed(pressed)!.by, isNull);
      expect(
        trackerNoted(words, pressed, epic: false),
        words.trackerNoteRenamedByOwner,
      );
      expect(trackerRenamed('renamed by claude 1: why'), isNull);
    });

    test('words that went and came, the rest as it was', () {
      // What went, a space, then what came in its place.
      expect(trackerWordDiff('Only in the app.', 'In the app.', 1, 2), [
        (text: 'Only in', ink: 1),
        (text: ' ', ink: 0),
        (text: 'In ', ink: 2),
        (text: 'the app.', ink: 0),
      ]);
      expect(trackerWordDiff('a b', 'a b', 1, 2), [(text: 'a b', ink: 0)]);
      expect(trackerWordDiff('', 'new', 1, 2), [(text: 'new', ink: 2)]);
      expect(trackerWordDiff('old.', '', 1, 2), [(text: 'old.', ink: 1)]);
      // A word kept at the end of a line, the space after it gone.
      expect(trackerWordDiff('Pay by card', 'Pay by card or cash', 1, 2), [
        (text: 'Pay by card ', ink: 0),
        (text: 'or cash', ink: 2),
      ]);
      // A lone kept word between two changes goes with them: the trial on
      // epic 139 drew words in turn, «толькоочередь длянужна».
      expect(trackerWordDiff('x a y', 'p a q', 1, 2), [
        (text: 'x a y', ink: 1),
        (text: ' ', ink: 0),
        (text: 'p a q', ink: 2),
      ]);
      expect(
        trackerWordDiff(
          'only for sessions inside, outside',
          'needed for all',
          1,
          2,
        ).where((part) => part.ink == 0).map((part) => part.text),
        [' '],
      );
    });

    test('words cut off the end keep a space from those kept', () {
      // «Оплата картойонлайн» (codex review of task 155, finding 4).
      expect(trackerWordDiff('Оплата картой онлайн', 'Оплата картой', 1, 2), [
        (text: 'Оплата картой ', ink: 0),
        (text: 'онлайн', ink: 1),
      ]);
    });

    test('lists too long to weigh line by line are not paired', () {
      // 2.9 s for two lists of 256 lines (codex review of task 155,
      // finding 10).
      final gone = [for (var i = 0; i < 200; i++) 'item $i of the list'];
      final came = [for (var i = 0; i < 200; i++) 'item $i of a list'];
      expect(trackerLinePairs(gone, came), isEmpty);
      expect(
        trackerLinePairs(gone.take(20).toList(), came.take(20).toList()),
        hasLength(20),
      );
    });

    test('a line that came is paired with the one alike that went', () {
      expect(trackerLinePairs(['Ask twice.'], ['Ask once.', 'Log it.']), [
        (gone: 0, came: 0),
      ]);
      expect(
        trackerLinePairs(
          ['Order: scripts, then the window.'],
          ['Sessions learn of it.', 'Order: scripts first, then the window.'],
        ),
        [(gone: 0, came: 1)],
      );
      expect(
        trackerLinePairs(['Something else'], ['Nothing alike here']),
        isEmpty,
      );
    });

    test('the page draws only what changed, struck or in the accent', () {
      final shown = page(task([said('note', note)]), columns: 80);
      final text = shown.text;
      expect(
        text,
        contains(
          words.trackerNoteRequestEdited('claude 1', 'the owner: in the epic'),
        ),
      );
      expect(text, isNot(contains('Refund a card')));
      expect(text, isNot(contains('Keep the receipts')));
      String inked(int ink) => [
        for (final span in shown.frames.single.spans)
          if (span.ink == ink) text.substring(span.start, span.end),
      ].join('|');
      expect(inked(MdInk.strike | MdInk.quiet), 'twice.');
      expect(inked(came), 'or cash|once.|Log it.');
      expect(inked(MdInk.quiet), '…');
      final lines = drawn(shown, columns: 80);
      expect(lines.any((line) => line.contains('Pay by card or cash')), isTrue);
    });

    test('what came is in the console\'s green, not the frame\'s colour', () {
      // The note's frame draws accent in its own colour, the words both
      // keep too (codex review of task 155, finding 1).
      expect(trackerInkOf('note') & MdInk.step, isNot(0));
      final look = mdAnsiLook(MdInk.ansiOf(came));
      expect(look.foreground, 2);
      expect(came & MdInk.accent, isNot(0));
    });

    test('a line whose white space alone changed is drawn twice, whole', () {
      const indent =
          'request edited by s: r\n'
          '-   - A\n'
          '+     - A\n';
      final shown = page(task([said('note', indent)]), columns: 80);
      final text = shown.text;
      String inked(int ink) => [
        for (final span in shown.frames.single.spans)
          if (span.ink == ink) text.substring(span.start, span.end),
      ].join('|');
      // A list's mark stays a mark (codex review of task 155, findings 8
      // and 9).
      expect(inked(MdInk.strike | MdInk.quiet), r'\- A');
      expect(inked(came), r'\- A');
      expect(
        drawn(shown, columns: 80).where((l) => l.contains('- A')),
        hasLength(2),
      );
    });

    test('a span covers the words as the page writes them, escaped', () {
      // Codex review of task 155, mutation 5.
      const marked =
          'request edited by s: r\n'
          '- Pay *now* or [later]\n'
          '+ Pay *soon* or [later]\n';
      final shown = page(task([said('note', marked)]), columns: 80);
      final text = shown.text;
      String inked(int ink) => [
        for (final span in shown.frames.single.spans)
          if (span.ink == ink) text.substring(span.start, span.end),
      ].join('|');
      expect(inked(MdInk.strike | MdInk.quiet), r'\*now\*');
      expect(inked(came), r'\*soon\* ');
    });

    test('a rule that came reads as its dashes', () {
      const rule =
          'request edited by s: r\n'
          '- Alpha\n'
          '+ ---\n';
      final lines = drawn(
        page(task([said('note', rule)]), columns: 80),
        columns: 80,
      );
      expect(lines.any((line) => line.trim() == '---'), isTrue);
    });
  });

  // Task 163: an entry's time with its offset is its moment; said in this
  // Mac's hours when its offset is this Mac's then, and in its writer's
  // hours with the offset after them when not. One without, from before,
  // is local as it was.
  test("an entry's time says its offset only when it is another zone's", () {
    initializeDateFormatting();
    final moment = DateTime.utc(2026, 11, 19, 10, 52);
    final local = moment.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    String offset(Duration of) {
      final minutes = of.inMinutes.abs();
      return '${of.isNegative ? '-' : '+'}${two(minutes ~/ 60)}:${two(minutes % 60)}';
    }

    String wall(DateTime at) =>
        '${at.year}-${two(at.month)}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}';
    final here = '${wall(local)} ${offset(local.timeZoneOffset)}';
    final away = local.timeZoneOffset + const Duration(hours: 3);
    final there = '${wall(moment.add(away))} ${offset(away)}';
    withClock(Clock.fixed(local.add(const Duration(hours: 1))), () {
      expect(trackerMomentOf(here), local);
      expect(trackerMomentOf(there), local);
      expect(trackerMomentOf(wall(local)), local);
      final plain = trackerWhen(words, wall(local));
      expect(trackerWhen(words, here), plain);
      expect(trackerWhen(words, there), endsWith(' ${offset(away)}'));
      expect(trackerWhen(words, there), isNot(plain));
      // In the hours its writer saw, not this Mac's (review of task 163).
      expect(
        trackerWhen(words, there),
        contains(DateFormat.Hm(words.localeName).format(moment.add(away))),
      );
    });
    // Eighteen hours at most either way (review of task 163, finding 9);
    // `-00:00` is the zero offset, as the helper reads it (finding 8).
    expect(trackerMomentOf('2026-11-19 10:52 +18:00'), isNotNull);
    expect(trackerMomentOf('2026-11-19 10:52 -18:00'), isNotNull);
    expect(trackerMomentOf('2026-11-19 10:52 +18:01'), isNull);
    expect(trackerMomentOf('2026-11-19 10:52 -18:01'), isNull);
    expect(trackerMomentOf('2026-11-19 10:52 +19:00'), isNull);
    expect(trackerMomentOf('2026-11-19 10:52 -00:00'), local);
    expect(trackerMomentOf('2026-02-30 10:52 +00:00'), isNull);
  });

  // Task 164: a time with its seconds names its second, and is said as
  // the same minute without them is: the Conversation keeps the minute.
  test("an entry's seconds name its moment and stay unsaid", () {
    initializeDateFormatting();
    final moment = DateTime.utc(2026, 11, 19, 10, 52, 7);
    expect(trackerMomentOf('2026-11-19 10:52:07 +00:00'), moment.toLocal());
    expect(trackerMomentOf('2026-11-19 13:52:07 +03:00'), moment.toLocal());
    expect(trackerMomentOf('2026-11-19 10:52:60 +00:00'), isNull);
    expect(trackerMomentOf('2026-11-19 10:52:07'), isNull);
    withClock(Clock.fixed(moment.add(const Duration(hours: 1))), () {
      expect(
        trackerWhen(words, '2026-11-19 13:52:07 +03:00'),
        trackerWhen(words, '2026-11-19 13:52 +03:00'),
      );
      expect(
        trackerWhen(words, '2026-11-19 10:52:07 +00:00'),
        trackerWhen(words, '2026-11-19 10:52 +00:00'),
      );
    });
    final reply = trackerSplitQuote(
      '> 2026-11-19 10:52:07 +00:00 · owner\n> да\n\nответ',
    );
    expect(reply.quote?.at, '2026-11-19 10:52:07 +00:00');
    expect(reply.rest, 'ответ');
  });

  // Review of task 163, finding 6: an hour of the writer's this Mac's
  // clocks skipped in spring is said as the writer wrote it. Seen red only
  // where this Mac's zone skips it, America/New_York on March 8, 2026:
  // `check.sh` runs in UTC.
  test("the writer's hours are said as written in the hour this Mac skips", () {
    initializeDateFormatting();
    withClock(Clock.fixed(DateTime.utc(2026, 3, 8, 12)), () {
      expect(trackerWhen(words, '2026-03-08 02:30 +09:00'), contains('02:30'));
    });
  });

  test('a reply quotes an entry whose time has its offset', () {
    final shown = page(
      task([
        TrackerEntry(
          at: '2026-11-19 15:10 +05:00',
          author: 'claude abc',
          text: 'done',
        ),
        said('owner', '> 2026-11-19 15:10 +05:00 · claude abc\n> done\n\nyes'),
      ]),
    );
    expect(shown.entries[1].quoted, 0);
    expect(shown.entries[1].quote, isNotNull);
  });

  // Review of task 163, finding 11: of two entries of one author in a
  // minute, a reply goes with the one whose words it quotes.
  test('a reply goes with the entry of the minute it quotes', () {
    final shown = page(
      task([
        TrackerEntry(
          at: '2026-11-19 15:10 +05:00',
          author: 'claude abc',
          text: 'First',
        ),
        TrackerEntry(
          at: '2026-11-19 15:10 +05:00',
          author: 'claude abc',
          text: 'Second',
        ),
        said('owner', '> 2026-11-19 15:10 +05:00 · claude abc\n> First\n\nyes'),
        said('owner', '> 2026-11-19 15:10 +05:00 · claude abc\n> Second\n\nno'),
      ]),
    );
    expect(shown.entries[2].quoted, 0);
    expect(shown.entries[3].quoted, 1);
  });

  test("an offer's verdict stands over its text in the judge's ink", () {
    // Task 266: what the judge found is seen, in lime, before the text of
    // the session that offers.
    const note =
        'offer 1 by claude app: The parser drops tabs\n'
        'recommend: task\n'
        'verdict: A defect, the code bears it out.\n'
        '\n'
        'The text of the session.';
    final shown = page(task([said('note', note)]), columns: 80);
    final text = shown.text;
    final judged = [
      for (final frame in shown.frames)
        for (final span in frame.spans)
          if (span.ink & MdInk.judge != 0) text.substring(span.start, span.end),
    ];
    expect(judged, ['**Judge:** A defect, the code bears it out.']);
    expect(
      text.indexOf('A defect'),
      lessThan(text.indexOf('The text of the session.')),
    );
    // An offer with no verdict has no judge's words.
    final bare = page(
      task([said('note', 'offer 1 by claude app: T\nrecommend: task\n\nX.')]),
      columns: 80,
    );
    expect(bare.text, isNot(contains('Judge:')));
    expect([
      for (final frame in bare.frames)
        for (final span in frame.spans)
          if (span.ink & MdInk.judge != 0) span,
    ], isEmpty);
  });

  test("a question's verdict stands over its text in the judge's ink", () {
    // Task 266: a question is judged as an offer is, and shows it so.
    const note =
        'question 2 by claude app: Which look?\n'
        'option: Tabs\n'
        'option: List\n'
        'recommend: 2: Less.\n'
        "verdict: The owner's: the rules leave it open.\n"
        '\n'
        'The text of the session.';
    final shown = page(task([said('note', note)]), columns: 80);
    final text = shown.text;
    final judged = [
      for (final frame in shown.frames)
        for (final span in frame.spans)
          if (span.ink & MdInk.judge != 0) text.substring(span.start, span.end),
    ];
    expect(judged, ["**Judge:** The owner's: the rules leave it open."]);
    expect(
      text.indexOf('The owner'),
      lessThan(text.indexOf('The text of the session.')),
    );
    expect(text.indexOf('Which look?'), lessThan(text.indexOf('The owner')));
  });

  group("the owner's comments on the changes (task 382)", () {
    Map<String, Object?> comment(
      int number,
      String file,
      List<Map<String, Object?>> thread, {
      bool closed = false,
    }) => {
      'number': number,
      'id': 'c$number',
      'place': {
        'file': file,
        'lines': {
          'new': {'blob': 'b', 'from': number, 'to': number},
        },
        'code': ['+x'],
        'at': 1,
      },
      'thread': thread,
      'closed': closed,
    };
    Map<String, Object?> asked(int packet, String text) => {
      'packet': packet,
      'text': text,
    };
    Map<String, Object?> answered(
      int packet,
      String text, {
      required bool fixed,
    }) => {
      'packet': packet,
      'text': text,
      'fixed': fixed,
      'by': 'claude a1',
      'at': 1,
    };

    TrackerTask commented(
      List<Map<String, Object?>> comments, {
      String said = '',
      bool unread = false,
    }) => TrackerTask.fromJson({
      'item': {
        'number': 13,
        'folder': '13-feed',
        'is_epic': false,
        'title': 'The feed',
        'status': 'open',
        'order': 1024,
        'entries': 1,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
      },
      'folder': '/p/.saqlume/tracker/13-feed',
      'body': '',
      'entries': [
        {
          'at': '2026-12-23 10:02',
          'author': 'owner',
          'text': 'The words the file keeps.',
          'packet': 1,
        },
      ],
      'files': <Object?>[],
      'read': 0,
      if (unread)
        'line_comments_unread': true
      else
        'line_comments': {
          'packets': [
            {'number': 1, 'id': 'p1', 'at': 1, 'words': said},
            {'number': 2, 'id': 'p2', 'at': 2},
          ],
          'comments': comments,
        },
    });

    test('its entry says each by its place, with what became of it', () {
      final of = commented([
        comment(1, 'lib/a.dart', [
          asked(1, 'Rename it.'),
          answered(1, 'With #45.', fixed: false),
        ]),
        comment(2, 'lib/b.dart', [
          asked(1, 'Why twice?'),
          answered(2, '', fixed: true),
        ]),
        comment(3, 'docs/c.md', [asked(1, 'Say more.')]),
        comment(4, 'docs/d.md', [asked(1, 'Never mind.')], closed: true),
        comment(5, 'docs/e.md', [asked(2, 'Of another packet.')]),
      ], said: 'Names: in all the file.');
      final shown = page(of, columns: 80);
      expect(
        shown.text,
        '**4 comments on the changes**  \n'
        'Names: in all the file.\n\n'
        'a.dart, line 1 · Not done  \nRename it.  \nWith #45.\n\n'
        'b.dart, line 2 · Fixed  \nWhy twice?\n\n'
        'c.md, line 3 · No answer yet  \nSay more.\n\n'
        'd.md, line 4 · Closed  \nNever mind.',
      );
      final entry = shown.entries.single;
      expect(
        [
          for (final one in entry.comments)
            (one.id, shown.text.substring(one.start, one.end)),
        ],
        [
          ('c1', 'a.dart, line 1'),
          ('c2', 'b.dart, line 2'),
          ('c3', 'c.md, line 3'),
          ('c4', 'd.md, line 4'),
        ],
      );
      expect(entry.canReply || entry.canEdit || entry.canDelete, isFalse);
      expect(
        trackerChangesAfter(of.entries.single),
        const ChangesNear.packet(1),
      );
    });

    test('words that make a heading or open a fence keep to themselves', () {
      final shown = page(
        commented([
          comment(1, 'a.dart', [asked(1, '---\nCut here')]),
          comment(2, 'b.dart', [asked(1, '```\ncode')]),
          comment(3, 'c.dart', [asked(1, 'Last.')]),
        ]),
        columns: 80,
      );
      expect(shown.text, contains('No answer yet\n\n---'));
      expect(shown.text, contains('```\ncode\n```\n\nc.dart'));
    });

    test('with the file of them unread the entry says its own words', () {
      final shown = page(commented(const [], unread: true), columns: 80);
      expect(shown.text, 'The words the file keeps.');
      expect(shown.entries.single.comments, isEmpty);
      expect(shown.entries.single.canEdit, isFalse);
    });
  });
}
