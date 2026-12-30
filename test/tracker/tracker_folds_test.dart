import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_folds.dart';
import 'package:saqlume/tracker/tracker_model.dart';

/// What a feed folds away (task 449): which row each service note goes to.
void main() {
  const o = 'owner', s = 'session s';

  /// A task of [entries], each its author and its text; typed ones are named
  /// by their places, the questions' states by their numbers.
  TrackerTask task(
    List<(String, String)> entries, {
    Set<int> typed = const {},
    Map<int, String> questions = const {},
    bool epic = false,
  }) => TrackerTask.fromJson({
    'item': {
      'number': 7,
      'folder': '7-task',
      'is_epic': epic,
      'epic': null,
      'title': 'The task',
      'status': 'working',
      'order': 1024,
      'created': '2026-12-23T10:00:00+05:00',
      'closed': null,
      'entries': entries.length,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
      'offers': [
        for (final MapEntry(:key, :value) in questions.entries)
          {'number': key, 'state': value},
      ],
    },
    'folder': '/p/.saqlume/tracker/7-task',
    'body': '',
    'entries': [
      for (final (index, (author, text)) in entries.indexed)
        {
          'at': '2026-12-23 10:${'$index'.padLeft(2, '0')}',
          'author': author,
          'text': text,
          'typed': typed.contains(index),
        },
    ],
    'files': const <String>[],
    'read': 0,
  });

  /// The rows of [folds], in order: the entry, the stage and the count.
  List<(int, String?, int)> rowsOf(TrackerFolds folds) => [
    for (final row in folds.rows.values) (row.index, row.stage, row.count),
  ];

  const asked = 'question 1 by s: Which?\noption: A\noption: B\n\nPick.';

  test('a stage gathers its service notes though others stand between', () {
    final folds = trackerFoldsOf(
      task([
        ('note', 'stage build by s'),
        ('note', 'file plan.md by s'),
        (s, 'Half is done.'),
        ('note', 'ready for review by s'),
        (o, 'Go on.'),
        ('note', 'review withdrawn by s'),
      ]),
    );
    expect(rowsOf(folds), [(0, 'build', 3)]);
    expect(folds.of.keys, [1, 3, 5]);
    expect(folds.of.values.toSet(), {folds.rows[0]});
  });

  test('each coming to a stage is a row, by a session or the owner', () {
    final folds = trackerFoldsOf(
      task([
        ('note', 'stage build by s'),
        ('note', 'stage trial by s'),
        ('note', 'file trial.md by s'),
        ('note', 'stage build by s'),
        ('note', 'file fix.md by s'),
        ('note', 'stage trial by s'),
        ('note', 'returned to stage build by owner'),
        ('note', 'file again.md by s'),
      ]),
    );
    expect(rowsOf(folds), [
      (0, 'build', 0),
      (1, 'trial', 1),
      (3, 'build', 1),
      (5, 'trial', 0),
      // What the session does after the owner's return is of that stage: it
      // writes no step of its own onto it.
      (6, 'build', 1),
    ]);
  });

  test('with no stage each run of service notes is a row', () {
    final folds = trackerFoldsOf(
      task([
        ('note', 'taken by s'),
        ('note', 'file a.md by s'),
        (s, 'Done.'),
        ('note', 'file b.md by s'),
        ('note', 'run 7-1 found: two'),
        ('note', 'released by s'),
        ('note', 'taken by s'),
        ('note', 'stage build by s'),
        ('note', 'file c.md by s'),
      ]),
    );
    expect(rowsOf(folds), [
      (0, null, 2),
      (3, null, 1),
      (5, null, 2),
      (7, 'build', 1),
    ]);
  });

  test("the owner's words to the console neither fold nor part a run", () {
    final folds = trackerFoldsOf(
      task(
        [('note', 'taken by s'), (o, 'go on'), ('note', 'file a.md by s')],
        typed: {1},
      ),
    );
    expect(rowsOf(folds), [(0, null, 2)]);
    expect(folds.of.containsKey(1), isFalse);
  });

  test('a picture, a decision and an unknown note are on show', () {
    final folds = trackerFoldsOf(
      task([
        ('note', 'stage build by s'),
        ('note', 'file sheet.png by s'),
        ('note', 'stage design accepted by owner'),
        ('note', 'sealed by s'),
      ]),
    );
    expect(rowsOf(folds), [(0, 'build', 0)]);
    expect(folds.of, isEmpty);
  });

  // Task 605: the sheet of a design is a page, and folded away among the
  // notes of its stage the owner did not see it.
  test('a page is on show, by any name a browser shows it under', () {
    final folds = trackerFoldsOf(
      task([
        ('note', 'stage design by s'),
        ('note', 'file design.md by s'),
        ('note', 'file sheet.html by s'),
        ('note', 'file old.HTM by s'),
        ('note', 'file strict.xhtml by s'),
        ('note', 'file html.md by s'),
      ]),
    );
    expect(rowsOf(folds), [(0, 'design', 2)]);
    expect(folds.of.keys, [1, 5]);
  });

  test('an answered question stays, the note of its answer is told', () {
    final folds = trackerFoldsOf(
      task(
        [
          ('note', 'stage design by s'),
          ('note', asked),
          ('note', 'question 1 answered by the owner: option 1: A'),
        ],
        questions: {1: 'answered'},
      ),
    );
    expect(rowsOf(folds), [(0, 'design', 0)]);
    expect(folds.told, {2});
    expect(folds.ended, {1: '2026-12-23 10:02'});
  });

  test('a question withdrawn or lapsed folds, counted once', () {
    for (final (end, state) in [
      ('question 1 withdrawn by t: not needed', 'withdrawn'),
      ('question 1 lapsed: stage design accepted', 'lapsed'),
      ('question 1 lapsed: closed', 'lapsed'),
    ]) {
      for (final states in [
        {1: state},
        // An archived task keeps no states: the note says it.
        <int, String>{},
      ]) {
        final folds = trackerFoldsOf(
          task([
            ('note', 'stage design by s'),
            ('note', asked),
            ('note', end),
          ], questions: states),
        );
        expect(rowsOf(folds), [(0, 'design', 1)], reason: end);
        expect(folds.of.keys, [1], reason: end);
        expect(folds.told, {2}, reason: end);
      }
    }
  });

  test('a question that waits is on show', () {
    for (final state in ['ask', 'may']) {
      final folds = trackerFoldsOf(
        task(
          [('note', 'stage design by s'), ('note', asked)],
          questions: {1: state},
        ),
      );
      expect(folds.of, isEmpty, reason: state);
    }
  });

  test('the end of a question whose card is gone goes by its own part', () {
    final folds = trackerFoldsOf(
      task([
        ('note', 'stage design by s'),
        ('note', 'question 1 answered by the owner: option 1: A'),
        ('note', 'question 2 lapsed: deleted'),
      ]),
    );
    expect(folds.told, isEmpty);
    expect(folds.of.keys, [2]);
  });

  test('an epic folds as a task', () {
    final folds = trackerFoldsOf(
      task([
        ('note', 'led by s'),
        ('note', 'stage work by s'),
        ('note', 'at gate work by s'),
        ('note', 'done by s'),
      ], epic: true),
    );
    expect(rowsOf(folds), [(0, null, 1), (1, 'work', 1)]);
  });
}
