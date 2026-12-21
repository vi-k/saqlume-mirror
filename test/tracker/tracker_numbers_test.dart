import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_inline.dart';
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
    expect(trackerTaskOfAddress('saqlume-task:12'), 12);
    expect(trackerTaskOfAddress('saqlume-task:012'), isNull);
    expect(trackerTaskOfAddress('https://x'), isNull);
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
    expect(trackerRoutineOfAddress('saqlume-routine:mail'), 'mail');
    expect(trackerRoutineOfAddress('saqlume-routine:Mail'), isNull);
    expect(trackerRoutineOfAddress('saqlume-task:12'), isNull);
  });
}
