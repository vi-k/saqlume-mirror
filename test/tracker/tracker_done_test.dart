import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_done.dart';
import 'package:saqlume/tracker/tracker_model.dart';

/// What stands under «Done» at the foot of the tab «In progress» of a
/// project's page (task 532).
void main() {
  final now = DateTime.utc(2026, 12, 26, 12);

  String stamp(Duration ago) =>
      '${now.subtract(ago).toIso8601String().substring(0, 19)}Z';

  TrackerItem item(
    int number, {
    String status = 'done',
    Duration? ago,
    int? epic,
    bool isEpic = false,
    bool isRelease = false,
    String? session,
  }) => TrackerItem.fromJson({
    'number': number,
    'folder': '$number-x',
    'is_epic': isEpic,
    'is_release': isRelease,
    'epic': ?epic,
    'title': 'Item $number',
    'status': isEpic || isRelease ? null : status,
    'closed': ?(ago == null ? null : stamp(ago)),
    'session': ?session,
  });

  TrackerArchiveRow row(
    int number, {
    String kind = 'task',
    String status = 'done',
    Duration ago = const Duration(hours: 1),
    int? epic,
    int? closeOrder,
  }) => TrackerArchiveRow.fromJson({
    'number': number,
    'kind': kind,
    'status': status,
    'title': 'Old $number',
    'epic': ?epic,
    'path': '$number-old',
    'closed': stamp(ago),
    'close_order': ?closeOrder,
  });

  List<int> done(List<TrackerItem> items, List<TrackerArchiveRow> archive) => [
    for (final each in trackerDoneLately(
      TrackerList(
        project: '/p',
        exists: true,
        revision: 1,
        items: items,
        aliases: const {},
        notes: null,
      ),
      archive,
      now,
      kept: const Duration(hours: 24),
    ))
      each.item.number,
  ];

  test('what closed within a day, the first closed first', () {
    expect(
      done(
        [item(3, ago: const Duration(hours: 2)), item(4, status: 'working')],
        [
          row(1, ago: const Duration(hours: 5)),
          row(2, ago: const Duration(minutes: 5)),
          row(5, ago: const Duration(hours: 23, minutes: 59, seconds: 59)),
          row(6, ago: const Duration(hours: 24)),
        ],
      ),
      [5, 1, 3, 2],
    );
  });

  test('of one moment the earlier close first, then the lesser number', () {
    expect(done([], [row(1, closeOrder: 7), row(2, closeOrder: 6)]), [2, 1]);
    expect(done([], [row(2), row(1)]), [1, 2]);
  });

  test('no task dropped, no release, no periodic task', () {
    expect(
      done(
        [
          item(1, status: 'dropped', ago: const Duration(hours: 1)),
          item(2, isRelease: true, ago: const Duration(hours: 1)),
        ],
        [
          row(3, status: 'dropped'),
          row(4, kind: 'release'),
          row(5, kind: 'routine'),
          row(6),
        ],
      ),
      [6],
    );
  });

  test('one in both the list and the archive stands once, as the list has '
      'it: a task taken back is not done', () {
    expect(
      done(
        [item(1, ago: const Duration(hours: 1)), item(2, status: 'working')],
        [row(1), row(2)],
      ),
      [1],
    );
  });

  test('a task of an epic in progress stands in its section, one of an epic '
      'done here goes with it, one of an epic of the Backlog stands here', () {
    expect(
      done(
        [
          item(10, isEpic: true, session: 'claude a'),
          item(11, epic: 10, ago: const Duration(hours: 1)),
          item(20, isEpic: true),
        ],
        [
          row(12, epic: 10),
          row(21, epic: 20),
          row(30, kind: 'epic'),
          row(31, epic: 30, ago: const Duration(hours: 2)),
          // Its epic closed more than a day ago: it stands alone.
          row(40, kind: 'epic', ago: const Duration(hours: 30)),
          row(41, epic: 40, ago: const Duration(hours: 3)),
        ],
      ),
      [41, 21, 30],
    );
  });

  test('it turns as the one closed first goes, or at midnight', () {
    List<TrackerDone> of(List<TrackerArchiveRow> rows) => [
      for (final each in rows) TrackerDone.archived(each),
    ];
    final noon = now.toLocal();
    final midnight = DateTime(noon.year, noon.month, noon.day + 1);
    expect(
      trackerDoneTurns(const [], now, kept: const Duration(hours: 24)),
      isNull,
    );
    expect(
      trackerDoneTurns(of([row(1)]), now, kept: const Duration(hours: 24)),
      midnight,
    );
    expect(
      trackerDoneTurns(
        of([
          row(1, ago: const Duration(hours: 1)),
          row(2, ago: const Duration(hours: 23, minutes: 30)),
        ]),
        now,
        kept: const Duration(hours: 24),
      )!.isAtSameMomentAs(now.add(const Duration(minutes: 30))),
      isTrue,
    );
  });

  // «только показывать задачи и эпики сессии», «безграничны по времени» (the
  // owner, 2026-12-26, task 567).
  test("a session's own, with no term, but for what stands over them", () {
    TrackerArchiveRow of(int number, String by, Duration ago, {int? epic}) =>
        TrackerArchiveRow.fromJson({
          'number': number,
          'kind': 'task',
          'status': 'done',
          'title': 'Old $number',
          'epic': ?epic,
          'path': '$number-old',
          'closed': stamp(ago),
          'held_by': by,
        });
    List<int> mine({Duration? kept, Set<String>? shown}) => [
      for (final each in trackerDoneLately(
        TrackerList(
          project: '/p',
          exists: true,
          revision: 1,
          items: [
            item(10, isEpic: true, session: 'claude other'),
            item(20, isEpic: true, session: 'claude me'),
          ],
          aliases: const {},
          notes: null,
        ),
        [
          of(1, 'claude me', const Duration(days: 400)),
          of(2, 'claude other', const Duration(hours: 1)),
          of(3, 'claude me', const Duration(hours: 2)),
          of(11, 'claude me', const Duration(hours: 3), epic: 10),
          of(21, 'claude me', const Duration(hours: 4), epic: 20),
        ],
        now,
        kept: kept,
        mine: (holder) => holder == 'claude me',
        shown: shown,
      ))
        each.item.number,
    ];
    expect(mine(shown: {'20-x'}), [1, 11, 3]);
    expect(mine(shown: const {}), [1, 21, 11, 3]);
    expect(mine(kept: const Duration(hours: 24), shown: {'20-x'}), [11, 3]);
  });

  test('with no term it turns at midnight alone', () {
    final noon = now.toLocal();
    expect(
      trackerDoneTurns(
        [
          TrackerDone.archived(
            row(2, ago: const Duration(hours: 23, minutes: 30)),
          ),
        ],
        now,
        kept: null,
      ),
      DateTime(noon.year, noon.month, noon.day + 1),
    );
  });
}
