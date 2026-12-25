import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/tracker/tracker_directory.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_numbers.dart';

void main() {
  TrackerList list(List<int> numbers, {String project = '/p'}) =>
      TrackerList.fromJson({
        'project': project,
        'items': [
          for (final number in numbers)
            {
              'number': number,
              'folder': '$number',
              'title': 'Task $number',
              'status': 'open',
            },
        ],
      });

  // «оставить ссылкой, но выводить только в виде #NNN» (the owner's task
  // 159, 2026-12-06).
  test('a known number is a link to its tab, the number alone', () {
    final known = TrackerKnownNumbers(list([3, 12]), null);
    final doc = MdDoc.parse('see #12 and #7', numbers: known.links);
    expect(
      [for (final run in mdRuns(doc, 0)) (run.text, run.target)],
      [('see ', null), ('#12', 'saqlume-task:12'), (' and #7', null)],
    );
  });

  // The live and the archived each once: tracker_book_test, «the numbers
  // known change with a number, not with a title».
  test('knows a number by its search', () {
    final known = TrackerKnownNumbers(list([12, 3, 5]), null);
    expect(known.numbers, [3, 5, 12]);
    expect(
      [
        for (final n in [1, 3, 4, 5, 12, 13]) known.knows(n),
      ],
      [false, true, false, true, true, false],
    );
    expect(TrackerKnownNumbers(list([]), null).knows(1), isFalse);
  });

  test('made once for the same list and archive read', () {
    final live = list([3]);
    final first = trackerKnownNumbers(live, null);
    expect(identical(trackerKnownNumbers(live, null), first), isTrue);
    final archive = TrackerArchiveRows(
      version: 'v1',
      rows: const [],
      complete: true,
    );
    final read = trackerKnownNumbers(live, archive);
    expect(identical(read, first), isFalse);
    expect(read, first, reason: 'the same numbers');
    // Another list read with the same numbers: equal, the page not drawn
    // anew.
    expect(trackerKnownNumbers(list([3]), archive), read);
    expect(trackerKnownNumbers(list([3, 4]), archive), isNot(read));
    expect(trackerKnownNumbers(list([3], project: '/q'), archive), isNot(read));
    expect(read.links, trackerKnownNumbers(list([3]), archive).links);
  });

  test('an address names its task', () {
    expect(trackerTaskAddress(12), 'saqlume-task:12');
    expect(trackerItemOfAddress('saqlume-task:12'), (
      item: const TrackerNumber(12),
      project: null,
    ));
    expect(trackerItemOfAddress('saqlume-task:012'), isNull);
    expect(trackerItemOfAddress('https://x'), isNull);
  });

  // Task 527: a task of another project by the path of its folder, whatever
  // stands in it.
  test('an address names a task of another project', () {
    const path = '/Users/o/dev/My App?in=x%20&y';
    for (final item in const <TrackerRef>[
      TrackerNumber(4),
      TrackerRoutineKey('mail'),
    ]) {
      final address = switch (item) {
        TrackerNumber(:final value) => trackerTaskAddress(value, project: path),
        TrackerRoutineKey(:final value) => trackerRoutineAddress(
          value,
          project: path,
        ),
      };
      expect(address, isNot(contains(' ')));
      expect(trackerItemOfAddress(address), (item: item, project: path));
    }
    expect(trackerItemOfAddress('saqlume-task:4?in='), isNull);
    expect(trackerItemOfAddress('saqlume-task:4?in=%zz'), isNull);
    expect(trackerItemOfAddress('saqlume-task:4?in=%ff'), isNull);
  });

  TrackerDirectory directory(int last) => TrackerDirectory.fromJson({
    'mark': last,
    'projects': [
      {
        'project': '/tez',
        'names': ['tez'],
        'numbers': [
          [1, last],
        ],
        'routines': <String>[],
      },
    ],
  });

  // A page is drawn anew when another project gets a task, and only then.
  test('the directory is a part of what is known', () {
    final live = list([3]);
    final known = trackerKnownNumbers(live, null, directory(4));
    expect(trackerKnownNumbers(live, null), isNot(known));
    expect(trackerKnownNumbers(live, null, directory(4)), known);
    expect(trackerKnownNumbers(live, null, directory(5)), isNot(known));
    List<String?> links(TrackerKnownNumbers known) => [
      for (final run in mdRuns(
        MdDoc.parse('tez #5, p #3', numbers: known.links),
        0,
      ))
        if (run.target != null) run.text,
    ];
    // The page's own project, not in the directory yet, by its folder.
    expect(links(known), ['p #3']);
    expect(links(trackerKnownNumbers(live, null, directory(5))), [
      'tez #5',
      'p #3',
    ]);
    // A helper that has no directory: the numbers alone, as before.
    expect(links(trackerKnownNumbers(live, null)), ['#3']);
  });

  // Task 426: the routines' keys, live and closed, are known as well.
  test('a routine\'s key the tracker has is a link to its tab', () {
    TrackerList withRoutines(Set<String> live, Set<String> closed) =>
        TrackerList.fromJson({
          'project': '/p',
          'items': const [],
          'routines': [
            for (final key in live)
              {
                'number': 0,
                'key': key,
                'folder': 'routines/$key',
                'title': key,
                'is_routine': true,
                'routine': {'status': 'open', 'rule': 'every 30m'},
              },
          ],
          'routine_archive': [
            for (final key in closed) {'key': key, 'title': key},
          ],
        });
    final known = TrackerKnownNumbers(withRoutines({'mail'}, {'bills'}), null);
    expect(known.routines, {'mail', 'bills'});
    final doc = MdDoc.parse('@mail, @bills, @news', numbers: known.links);
    expect(
      [for (final run in mdRuns(doc, 0)) ?run.target],
      ['saqlume-routine:mail', 'saqlume-routine:bills'],
    );
    expect(
      TrackerKnownNumbers(withRoutines({'mail'}, {}), null),
      isNot(known),
      reason: 'a key gone draws the page anew',
    );
    expect(trackerRoutineAddress('mail'), 'saqlume-routine:mail');
    expect(trackerItemOfAddress('saqlume-routine:mail'), (
      item: const TrackerRoutineKey('mail'),
      project: null,
    ));
    expect(trackerItemOfAddress('saqlume-routine:Mail'), isNull);
  });
}
