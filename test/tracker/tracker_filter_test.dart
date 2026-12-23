import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_model.dart';

import '../support/tracker_workflow_fixture.dart';

TrackerItem _item(
  int number, {
  String title = 'Task',
  String? status = 'open',
  String? type = 'feature',
  List<String> tags = const [],
  bool isEpic = false,
  bool isRelease = false,
  int? epic,
  String? folder,
  Map<String, String>? fields,
  Map<String, Object?> more = const {},
}) => TrackerItem.fromJson({
  'number': number,
  'folder': folder ?? '$number',
  'is_epic': isEpic,
  'is_release': isRelease,
  'epic': epic,
  'title': title,
  'status': isEpic || isRelease ? null : status,
  'order': 1024,
  'created': '2026-11-19 10:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'type': ?type,
  'tags': tags,
  'fields': ?fields,
  ...more,
});

TrackerArchiveRow _row(
  int number, {
  String title = 'Old task',
  String? type = 'feature',
  List<String> tags = const [],
  bool isEpic = false,
  int? epic,
  String? path,
}) => TrackerArchiveRow(
  number: number,
  isEpic: isEpic,
  status: isEpic ? null : TrackerStatus.done,
  title: title,
  epic: epic,
  path: path ?? 'archive/$number',
  created: '2026-11-01T10:00:00+05:00',
  closed: '2026-11-30T14:02:11+05:00',
  commit: 'abc',
  type: TrackerTypeKey.fromWire(type),
  tags: tags,
);

TrackerList _list(List<TrackerItem> items) => TrackerList(
  project: '/dev/a',
  exists: true,
  revision: 1,
  items: items,
  aliases: const {},
  notes: null,
);

/// A question the owner has to answer.
const _asking = {
  'offers': [
    {'number': 1, 'state': 'ask'},
  ],
};

void main() {
  test('a task in no epic has the block of its status, those at work none', () {
    TrackerShelf? shelfOf(TrackerItem item) =>
        TrackerPlacing.of(_list([item])).shelfOf(item);
    for (final (status, shelf) in [
      ('open', TrackerShelf.backlog),
      ('waiting', TrackerShelf.backlog),
      ('deferred', TrackerShelf.deferred),
      ('done', TrackerShelf.archive),
      ('dropped', TrackerShelf.archive),
      ('working', null),
      ('review', null),
      ('returned', null),
    ]) {
      expect(shelfOf(_item(1, status: status)), shelf, reason: status);
    }
    expect(shelfOf(_item(1, status: null)), TrackerShelf.backlog);
  });

  // «эпик располагается в блоках только по своему статусу, а не по статусу
  // задач. все задачи эпика, вне зависимости от состояния, идут за эпиком»
  // (the owner, task 168).
  group('an epic stands by its own state, its tasks with it', () {
    TrackerItem epic(int number, {Map<String, Object?> more = const {}}) =>
        _item(number, isEpic: true, more: more);

    const statuses = [
      'open',
      'waiting',
      'deferred',
      'working',
      'review',
      'returned',
      'done',
      'dropped',
    ];

    for (final (state, more, shelf) in [
      ('open', const <String, Object?>{}, TrackerShelf.backlog),
      ('led', const {'session': 'claude abc'}, null),
      ('at a gate', const {'at_gate': 'plan'}, null),
      // Its lead let go, its question still waits for the owner (task 454).
      ('asking, with no lead', _asking, null),
      (
        'asking what the owner may leave',
        const {
          'offers': [
            {'number': 1, 'state': 'may'},
          ],
        },
        TrackerShelf.backlog,
      ),
      (
        'closed with its question',
        const {'closed': '2026-12-07 10:00', ..._asking},
        TrackerShelf.archive,
      ),
      (
        'closed',
        const {'session': 'claude abc', 'closed': '2026-12-07 10:00'},
        TrackerShelf.archive,
      ),
    ]) {
      test('$state: ${shelf?.name ?? 'in progress'}', () {
        final ten = epic(10, more: more);
        final tasks = [
          for (final (at, status) in statuses.indexed)
            _item(11 + at, status: status, epic: 10),
        ];
        final placing = TrackerPlacing.of(_list([ten, ...tasks]));
        expect(placing.shelfOf(ten), shelf);
        for (final task in tasks) {
          expect(placing.shelfOf(task), shelf, reason: '${task.status}');
          expect(placing.epicOf(task), same(ten));
          // Apart in In progress: a task under way of an epic of the
          // Backlog, «задача работает вне эпика, она отделяется от эпика и
          // уходит в блок "В работе"» (the owner).
          final apart =
              shelf == TrackerShelf.backlog &&
              const {
                TrackerStatus.working,
                TrackerStatus.review,
                TrackerStatus.returned,
              }.contains(task.status);
          expect(placing.apart(task), apart, reason: '${task.status}');
          expect(
            placing.atWork(task),
            shelf == null || apart,
            reason: '${task.status}',
          );
        }
        final archived = _row(30, epic: 10);
        expect(placing.shelfOfArchived(archived), shelf);
        expect(placing.epicOfArchived(archived), same(ten));
      });
    }

    test('a task of an epic the list lacks stands by its status', () {
      final task = _item(11, status: 'deferred', epic: 99);
      final placing = TrackerPlacing.of(_list([task]));
      expect(placing.epicOf(task), isNull);
      expect(placing.shelfOf(task), TrackerShelf.deferred);
      expect(placing.shelfOfArchived(_row(30, epic: 99)), TrackerShelf.archive);
      expect(placing.shelfOfArchived(_row(31)), TrackerShelf.archive);
    });

    test('of an epic number two folders carry, the one holding it', () {
      final led = epic(
        50,
        more: {'folder': '50a', 'duplicate': true, 'session': 'claude abc'},
      );
      final open = epic(50, more: {'folder': '50b', 'duplicate': true});
      final inLed = _item(51, epic: 50, folder: '50a/51');
      final inOpen = _item(52, epic: 50, folder: '50b/52');
      final placing = TrackerPlacing.of(_list([led, open, inLed, inOpen]));
      expect(placing.epicOf(inLed), same(led));
      expect(placing.shelfOf(inLed), isNull);
      expect(placing.epicOf(inOpen), same(open));
      expect(placing.shelfOf(inOpen), TrackerShelf.backlog);
      expect(
        placing.epicOfArchived(_row(53, epic: 50, path: '50b/53')),
        same(open),
      );
    });

    test('the headings count the live tasks a block holds', () {
      final items = [
        epic(10, more: {'session': 'claude abc'}),
        _item(11, status: 'deferred', epic: 10),
        epic(20),
        _item(21, status: 'deferred', epic: 20, tags: ['ui']),
        _item(22, status: 'working', epic: 20),
        _item(30, status: 'deferred', type: null),
      ];
      final archive = [
        _row(23, epic: 20, tags: ['db']),
        _row(40),
      ];
      final list = _list(items);
      expect(trackerShelfCount(list, archive, TrackerShelf.backlog), 2);
      expect(trackerShelfCount(list, archive, TrackerShelf.deferred), 1);
      expect(
        trackerShelfCount(list, archive, TrackerShelf.archive),
        2,
        reason:
            'the archived task of an epic not closed stands in the archive '
            'too (task 136)',
      );
      expect(trackerTagCounts(list, archive, TrackerShelf.backlog), [
        ('db', 1),
        ('ui', 1),
      ], reason: 'the menu offers the tags of the archived under it too');
      expect(
        trackerTypelessAmong(list, archive, TrackerShelf.deferred),
        isTrue,
      );
      expect(
        trackerTypelessAmong(list, archive, TrackerShelf.backlog),
        isFalse,
      );
      expect(
        trackerTypelessAmong(list, [
          ...archive,
          _row(24, epic: 20, type: null),
        ], TrackerShelf.backlog),
        isTrue,
        reason: 'an archived task of a Backlog epic, typeless, under it',
      );
      expect(
        trackerTypelessAmong(list, [
          ...archive,
          _row(24, epic: 20, type: null),
        ], TrackerShelf.archive),
        isTrue,
        reason: 'the Archive\'s too, where it stands alone (task 136)',
      );
      expect(
        trackerHiddenCount(
          list,
          archive,
          TrackerShelf.backlog,
          const TrackerFilter(tags: {'ui'}),
        ),
        1,
        reason: 'the task at work it hides; the archived one is not counted',
      );
    });
  });

  test('the Backlog keeps the old keys, the others add their name', () {
    expect(TrackerShelf.backlog.keyOf('/dev/a'), '/dev/a');
    expect(TrackerShelf.deferred.keyOf('/dev/a'), '/dev/a@deferred');
    expect(TrackerShelf.archive.keyOf('/dev/a'), '/dev/a@archive');
  });

  test('the usual filter shows a task of every kind and status', () {
    const filter = TrackerFilter();
    expect(filter.usual, isTrue);
    for (final (status, type) in [
      ('open', 'feature'),
      ('working', 'bug'),
      ('deferred', 'debt'),
      ('done', 'feature'),
      ('open', null),
    ]) {
      expect(
        filter.shows(_item(1, status: status, type: type)),
        isTrue,
        reason: '$status $type',
      );
    }
    expect(filter.showsArchived(_row(1)), isTrue);
  });

  test('tags pass a task with any of them', () {
    const filter = TrackerFilter(tags: {'ui', 'DB'});
    expect(filter.usual, isFalse);
    expect(filter.shows(_item(1, tags: ['ui'])), isTrue);
    expect(filter.shows(_item(2, tags: ['db', 'net'])), isTrue, reason: 'case');
    expect(filter.shows(_item(3, tags: ['net'])), isFalse);
    expect(filter.shows(_item(4)), isFalse, reason: 'no tags');
    const archive = TrackerFilter(tags: {'ui'});
    expect(archive.showsArchived(_row(5, tags: ['UI'])), isTrue);
    expect(archive.showsArchived(_row(6, tags: ['net'])), isFalse);
  });

  test('search finds #12, 12 and words in the title', () {
    final twelve = _item(12, title: 'Login screen');
    final other = _item(13, title: 'Parser of logins');
    for (final words in ['#12', '12', ' 12 ']) {
      final filter = TrackerFilter(search: words);
      expect(filter.usual, isFalse, reason: words);
      expect(filter.shows(twelve), isTrue, reason: words);
      expect(filter.shows(other), isFalse, reason: words);
    }
    const login = TrackerFilter(search: 'LOGIN');
    expect(login.shows(twelve), isTrue);
    expect(login.shows(other), isTrue);
    expect(login.shows(_item(14, title: 'Menu')), isFalse);
    expect(const TrackerFilter(search: '  ').usual, isTrue);
    const archived = TrackerFilter(search: '#7');
    expect(archived.showsArchived(_row(7)), isTrue);
    expect(archived.showsArchived(_row(8)), isFalse);
  });

  test('typeless tasks hide by the no-kind flag', () {
    const bugs = TrackerFilter(hiddenTypes: {TrackerTypeKey.bug});
    expect(bugs.shows(_item(1, type: 'bug')), isFalse);
    expect(bugs.shows(_item(2, type: null)), isTrue);
    const none = TrackerFilter(hiddenTypes: {null});
    expect(none.usual, isFalse);
    expect(none.shows(_item(1, type: null)), isFalse);
    expect(none.shows(_item(2, type: 'feature')), isTrue);
    expect(none.showsArchived(_row(3, type: null)), isFalse);
    expect(none.showsArchived(_row(4, type: 'debt')), isTrue);
  });

  test('hidden counts the tasks of its block only', () {
    final list = _list([
      _item(1, type: 'bug'),
      _item(2, status: 'working', type: 'bug'),
      _item(3, status: 'deferred', type: 'bug'),
      _item(4, status: 'done', type: 'bug'),
      _item(5, isEpic: true, type: null),
      _item(6, isRelease: true, type: null),
      _item(7),
    ]);
    final archive = [_row(4, type: 'bug'), _row(8, type: 'bug'), _row(9)];
    const bugs = TrackerFilter(hiddenTypes: {TrackerTypeKey.bug});
    for (final shelf in TrackerShelf.values) {
      expect(
        trackerHiddenCount(list, archive, shelf, const TrackerFilter()),
        0,
        reason: shelf.name,
      );
    }
    expect(
      trackerHiddenCount(list, archive, TrackerShelf.backlog, bugs),
      1,
      reason: 'the open bug; the one at work is no block\'s',
    );
    expect(trackerHiddenCount(list, archive, TrackerShelf.deferred, bugs), 1);
    expect(
      trackerHiddenCount(list, archive, TrackerShelf.archive, bugs),
      2,
      reason: 'the closed bug once, and the archived one',
    );
    expect(
      trackerHiddenCount(
        list,
        archive,
        TrackerShelf.backlog,
        const TrackerFilter(search: '#7'),
      ),
      1,
      reason: 'epics and releases are not counted',
    );
  });

  test('tags are counted over the block, the more carried first', () {
    final list = _list([
      _item(1, tags: ['ui', 'db']),
      _item(2, tags: ['UI']),
      _item(3, status: 'deferred', tags: ['net']),
      _item(4, status: 'done', tags: ['old']),
      _item(5, isEpic: true, type: null, tags: ['epic']),
      _item(6, status: 'working', tags: ['busy']),
    ]);
    final archive = [
      _row(10, tags: ['db', 'Ui']),
      _row(11, isEpic: true, type: null, tags: ['epic']),
    ];
    expect(trackerTagCounts(list, archive, TrackerShelf.backlog), [
      ('ui', 2),
      ('db', 1),
    ]);
    expect(trackerTagCounts(list, archive, TrackerShelf.deferred), [
      ('net', 1),
    ]);
    expect(trackerTagCounts(list, archive, TrackerShelf.archive), [
      ('db', 1),
      ('old', 1),
      ('Ui', 1),
    ]);
  });

  test('a kindless task is told by its block', () {
    final list = _list([_item(1), _item(2, status: 'deferred', type: null)]);
    expect(trackerTypelessAmong(list, const [], TrackerShelf.backlog), isFalse);
    expect(trackerTypelessAmong(list, const [], TrackerShelf.deferred), isTrue);
    expect(trackerTypelessAmong(list, const [], TrackerShelf.archive), isFalse);
    expect(
      trackerTypelessAmong(list, [_row(3, type: null)], TrackerShelf.archive),
      isTrue,
    );
  });

  // The filter by a date field (task 425): a group of periods for each date
  // field of the block's types, an unticked period hiding its tasks.
  group('periods', () {
    final workflow = TrackerWorkflowRef.fromJson({
      'origin': 'project',
      'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
      'types': [
        trackerTypeJson(
          'post',
          fields: [
            trackerFieldJson('day', 'date', name: 'Day out'),
            trackerFieldJson('linkedin-day', 'date', name: 'LinkedIn day'),
          ],
        ),
        trackerTypeJson('feature'),
      ],
      'default_type': 'post',
    });
    final dates = TrackerDateFields.of(workflow);
    // Wednesday, 23 December 2026.
    final today = DateTime(2026, 12, 23, 10);
    TrackerFilter hiding(Map<String, Set<TrackerDatePeriod>> periods) =>
        TrackerFilter(hiddenPeriods: periods, dates: dates, today: today);
    TrackerItem post(int number, String? day, {String? linkedin}) => _item(
      number,
      type: 'post',
      fields: {'day': ?day, 'linkedin-day': ?linkedin},
    );
    List<int> shown(TrackerFilter filter, List<TrackerItem> items) => [
      for (final item in items)
        if (filter.shows(item)) item.number,
    ];
    final items = [
      post(1, '2026-12-20'),
      post(2, '2026-12-23'),
      post(3, '2026-12-26'),
      post(4, '2027-01-10'),
      post(5, null),
      _item(6),
      post(7, '23.12'),
    ];

    test('a hidden period hides its tasks', () {
      expect(hiding(const {}).narrows, isFalse);
      expect(shown(hiding(const {}), items), [1, 2, 3, 4, 5, 6, 7]);
      for (final (period, gone) in [
        (TrackerDatePeriod.before, 1),
        (TrackerDatePeriod.today, 2),
        (TrackerDatePeriod.week, 3),
        (TrackerDatePeriod.later, 4),
      ]) {
        final filter = hiding({
          'day': {period},
        });
        expect(filter.narrows, isTrue, reason: '$period');
        expect(shown(filter, items), [
          for (final item in items)
            if (item.number != gone) item.number,
        ], reason: '$period');
      }
      expect(
        hiding({'day': const {}}).narrows,
        isFalse,
        reason: 'a field with none hidden hides nothing',
      );
      expect(
        hiding({'day': const {}}),
        hiding(const {}),
        reason: 'as the same filter',
      );
      expect(
        hiding({
          'day': {TrackerDatePeriod.before},
        }),
        isNot(hiding(const {})),
      );
    });

    test('two date fields combine with and', () {
      final filter = hiding({
        'day': {TrackerDatePeriod.before},
        'linkedin-day': {TrackerDatePeriod.later},
      });
      expect(
        shown(filter, [
          post(1, '2026-12-20', linkedin: '2026-12-23'),
          post(2, '2026-12-23', linkedin: '2027-02-01'),
          post(3, '2026-12-23', linkedin: '2026-12-23'),
          post(4, '2026-12-23'),
        ]),
        [3, 4],
      );
    });

    test('bounds of the next seven days', () {
      final late = DateTime(2026, 12, 23, 23, 30);
      for (final (day, period) in [
        ('2026-12-22', TrackerDatePeriod.before),
        ('2026-12-23', TrackerDatePeriod.today),
        ('2026-12-24', TrackerDatePeriod.week),
        ('2026-12-30', TrackerDatePeriod.week),
        ('2026-12-31', TrackerDatePeriod.later),
      ]) {
        final item = post(1, day);
        expect(
          trackerDatePeriod(dates.dayOf(item, 'day'), late),
          period,
          reason: day,
        );
        for (final hidden in TrackerDatePeriod.values) {
          expect(
            TrackerFilter(
              hiddenPeriods: {
                'day': {hidden},
              },
              dates: dates,
              today: late,
            ).shows(item),
            hidden != period,
            reason: '$day with $hidden hidden',
          );
        }
      }
    });

    test('undated hides with none', () {
      final none = hiding({
        'day': {TrackerDatePeriod.none},
      });
      expect(shown(none, items), [
        1,
        2,
        3,
        4,
      ], reason: 'no value, a type of no such field, a value that does not do');
      final dated = hiding({
        'day': {
          TrackerDatePeriod.before,
          TrackerDatePeriod.today,
          TrackerDatePeriod.week,
          TrackerDatePeriod.later,
        },
      });
      expect(shown(dated, items), [5, 6, 7]);
      expect(
        shown(
          hiding({
            'gone': {TrackerDatePeriod.none},
          }),
          items,
        ),
        isEmpty,
        reason: 'a key no type has: every task of no day of it',
      );
    });

    test('each period counts the tasks of its block', () {
      final list = _list([
        ...items,
        _item(
          8,
          type: 'post',
          status: 'deferred',
          fields: {'day': '2026-12-20'},
        ),
        _item(20, isEpic: true, type: null),
      ]);
      final archive = [
        TrackerArchiveRow(
          number: 9,
          isEpic: false,
          status: TrackerStatus.done,
          title: 'Old post',
          epic: 20,
          path: 'archive/9',
          created: '2026-11-01T10:00:00+05:00',
          closed: '2026-11-30T14:02:11+05:00',
          commit: 'abc',
          type: TrackerTypeKey.fromWire('post'),
          fields: const {'day': '2026-12-26'},
        ),
      ];
      final counts = trackerPeriodCounts(
        list,
        archive,
        TrackerShelf.backlog,
        'day',
        dates: dates,
        today: today,
      );
      expect(counts, {
        TrackerDatePeriod.before: 1,
        TrackerDatePeriod.today: 1,
        TrackerDatePeriod.week: 2,
        TrackerDatePeriod.later: 1,
        TrackerDatePeriod.none: 3,
      }, reason: 'the deferred one is not of the block, the archived is');
      expect(
        trackerPeriodCounts(
          list,
          archive,
          TrackerShelf.backlog,
          'day',
          dates: dates,
          today: DateTime(2026, 12, 27, 10),
        )[TrackerDatePeriod.before],
        4,
        reason: 'counted from the day given',
      );
      expect(
        trackerPeriodCounts(
          list,
          archive,
          TrackerShelf.backlog,
          'gone',
          dates: dates,
          today: today,
        ),
        {
          for (final period in TrackerDatePeriod.values)
            period: period == TrackerDatePeriod.none ? 8 : 0,
        },
        reason: 'a key no type has: every task of no day of it',
      );
    });

    // «В работе» (task 448): the tasks at work, those waiting for the owner
    // whatever their status, and every one of its epics.
    test('in progress counts the tasks it holds', () {
      final post = TrackerTypeKey.fromWire('post');
      final list = _list([
        _item(1, type: 'post', fields: {'day': '2026-12-23'}),
        _item(
          2,
          type: 'post',
          status: 'working',
          fields: {'day': '2026-12-23'},
        ),
        _item(3, type: 'feature', status: 'review'),
        _item(20, isEpic: true, type: null, more: {'session': 'claude abc'}),
        _item(21, epic: 20, type: 'post', fields: {'day': '2027-02-01'}),
        _item(30, isEpic: true, type: null),
        _item(31, epic: 30, type: 'post'),
        _item(40, isRelease: true, type: null, more: {'at_gate': 'publish'}),
      ]);
      final archive = [_row(22, type: 'post', epic: 20), _row(32, epic: 30)];
      Map<TrackerDatePeriod, int> counts({TrackerWaits? waits}) =>
          trackerPeriodCounts(
            list,
            archive,
            TrackerShelf.working,
            'day',
            dates: dates,
            today: today,
            waits: waits,
          );
      expect(counts(), {
        TrackerDatePeriod.before: 0,
        TrackerDatePeriod.today: 1,
        TrackerDatePeriod.week: 0,
        TrackerDatePeriod.later: 1,
        TrackerDatePeriod.none: 2,
      }, reason: '2, 21, then 3 and the archived 22');
      bool waits(TrackerItem item) => item.number == 1 || item.number == 40;
      expect(
        counts(waits: waits)[TrackerDatePeriod.today],
        2,
        reason: 'the open one that waits too',
      );
      expect(trackerTypesAmong(list, archive, TrackerShelf.working), {
        post,
        TrackerTypeKey.feature,
      });
      final undated = TrackerFilter(
        hiddenPeriods: const {
          'day': {TrackerDatePeriod.none, TrackerDatePeriod.today},
        },
        dates: dates,
        today: today,
      );
      expect(
        trackerHiddenCount(
          list,
          archive,
          TrackerShelf.working,
          undated,
          waits: waits,
        ),
        3,
        reason: '1, 2 and 3: no release, no archived one',
      );
      expect(
        trackerHiddenCount(list, archive, TrackerShelf.backlog, undated),
        2,
        reason: "1 and 31: the Backlog's own",
      );
    });

    test("in progress keeps its choice apart from the Backlog's", () {
      expect(TrackerShelf.working.keyOf('/dev/a'), '/dev/a@working');
      final hidden = {
        '/dev/a@working': {
          'day': {TrackerDatePeriod.before},
        },
      };
      expect(trackerPeriodsOf(hidden, '/dev/a', TrackerShelf.working), {
        'day': {TrackerDatePeriod.before},
      });
      expect(trackerPeriodsOf(hidden, '/dev/a', TrackerShelf.backlog), isEmpty);
    });

    test('the archive has no period groups', () {
      final hidden = {
        '/dev/a': {
          'day': {TrackerDatePeriod.before},
        },
        '/dev/a@archive': {
          'day': {TrackerDatePeriod.before},
        },
      };
      expect(trackerPeriodsOf(hidden, '/dev/a', TrackerShelf.backlog), {
        'day': {TrackerDatePeriod.before},
      });
      expect(trackerPeriodsOf(hidden, '/dev/a', TrackerShelf.archive), isEmpty);
      expect(
        trackerPeriodsOf(hidden, '/dev/a', TrackerShelf.deferred),
        isEmpty,
      );
    });
  });
}
