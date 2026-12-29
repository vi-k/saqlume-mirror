import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_row_entries.dart';

import '../support/tracker_workflow_fixture.dart';

TrackerItem _item(
  int number, {
  String? status = 'open',
  int? epic,
  bool isEpic = false,
  bool isRelease = false,
  String? type = 'feature',
  String title = 'Task',
  Map<String, Object?> more = const {},
  String? day,
}) => TrackerItem.fromJson({
  'number': number,
  'folder': '$number',
  'is_epic': isEpic,
  'is_release': isRelease,
  'epic': epic,
  'title': title,
  'status': isEpic || isRelease ? null : status,
  'order': 1024 * (100 - number),
  'created': '2026-11-19 10:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'type': isEpic || isRelease ? null : type,
  'fields': ?(day == null ? null : {'day': day}),
  ...more,
});

TrackerArchiveRow _row(
  int number, {
  int? epic,
  bool isEpic = false,
  String closed = '2026-11-30T14:02:11+05:00',
  String? type = 'feature',
  int? closeOrder,
  String? day,
  Map<String, String>? fields,
}) => TrackerArchiveRow(
  number: number,
  isEpic: isEpic,
  status: isEpic ? null : TrackerStatus.done,
  title: 'Old $number',
  epic: epic,
  path: 'archive/$number',
  created: '2026-11-01T10:00:00+05:00',
  closed: closed,
  commit: 'abc',
  type: isEpic ? null : TrackerTypeKey.fromWire(type),
  closeOrder: closeOrder,
  fields: fields ?? {'day': ?day},
);

TrackerList _list(List<TrackerItem> items, {TrackerWorkflowRef? workflow}) =>
    TrackerList(
      project: '/dev/a',
      exists: true,
      revision: 1,
      items: items,
      aliases: const {},
      notes: null,
      workflow: workflow,
    );

/// [entries] as words a failure reads.
List<String> _said(List<TrackerRowEntry> entries) => [
  for (final entry in entries)
    switch (entry) {
      TrackerLooseTaskEntry(:final item) => 'task ${item.number}',
      TrackerEpicEntry(:final epic, :final folded, :final alone) =>
        'epic ${epic.number}${folded ? ' folded' : ''}${alone ? ' alone' : ''}',
      TrackerEpicTaskEntry(:final item, :final epic) =>
        'task ${item.number} of ${epic.number}',
      TrackerArchivedEpicEntry(:final row, :final alone) =>
        'archived epic ${row.number}${alone ? ' alone' : ''}',
      TrackerArchivedTaskEntry(:final row) =>
        'archived ${row.number}${row.epic == null ? '' : ' of ${row.epic}'}',
      TrackerGroupFoldEntry(
        :final epic,
        :final group,
        :final count,
        :final open,
        :final found,
      ) =>
        '${group.name} $count of ${epic.number}'
            '${open ? '' : ' folded'}${found ? ' found' : ''}',
    },
];

List<String> _entries(
  List<TrackerItem> items, {
  TrackerShelf shelf = TrackerShelf.backlog,
  List<TrackerArchiveRow> archive = const [],
  TrackerFilter filter = const TrackerFilter(),
  Set<int> folded = const {},
  Set<int> closedOpen = const {},
  Set<int> workingFolded = const {},
  Set<int> pendingFolded = const {},
  Set<int> here = const {},
  TrackerRowOrder? order,
  TrackerWorkflowRef? workflow,
  DateTime? today,
}) => _said(
  trackerRowEntries(
    list: _list(items, workflow: workflow),
    today: today,
    archive: archive,
    shelf: shelf,
    order: order,
    filter: filter,
    folds: TrackerEpicFolds(
      epics: folded,
      closedShown: closedOpen,
      // Folded at first (task 525): unfolded here, unless a case says so,
      // for the cases that are about the tasks.
      workingShown: {
        for (final item in items)
          if (item.isEpic && !workingFolded.contains(item.number)) item.number,
      },
      pendingShown: {
        for (final item in items)
          if (item.isEpic && !pendingFolded.contains(item.number)) item.number,
      },
    ),
    here: here,
  ),
);

const _led = {'session': 'claude abc'};

void main() {
  test('each block holds the tasks of its status by number, the archive by '
      'the time closed or the greater first', () {
    final items = [
      _item(9, status: 'deferred'),
      _item(5),
      _item(3, status: 'working'),
      _item(2, status: 'deferred'),
      _item(7, status: 'review'),
      _item(4, status: 'done'),
      _item(6, status: 'dropped'),
      _item(12),
      _item(11, isRelease: true),
    ];
    final archive = [
      _row(1, closed: '2026-11-01T10:00:00+05:00'),
      _row(8, closed: '2026-11-29T10:00:00+05:00'),
      _row(10, closed: '2026-11-15T10:00:00Z'),
      _row(4),
    ];
    expect(_entries(items, archive: archive), [
      'task 5',
      'task 12',
    ], reason: 'only the open ones: those at work are no backlog');
    expect(_entries(items, archive: archive, shelf: TrackerShelf.deferred), [
      'task 2',
      'task 9',
    ]);
    expect(
      _entries(
        items,
        archive: archive,
        shelf: TrackerShelf.archive,
        order: TrackerRowOrder.byNumber,
      ),
      ['archived 10', 'archived 8', 'task 6', 'task 4', 'archived 1'],
      reason: 'closed live tasks among archived ones, each number once',
    );
    expect(
      _entries(items, archive: archive, shelf: TrackerShelf.archive),
      ['archived 8', 'archived 10', 'archived 1', 'task 6', 'task 4'],
      reason:
          'the latest closed first, by the moment and not the text; those '
          'with no time at the end, the greater first (task 136)',
    );
  });

  test('epics stand among the tasks by number', () {
    final items = [
      _item(40, isEpic: true),
      _item(41, epic: 40),
      _item(20, isEpic: true),
      _item(21, epic: 20),
      _item(30, isEpic: true),
      _item(25),
      _item(50),
      _item(42, epic: 40, status: 'deferred'),
    ];
    expect(
      _entries(items),
      [
        'epic 20',
        'pending 1 of 20',
        'task 21 of 20',
        'task 25',
        'epic 30',
        'epic 40',
        'pending 2 of 40',
        'task 41 of 40',
        'task 42 of 40',
        'task 50',
      ],
      reason:
          'a live epic stands in the backlog without tasks, its '
          'deferred task with it',
    );
    expect(
      _entries(items, shelf: TrackerShelf.deferred),
      isEmpty,
      reason: 'the deferred task of an epic stands with its epic',
    );
  });

  test('an epic stands by its own state, every task of its with it', () {
    // «эпик располагается в блоках только по своему статусу, а не по
    // статусу задач. все задачи эпика, вне зависимости от состояния, идут
    // за эпиком» (the owner, task 168).
    final items = [
      _item(10, isEpic: true),
      _item(11, epic: 10, status: 'working'),
      _item(12, epic: 10),
      _item(13, epic: 10, status: 'deferred'),
      _item(14, epic: 10, status: 'waiting'),
      _item(20, isEpic: true, more: _led),
      _item(21, epic: 20, status: 'review'),
      _item(22, epic: 20, status: 'deferred'),
      _item(23, epic: 20),
      _item(30, isEpic: true, more: {'at_gate': 'plan'}),
      _item(31, epic: 30, status: 'deferred'),
      _item(40, isEpic: true, more: {'closed': '2026-12-07 10:00'}),
      _item(41, epic: 40, status: 'deferred'),
      _item(42, epic: 40, status: 'done'),
      _item(50, status: 'deferred'),
    ];
    expect(_entries(items), [
      'epic 10',
      'working 1 of 10',
      'task 11 of 10',
      'pending 3 of 10',
      'task 12 of 10',
      'task 14 of 10',
      'task 13 of 10',
    ], reason: 'one of the Backlog keeps its task at work too');
    expect(_entries(items, shelf: TrackerShelf.deferred), ['task 50']);
    expect(_entries(items, shelf: TrackerShelf.archive), [
      'epic 40',
      'task 42 of 40',
      'task 41 of 40',
    ], reason: 'a closed one with its deferred task, nothing folded');
  });

  test('the closed tasks of an epic fold under one row, folded at first', () {
    // «архивные можно сделать дополнительной свёрткой внутри эпика. так,
    // чтобы видеть работающие задачи. по умолчанию архивные свёрнуты» (the
    // owner, task 168).
    final items = [
      _item(10, isEpic: true),
      _item(11, epic: 10, status: 'dropped'),
      _item(13, epic: 10),
      _item(20, isEpic: true),
      _item(21, epic: 20),
    ];
    final archive = [_row(12, epic: 10), _row(14, epic: 10, type: 'bug')];
    expect(_entries(items, archive: archive), [
      'epic 10',
      'pending 1 of 10',
      'task 13 of 10',
      'closed 3 of 10 folded',
      'epic 20',
      'pending 1 of 20',
      'task 21 of 20',
    ], reason: 'no row with nothing closed');
    expect(_entries(items, archive: archive, closedOpen: {10}), [
      'epic 10',
      'pending 1 of 10',
      'task 13 of 10',
      'closed 3 of 10',
      'task 11 of 10',
      'archived 12 of 10',
      'archived 14 of 10',
      'epic 20',
      'pending 1 of 20',
      'task 21 of 20',
    ]);
    expect(_entries(items, archive: archive, closedOpen: {10}, folded: {10}), [
      'epic 10 folded',
      'epic 20',
      'pending 1 of 20',
      'task 21 of 20',
    ], reason: 'a folded epic hides the row too');
    expect(
      _entries(
        items,
        archive: archive,
        closedOpen: {10},
        filter: const TrackerFilter(hiddenTypes: {TrackerTypeKey.bug}),
      ),
      [
        'epic 10',
        'pending 1 of 10',
        'task 13 of 10',
        'closed 2 of 10',
        'task 11 of 10',
        'archived 12 of 10',
        'epic 20',
        'pending 1 of 20',
        'task 21 of 20',
      ],
      reason: 'the row counts those the filter shows',
    );
    expect(
      _entries(
        items,
        archive: archive,
        filter: const TrackerFilter(search: '12'),
      ),
      ['epic 10', 'closed 1 of 10 found', 'archived 12 of 10'],
      reason: 'what is looked for shows folded or not (task 525)',
    );
    expect(
      _entries(items, archive: archive, shelf: TrackerShelf.archive),
      ['archived 14 of 10', 'archived 12 of 10', 'task 11'],
      reason:
          'the closed tasks of an epic not closed stand in the archive too, '
          'each alone (task 136)',
    );
  });

  // «только показывать задачи и эпики сессии» (the owner, 2026-12-26, task
  // 567).
  test('what a session holds: its epics with all their tasks, a task of an '
      'epic it does not hold by itself', () {
    final items = [
      _item(10, isEpic: true),
      _item(11, epic: 10, status: 'working'),
      _item(12, epic: 10),
      _item(20, isEpic: true),
      _item(21, epic: 20, status: 'working'),
      _item(30, status: 'working'),
    ];
    final list = TrackerList(
      project: '/p',
      exists: true,
      revision: 1,
      items: items,
      aliases: const {},
      notes: null,
    );
    final places = trackerSessionPlaces(
      list,
      [
        for (final item in items)
          if (const [10, 11, 21, 30].contains(item.number)) item,
      ],
      archive: [_row(13, epic: 10)],
    );
    expect(
      {
        for (final (:item, :entries) in places)
          item.number: [
            for (final said in _said(entries))
              if (said.startsWith('task') || said.startsWith('archived')) said,
          ],
      },
      {
        10: ['task 11 of 10', 'task 12 of 10', 'archived 13 of 10'],
        21: isEmpty,
        30: isEmpty,
      },
    );
  });

  // «сделать отдельные разделы для В работе и для Открытых. итого три
  // раздела: В работе, В ожидании (или Ждут), Выполненные» and «внутри эпика
  // по умолчанию все разделы сделай свернутыми» (the owner, task 525).
  test('an epic\'s tasks stand by group, under way, pending, closed, each '
      'under a row that folds it', () {
    final items = [
      _item(10, isEpic: true),
      _item(16, epic: 10, status: 'deferred'),
      _item(14, epic: 10, status: 'done'),
      _item(13, epic: 10, status: 'working'),
      _item(11, epic: 10, status: 'deferred'),
      _item(12, epic: 10, status: 'waiting'),
      _item(15, epic: 10),
      _item(18, epic: 10, status: 'returned'),
      _item(20, isEpic: true),
      _item(21, epic: 20, status: 'deferred'),
    ];
    final archive = [_row(17, epic: 10)];
    expect(
      _said(
        trackerRowEntries(
          list: _list(items),
          archive: archive,
          shelf: TrackerShelf.backlog,
          filter: const TrackerFilter(),
        ),
      ),
      [
        'epic 10',
        'working 2 of 10 folded',
        'pending 4 of 10 folded',
        'closed 2 of 10 folded',
        'epic 20',
        'pending 1 of 20 folded',
      ],
      reason: 'as at first: all folded, a row only over a group not empty',
    );
    expect(_entries(items, archive: archive, pendingFolded: {10, 20}), [
      'epic 10',
      'working 2 of 10',
      'task 13 of 10',
      'task 18 of 10',
      'pending 4 of 10 folded',
      'closed 2 of 10 folded',
      'epic 20',
      'pending 1 of 20 folded',
    ]);
    expect(_entries(items, archive: archive, workingFolded: {10}), [
      'epic 10',
      'working 2 of 10 folded',
      'pending 4 of 10',
      'task 12 of 10',
      'task 15 of 10',
      'task 11 of 10',
      'task 16 of 10',
      'closed 2 of 10 folded',
      'epic 20',
      'pending 1 of 20',
      'task 21 of 20',
    ], reason: 'a group folds alone, in its own epic; those put off last');
    expect(_entries(items, archive: archive, shelf: TrackerShelf.archive), [
      'archived 17 of 10',
      'task 14',
    ], reason: 'an open epic is no archive\'s, its closed tasks are, alone');
  });

  // As the block In progress holds it (task 525).
  test('a task not begun that waits for the owner stands with those under '
      'way', () {
    final items = [
      _item(10, isEpic: true),
      _item(11, epic: 10),
      _item(12, epic: 10, more: {'woke': '2026-12-01 10:00'}),
      _item(
        13,
        epic: 10,
        more: {
          'offers': [
            {'number': 1, 'state': 'ask'},
          ],
        },
      ),
    ];
    expect(_entries(items, pendingFolded: {10}), [
      'epic 10',
      'working 2 of 10',
      'task 12 of 10',
      'task 13 of 10',
      'pending 1 of 10 folded',
    ]);
  });

  // The row over a task says its state, and the task's pill does not repeat
  // it (task 525): under a folded epic there is no such row.
  test('a task knows the row of its group over it', () {
    final items = [
      _item(10, isEpic: true),
      _item(11, epic: 10, status: 'working'),
      _item(12, epic: 10),
      _item(13, epic: 10, status: 'done'),
    ];
    List<TrackerEpicGroup?> under({bool folded = false}) => [
      for (final entry in trackerRowEntries(
        list: _list(items),
        archive: [_row(14, epic: 10)],
        shelf: TrackerShelf.backlog,
        filter: const TrackerFilter(),
        folds: TrackerEpicFolds(
          epics: {if (folded) 10},
          workingShown: const {10},
          pendingShown: const {10},
          closedShown: const {10},
        ),
        here: const {11, 12, 13, 14},
      ))
        if (entry
            case TrackerEpicTaskEntry(:final under) ||
                TrackerArchivedTaskEntry(:final under))
          under,
    ];
    expect(under(), [
      TrackerEpicGroup.working,
      TrackerEpicGroup.pending,
      TrackerEpicGroup.closed,
      TrackerEpicGroup.closed,
    ]);
    expect(under(folded: true), [null, null, null, null]);
  });

  // «при открытии вкладки со свернутой задачей временно разворачивать,
  // чтобы выделить её. это касается и новой свертки, и свертки закрытых
  // задач, и самого свернутого эпика. можно показывать не все задачи
  // свернутого списка, а только этот открытый» (the owner, task 245).
  test('a folded group or epic keeps the task whose tab is on screen', () {
    final items = [
      _item(10, isEpic: true),
      _item(11, epic: 10),
      _item(12, epic: 10),
      _item(13, epic: 10, status: 'deferred'),
      _item(14, epic: 10, status: 'done'),
    ];
    final archive = [_row(15, epic: 10)];
    expect(_entries(items, archive: archive, pendingFolded: {10}, here: {12}), [
      'epic 10',
      'pending 3 of 10 folded',
      'task 12 of 10',
      'closed 2 of 10 folded',
    ]);
    expect(_entries(items, archive: archive, here: {15}), [
      'epic 10',
      'pending 3 of 10',
      'task 11 of 10',
      'task 12 of 10',
      'task 13 of 10',
      'closed 2 of 10 folded',
      'archived 15 of 10',
    ], reason: 'an archived one too');
    expect(_entries(items, archive: archive, folded: {10}, here: {13}), [
      'epic 10 folded',
      'task 13 of 10',
    ], reason: 'a folded epic: the task alone, no row of a group');
    expect(_entries(items, archive: archive, folded: {10}, here: {99}), [
      'epic 10 folded',
    ]);
    expect(
      _entries(
        items,
        archive: archive,
        pendingFolded: {10},
        here: {12},
        filter: const TrackerFilter(search: '11'),
      ),
      ['epic 10', 'pending 1 of 10 found', 'task 11 of 10'],
      reason: 'the filter is stronger: a task it hides stays hidden',
    );
  });

  // Every section is folded at first (task 525), and a search answered with
  // the epic's heading and a count, not with the task (its review).
  test('what the block looks for shows under a folded group', () {
    const tagged = {
      'tags': ['ui'],
    };
    final items = [
      _item(10, isEpic: true),
      _item(11, epic: 10, status: 'working', more: tagged),
      _item(12, epic: 10),
      _item(13, epic: 10, status: 'done', more: tagged),
    ];
    List<String> entries(TrackerFilter filter, {Set<int> folded = const {}}) =>
        _said(
          trackerRowEntries(
            list: _list(items),
            archive: const [],
            shelf: TrackerShelf.backlog,
            filter: filter,
            folds: TrackerEpicFolds(epics: folded),
          ),
        );
    expect(entries(const TrackerFilter(search: '12')), [
      'epic 10',
      'pending 1 of 10 found',
      'task 12 of 10',
    ]);
    expect(entries(const TrackerFilter(tags: {'ui'})), [
      'epic 10',
      'working 1 of 10 found',
      'task 11 of 10',
      'closed 1 of 10 found',
      'task 13 of 10',
    ]);
    expect(entries(const TrackerFilter(search: '12'), folded: {10}), [
      'epic 10 folded',
    ], reason: 'the epic the owner folded stays folded');
    expect(entries(const TrackerFilter(hiddenTypes: {TrackerTypeKey.bug})), [
      'epic 10',
      'working 1 of 10 folded',
      'pending 1 of 10 folded',
      'closed 1 of 10 folded',
    ], reason: 'a kind hidden looks for nothing');
    expect(entries(const TrackerFilter(search: '  ')), [
      'epic 10',
      'working 1 of 10 folded',
      'pending 1 of 10 folded',
      'closed 1 of 10 folded',
    ]);
  });

  // Words typed look for the epic itself too (task 492): by its number,
  // its title and its fields, whatever of its tasks they find; what is
  // chosen about tasks alone leaves an epic of none out, as before.
  test('a search finds an epic by its number, its title and its fields', () {
    final workflow = TrackerWorkflowRef.fromJson({
      'origin': 'project',
      'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
      'types': [trackerTypeJson('feature')],
      'default_type': 'feature',
      'epic_fields': [trackerFieldJson('tickets', 'text')],
    });
    TrackerFilter typed(
      String search, {
      Set<String> tags = const {},
      Set<TrackerTypeKey?> hiddenTypes = const {},
    }) => TrackerFilter(
      search: search,
      tags: tags,
      hiddenTypes: hiddenTypes,
      workflow: workflow,
    );
    const fields = {
      'fields': {'tickets': 'TT-3365, TT-3367', 'gone': 'TT-1'},
    };
    final live = [
      _item(10, isEpic: true, more: fields),
      _item(11, epic: 10),
      _item(20, isEpic: true),
    ];
    for (final words in ['#10', '10', '3367', 'tt-3365']) {
      expect(_entries(live, filter: typed(words)), ['epic 10'], reason: words);
    }
    for (final words in ['#3367', '336', 'TT-1', '#1']) {
      expect(_entries(live, filter: typed(words)), isEmpty, reason: words);
    }
    expect(_entries(live, filter: typed('3367', tags: {'ui'})), isEmpty);
    expect(_entries(live, filter: typed('3367', hiddenTypes: {null})), isEmpty);

    // In progress, and the Archive by a closed epic of the list and by a row.
    final led = [
      _item(10, isEpic: true, more: {...fields, ..._led}),
      _item(20, isEpic: true, more: _led),
    ];
    List<int> working(String words) => [
      for (final place in trackerWorkingPlaces(
        _list(led, workflow: workflow),
        waitingOnly: false,
        filter: typed(words),
      ))
        place.item.number,
    ];
    expect(working('3367'), [10]);
    expect(working('3368'), isEmpty);
    final closed = [
      _item(10, isEpic: true, more: {...fields, 'closed': '2026-12-07 10:00'}),
      _item(20, isEpic: true, more: {'closed': '2026-12-07 10:00'}),
    ];
    final archive = [
      _row(30, isEpic: true, fields: const {'tickets': 'TT-3367'}),
      _row(31, isEpic: true),
    ];
    expect(
      _entries(
        closed,
        archive: archive,
        shelf: TrackerShelf.archive,
        filter: typed('3367'),
      ),
      unorderedEquals(['epic 10', 'archived epic 30']),
    );
  });

  test('a closed epic of the archive keeps its task on screen once folded', () {
    final items = [
      _item(40, isEpic: true, more: {'closed': '2026-12-07 10:00'}),
      _item(41, epic: 40, status: 'done'),
      _item(42, epic: 40, status: 'dropped'),
    ];
    expect(
      _entries(items, shelf: TrackerShelf.archive, folded: {40}, here: {41}),
      ['epic 40 folded', 'task 41 of 40'],
    );
    expect(_entries(items, shelf: TrackerShelf.archive), [
      'epic 40',
      'task 42 of 40',
      'task 41 of 40',
    ], reason: 'no group in the archive');
  });

  test('the archive holds closed epics, archived ones with their tasks', () {
    final items = [
      _item(20, isEpic: true),
      _item(21, epic: 20),
      _item(
        22,
        epic: 20,
        status: 'done',
        more: {'closed': '2026-12-01T09:00:00+05:00'},
      ),
      _item(24, isEpic: true, more: {'closed': '2026-12-02T10:00:00+05:00'}),
    ];
    final archive = [
      _row(30, isEpic: true),
      _row(31, epic: 30),
      _row(23, epic: 20),
      _row(12, isEpic: true),
      _row(13, epic: 12),
      _row(14, epic: 12),
      _row(40, epic: 99),
    ];
    expect(
      _entries(items, archive: archive, shelf: TrackerShelf.archive),
      [
        'epic 24',
        'task 22',
        'archived 40 of 99',
        'archived epic 30',
        'archived 31 of 30',
        'archived 23 of 20',
        'archived epic 12',
        'archived 14 of 12',
        'archived 13 of 12',
      ],
      reason:
          'by the time closed: an epic a section on its own time, the closed '
          'tasks of an open one alone; one second by the greater number',
    );
    expect(
      _entries(
        items,
        archive: archive,
        shelf: TrackerShelf.archive,
        order: TrackerRowOrder.byNumber,
      ),
      [
        'archived 40 of 99',
        'archived 31 of 30',
        'archived epic 30 alone',
        'epic 24 alone',
        'archived 23 of 20',
        'task 22',
        'archived 14 of 12',
        'archived 13 of 12',
        'archived epic 12 alone',
      ],
      reason:
          'by number no sections: «эпик отдельно, его задачи отдельно, '
          'ровно по своим номерам» (the owner, task 136)',
    );
    expect(
      _entries(items, archive: archive, closedOpen: {20}),
      [
        'epic 20',
        'pending 1 of 20',
        'task 21 of 20',
        'closed 2 of 20',
        'task 22 of 20',
        'archived 23 of 20',
      ],
      reason:
          'archived and closed epics are the archive\'s, the closed '
          'tasks of an open one its own',
    );
  });

  // «последние первыми» (the owner, task 136).
  test('the archive by the time closed: one second by the order closed, '
      'else the greater number; no time at the end', () {
    const second = '2026-12-01T10:00:00+05:00';
    final archive = [
      _row(1, closed: '2026-11-30 10:00'),
      _row(2, closed: second),
      _row(5, closed: second, closeOrder: 2),
      _row(7, closed: second, closeOrder: 1),
      _row(8, closed: '2026-12-01T09:59:59+05:00'),
    ];
    expect(
      _entries(const [], archive: archive, shelf: TrackerShelf.archive),
      ['archived 5', 'archived 7', 'archived 2', 'archived 8', 'archived 1'],
      reason:
          'the later of one second has the greater order; with it known '
          'for one only, the greater number; a stamp the helper does not '
          'read is no time',
    );
    expect(
      _entries(
        const [],
        archive: archive,
        shelf: TrackerShelf.archive,
        order: TrackerRowOrder.byNumber,
      ),
      ['archived 8', 'archived 7', 'archived 5', 'archived 2', 'archived 1'],
    );
  });

  test('a closed epic stands a section on its own time, its tasks in it by '
      'theirs; by number each on its own', () {
    final items = [
      _item(40, isEpic: true, more: {'closed': '2026-12-02T10:00:00+05:00'}),
      _item(
        41,
        epic: 40,
        status: 'done',
        more: {'closed': '2026-12-02T11:00:00+05:00'},
      ),
      _item(
        42,
        epic: 40,
        status: 'dropped',
        more: {'closed': '2026-12-02T09:00:00+05:00'},
      ),
      _item(50, status: 'done', more: {'closed': '2026-12-02T10:30:00+05:00'}),
    ];
    final archive = [
      _row(43, epic: 40, closed: '2026-12-02T08:00:00+05:00'),
      _row(30, closed: '2026-12-03T08:00:00+05:00'),
    ];
    expect(_entries(items, archive: archive, shelf: TrackerShelf.archive), [
      'archived 30',
      'task 50',
      'epic 40',
      'task 41 of 40',
      'task 42 of 40',
      'archived 43 of 40',
    ], reason: 'a task closed after its epic stays in its section');
    expect(
      _entries(
        items,
        archive: archive,
        shelf: TrackerShelf.archive,
        folded: {40},
      ),
      ['archived 30', 'task 50', 'epic 40 folded'],
    );
    expect(
      _entries(
        items,
        archive: archive,
        shelf: TrackerShelf.archive,
        folded: {40},
        order: TrackerRowOrder.byNumber,
      ),
      [
        'task 50',
        'archived 43 of 40',
        'task 42',
        'task 41',
        'epic 40 alone',
        'archived 30',
      ],
      reason: 'by number nothing folds: a fold of the epic is kept for later',
    );
  });

  test('by number an epic no task of whose the filter shows goes while it '
      'narrows', () {
    final archive = [
      _row(30, isEpic: true),
      _row(31, epic: 30, type: 'bug'),
      _row(12, isEpic: true),
      _row(13, epic: 12),
    ];
    const noBugs = TrackerFilter(hiddenTypes: {TrackerTypeKey.bug});
    for (final order in [TrackerRowOrder.byClosed, TrackerRowOrder.byNumber]) {
      expect(
        _entries(
          const [],
          archive: archive,
          shelf: TrackerShelf.archive,
          order: order,
          filter: noBugs,
        ),
        switch (order) {
          TrackerRowOrderByClosed() => [
            'archived epic 12',
            'archived 13 of 12',
          ],
          _ => ['archived 13 of 12', 'archived epic 12 alone'],
        },
        reason: '$order',
      );
    }
    expect(
      _entries(
        const [],
        archive: archive,
        shelf: TrackerShelf.archive,
        order: TrackerRowOrder.byNumber,
      ),
      [
        'archived 31 of 30',
        'archived epic 30 alone',
        'archived 13 of 12',
        'archived epic 12 alone',
      ],
    );
  });

  test('a section the filter empties goes only while it narrows', () {
    final items = [
      _item(20, isEpic: true),
      _item(21, epic: 20, type: 'bug'),
      _item(25, isEpic: true),
      _item(26),
    ];
    final archive = [_row(30, isEpic: true)];
    expect(_entries(items, archive: archive), [
      'epic 20',
      'pending 1 of 20',
      'task 21 of 20',
      'epic 25',
      'task 26',
    ], reason: 'no narrowing: empty sections stand');
    const noBugs = TrackerFilter(hiddenTypes: {TrackerTypeKey.bug});
    expect(noBugs.narrows, isTrue);
    expect(_entries(items, archive: archive, filter: noBugs), ['task 26']);
    expect(_entries(items, archive: archive, shelf: TrackerShelf.archive), [
      'archived epic 30',
    ]);
    expect(
      _entries(
        items,
        archive: archive,
        shelf: TrackerShelf.archive,
        filter: noBugs,
      ),
      isEmpty,
    );
    expect(const TrackerFilter().narrows, isFalse);
    for (final narrowing in [
      const TrackerFilter(search: '26'),
      const TrackerFilter(tags: {'ui'}),
      const TrackerFilter(hiddenTypes: {null}),
    ]) {
      expect(narrowing.narrows, isTrue);
    }
  });

  test('a folded epic is one entry', () {
    final items = [
      _item(20, isEpic: true),
      _item(21, epic: 20),
      _item(22, epic: 20, status: 'deferred'),
    ];
    expect(_entries(items, folded: {20}), ['epic 20 folded']);
    expect(
      _entries(
        items,
        folded: {20},
        filter: const TrackerFilter(hiddenTypes: {TrackerTypeKey.bug}),
      ),
      ['epic 20 folded'],
      reason: 'it keeps a task the filter shows',
    );
  });

  // «Блок „В работе“» of
  // `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`.
  group('in progress', () {
    final workflow = TrackerWorkflowRef.fromJson(const {
      'origin': 'standard',
      'problems': <Object?>[],
      'cycles': {
        'task': [
          {'id': 'build', 'name': 'Build', 'gate': false},
          {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
        ],
        'epic': [
          {'id': 'plan', 'name': 'Plan', 'gate': true},
        ],
      },
    });

    List<int> numbers(List<TrackerItem> items) => [
      for (final item in items) item.number,
    ];

    final items = [
      _item(1),
      _item(2, status: 'working'),
      _item(3, status: 'review'),
      _item(4, status: 'returned'),
      _item(5, status: 'deferred'),
      _item(6, status: 'done'),
      _item(7, isEpic: true),
      _item(8, isEpic: true, more: {'at_gate': 'plan'}),
      _item(9, isRelease: true, more: {'at_gate': 'acceptance'}),
      _item(10, isRelease: true),
      _item(11, status: 'working', epic: 8),
      _item(12, status: 'review', epic: 7),
    ];

    test('in progress holds working, waiting and returned tasks and the '
        'epics and releases at a gate', () {
      expect(numbers(trackerWorkingItems(_list(items), waitingOnly: false)), [
        3,
        8,
        9,
        12,
        2,
        4,
        11,
      ], reason: 'those waiting first, then the rest, each by number');
    });

    // A place as words a failure reads: a section its epic and its rows.
    List<String> places(List<TrackerWorkingPlace> places) => [
      for (final (:item, :entries) in places)
        item.isEpic
            ? 'epic ${item.number}'
                  '${entries.isEmpty ? '' : ': ${_said(entries).join(', ')}'}'
            : '${item.isRelease ? 'release' : 'task'} ${item.number}',
    ];

    test('an epic of the block stands with every task of its; one under way '
        'of an epic of the Backlog stands alone', () {
      // «задача работает вне эпика, она отделяется от эпика и уходит в
      // блок "В работе" отдельно без эпика» (the owner, task 168).
      final more = [
        ...items,
        _item(13, status: 'working', epic: 7),
        _item(14, status: 'open', epic: 7),
        _item(15, status: 'working', epic: 99),
        _item(16, isEpic: true, more: _led),
        _item(17, status: 'deferred', epic: 16),
        _item(18, status: 'open', epic: 16),
        _item(19, status: 'done', epic: 16),
        _item(21, status: 'waiting', epic: 16),
      ];
      final archive = [_row(20, epic: 16), _row(22, epic: 7)];
      expect(
        places(
          trackerWorkingPlaces(
            _list(more),
            waitingOnly: false,
            archive: archive,
          ),
        ),
        [
          'task 3',
          'epic 8: working 1 of 8 folded',
          'release 9',
          'task 12',
          'task 2',
          'task 4',
          'task 13',
          'task 15',
          'epic 16: pending 3 of 16 folded, closed 2 of 16 folded',
        ],
        reason:
            'a task of an epic the list lacks stands alone, a led epic '
            'with all its tasks',
      );
      expect(
        places(
          trackerWorkingPlaces(
            _list(more),
            waitingOnly: true,
            archive: archive,
          ),
        ),
        ['task 3', 'epic 8', 'release 9', 'task 12'],
        reason: 'an epic at a gate stands alone with none of its waiting',
      );
      expect(
        numbers(trackerWorkingItems(_list(more), waitingOnly: false)),
        [3, 8, 9, 12, 2, 4, 11, 13, 15, 17, 18, 19, 21],
        reason:
            'the heading counts the live tasks, each once, and those at '
            'a gate',
      );
    });

    test('an epic number two folders carry stands in each with the tasks '
        'inside it, by folder', () {
      final two = [
        _item(
          50,
          isEpic: true,
          more: {'folder': '50b', 'duplicate': true, ..._led},
        ),
        _item(
          50,
          isEpic: true,
          more: {'folder': '50a', 'duplicate': true, ..._led},
        ),
        _item(52, status: 'working', epic: 50, more: {'folder': '50b/52'}),
        _item(51, status: 'working', epic: 50, more: {'folder': '50a/51'}),
      ];
      expect(
        [
          for (final (:item, :entries) in trackerWorkingPlaces(
            _list(two),
            waitingOnly: false,
          ))
            '${item.folder}: ${_said(entries).join(', ')}',
        ],
        ['50a: working 1 of 50 folded', '50b: working 1 of 50 folded'],
      );
    });

    test('waiting for me keeps a section its waiting tasks, none closed', () {
      // «Ждут меня» shows only those waiting (task 168's review): the closed
      // and archived tasks of the section stay out.
      final led = [
        _item(30, isEpic: true, more: _led),
        _item(31, status: 'review', epic: 30),
        _item(32, status: 'done', epic: 30),
        _item(34, status: 'working', epic: 30),
      ];
      final archive = [_row(33, epic: 30)];
      expect(
        places(
          trackerWorkingPlaces(
            _list(led),
            waitingOnly: false,
            archive: archive,
          ),
        ),
        ['epic 30: working 2 of 30 folded, closed 2 of 30 folded'],
      );
      expect(
        places(
          trackerWorkingPlaces(
            _list(led),
            waitingOnly: false,
            archive: archive,
            folds: const TrackerEpicFolds(closedShown: {30}),
          ),
        ),
        [
          'epic 30: working 2 of 30 folded, '
              'closed 2 of 30, task 32 of 30, archived 33 of 30',
        ],
      );
      expect(
        places(
          trackerWorkingPlaces(_list(led), waitingOnly: true, archive: archive),
        ),
        ['epic 30: working 1 of 30 found, task 31 of 30'],
        reason: 'the task that waits, not only its count (task 525)',
      );
    });

    test('waiting for me keeps only those waiting', () {
      expect(numbers(trackerWorkingItems(_list(items), waitingOnly: true)), [
        3,
        8,
        9,
        12,
      ]);
    });

    test('an epic with a question and no lead stands where it is counted', () {
      // The owner let its lead go before they answered (task 454): the
      // heading counted it, and no row said what waits.
      final asking = [
        _item(
          40,
          isEpic: true,
          more: {
            'offers': [
              {'number': 1, 'state': 'ask'},
            ],
          },
        ),
        _item(41, epic: 40),
        _item(42, status: 'working', epic: 40),
        _item(43, isEpic: true),
      ];
      expect(numbers(trackerWorkingItems(_list(asking), waitingOnly: true)), [
        40,
      ]);
      expect(places(trackerWorkingPlaces(_list(asking), waitingOnly: true)), [
        'epic 40',
      ]);
      expect(places(trackerWorkingPlaces(_list(asking), waitingOnly: false)), [
        'epic 40: working 1 of 40 folded, pending 1 of 40 folded',
      ], reason: 'its tasks with it, the one at work not apart');
      expect(
        _said(
          trackerRowEntries(
            list: _list(asking),
            archive: const [],
            filter: const TrackerFilter(),
            shelf: TrackerShelf.backlog,
          ),
        ),
        ['epic 43'],
        reason: 'in one block, not two',
      );
    });

    test('an accepted task on review does not wait', () {
      final accepted = _item(
        20,
        status: 'review',
        more: {
          'stage': 'acceptance',
          'entered': ['build', 'acceptance'],
          'accepted': 'acceptance',
          'marked': true,
          'wait_since': 3,
          'session': 'claude abc',
        },
      );
      final list = TrackerList(
        project: '/dev/a',
        exists: true,
        revision: 1,
        items: [
          accepted,
          _item(21, status: 'review'),
        ],
        aliases: const {},
        notes: null,
        workflow: workflow,
      );
      expect(numbers(trackerWorkingItems(list, waitingOnly: false)), [21, 20]);
      expect(numbers(trackerWorkingItems(list, waitingOnly: true)), [21]);
      // Its holder gone, the word waits for the owner again.
      expect(
        numbers(
          trackerWorkingItems(list, waitingOnly: true, heardLive: (_) => false),
        ),
        [20, 21],
      );
      // The block's places hear it the same.
      expect(places(trackerWorkingPlaces(list, waitingOnly: true)), [
        'task 21',
      ]);
      expect(
        places(
          trackerWorkingPlaces(
            list,
            waitingOnly: true,
            heardLive: (_) => false,
          ),
        ),
        ['task 20', 'task 21'],
      );
    });

    test('a waiting task of a hidden kind stands here', () {
      // The tracker block's filter is not this block's: a bug hidden there
      // still waits for the owner here (Review Focus 3).
      expect(
        numbers(
          trackerWorkingItems(
            _list([_item(30, status: 'review', type: 'bug')]),
            waitingOnly: true,
          ),
        ),
        [30],
      );
    });
  });

  // The order by a date field (task 425): the days to come first, the
  // nearest first, then those gone, the freshest first, then those of no day
  // by number.
  group('by day', () {
    final workflow = TrackerWorkflowRef.fromJson({
      'origin': 'project',
      'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
      'types': [
        trackerTypeJson(
          'post',
          fields: [trackerFieldJson('day', 'date', name: 'Day out')],
        ),
        trackerTypeJson('feature'),
      ],
      'default_type': 'post',
    });
    // Wednesday, 23 December 2026, late.
    final today = DateTime(2026, 12, 23, 23, 30);
    const byDay = TrackerRowOrderByDay('day');
    List<String> entries(
      List<TrackerItem> items, {
      List<TrackerArchiveRow> archive = const [],
      TrackerShelf shelf = TrackerShelf.backlog,
      TrackerFilter filter = const TrackerFilter(),
    }) => _entries(
      items,
      archive: archive,
      shelf: shelf,
      filter: filter,
      order: byDay,
      workflow: workflow,
      today: today,
    );

    test('by day: future up, past down, undated last by number', () {
      final items = [
        _item(1, type: 'post', day: '2026-12-25'),
        _item(2, type: 'post', day: '2026-12-23'),
        _item(3, type: 'post', day: '2026-12-20'),
        _item(4, type: 'post', day: '2026-12-22'),
        _item(5, type: 'post'),
        _item(6, type: 'post', day: '23.12'),
        _item(7, type: 'post', day: '2027-01-01'),
        // A feature has no day: a value of no field of its is no day.
        _item(8, day: '2026-12-24'),
        // A task of no type goes by the post, the default.
        _item(9, type: null, day: '2026-12-24'),
        _item(10, type: 'post', day: '2026-12-25'),
      ];
      expect(entries(items), [
        'task 2',
        'task 9',
        'task 1',
        'task 10',
        'task 7',
        'task 4',
        'task 3',
        'task 5',
        'task 6',
        'task 8',
      ]);
      expect(_entries(items, workflow: workflow, today: today), [
        for (var n = 1; n <= 10; n++) 'task $n',
      ], reason: 'by number, the default');
      expect(
        _entries(
          items,
          order: const TrackerRowOrderByDay('gone'),
          workflow: workflow,
          today: today,
        ),
        [for (var n = 1; n <= 10; n++) 'task $n'],
        reason: 'a key no type has: every task of no day, by number',
      );
    });

    test('an epic stands by the earliest future day of its live tasks', () {
      final items = [
        _item(1, type: 'post', day: '2026-12-26'),
        _item(2, type: 'post', day: '2026-12-24'),
        _item(10, isEpic: true),
        _item(11, epic: 10, type: 'post', day: '2026-12-28'),
        _item(12, epic: 10, type: 'post', day: '2026-12-24'),
        _item(13, epic: 10, type: 'post', day: '2026-12-20'),
        _item(14, epic: 10, type: 'post'),
        _item(20, isEpic: true),
      ];
      final archive = [
        // Archived, it counts for nothing: else the epic would stand today,
        // before task 2.
        _row(15, epic: 10, type: 'post', day: '2026-12-23'),
        _row(16, epic: 10, type: 'post', day: '2026-12-30'),
      ];
      expect(entries(items, archive: archive), [
        'task 2',
        'epic 10',
        'pending 4 of 10',
        'task 12 of 10',
        'task 11 of 10',
        'task 13 of 10',
        'task 14 of 10',
        'closed 2 of 10 folded',
        'task 1',
        'epic 20',
      ]);
      expect(
        entries(
          items,
          archive: archive,
        ).where((entry) => entry.startsWith('archived')),
        isEmpty,
        reason: 'the closed are folded',
      );
    });

    test('an epic with only past days stands by the latest', () {
      final items = [
        _item(3, type: 'post', day: '2026-12-15'),
        _item(4, type: 'post', day: '2026-12-30'),
        _item(20, isEpic: true),
        _item(21, epic: 20, type: 'post', day: '2026-12-10'),
        _item(22, epic: 20, type: 'post', day: '2026-12-18'),
      ];
      expect(entries(items), [
        'task 4',
        'epic 20',
        'pending 2 of 20',
        'task 22 of 20',
        'task 21 of 20',
        'task 3',
      ]);
    });

    test('the archive orders by a day field', () {
      final items = [
        _item(
          4,
          type: 'post',
          status: 'done',
          day: '2026-12-21',
          more: {'closed': '2026-12-21T18:00:00+05:00'},
        ),
      ];
      final archive = [
        _row(1, type: 'post', day: '2026-12-01'),
        _row(2, type: 'post', day: '2026-12-31'),
        _row(3, type: 'post'),
        _row(5, type: 'post', day: '2026-12-22'),
        _row(30, isEpic: true),
        _row(31, epic: 30, type: 'post', day: '2026-12-10'),
      ];
      expect(entries(items, archive: archive, shelf: TrackerShelf.archive), [
        'archived 2',
        'archived 5',
        'task 4',
        'archived 31 of 30',
        'archived 1',
        'archived epic 30 alone',
        'archived 3',
      ], reason: 'each at its own day, the undated the greater first');
    });

    // «В работе» (task 448).
    group('in progress', () {
      final working = [
        _item(1, type: 'post', status: 'review'),
        _item(2, type: 'post', status: 'review', day: '2026-12-28'),
        _item(3, type: 'post', status: 'working', day: '2026-12-24'),
        _item(4, type: 'post', status: 'working', day: '2026-12-20'),
        _item(5, isRelease: true, more: {'at_gate': 'publish'}),
        _item(10, isEpic: true, more: _led),
        _item(11, epic: 10, type: 'post', day: '2026-12-30'),
        _item(12, epic: 10, type: 'post', status: 'working', day: '2026-12-26'),
        _item(13, epic: 10, type: 'post'),
      ];
      List<String> places(
        List<TrackerItem> items, {
        bool waitingOnly = false,
        List<TrackerArchiveRow> archive = const [],
        Set<TrackerDatePeriod> hidden = const {},
        TrackerRowOrder? order = byDay,
        String search = '',
      }) => [
        for (final (:item, :entries) in trackerWorkingPlaces(
          _list(items, workflow: workflow),
          waitingOnly: waitingOnly,
          archive: archive,
          filter: TrackerFilter(
            search: search,
            hiddenPeriods: {'day': hidden},
            dates: TrackerDateFields.of(workflow),
            today: today,
          ),
          order: order,
          today: today,
        ))
          '${item.isEpic
                  ? 'epic'
                  : item.isRelease
                  ? 'release'
                  : 'task'} ${item.number}'
              '${entries.isEmpty ? '' : ': ${_said(entries).join(', ')}'}',
      ];

      test('by day all stand together, those waiting not first', () {
        // «Нет: все вместе, только по дню» (the owner, 2026-12-23).
        expect(places(working), [
          'task 3',
          'epic 10: working 1 of 10 folded, pending 2 of 10 folded',
          'task 2',
          'task 4',
          'task 1',
          'release 5',
        ]);
        expect(places(working, order: TrackerRowOrder.byNumber), [
          'task 1',
          'task 2',
          'release 5',
          'task 3',
          'task 4',
          'epic 10: working 1 of 10 folded, pending 2 of 10 folded',
        ], reason: 'by number those waiting stay first');
        expect(places(working, waitingOnly: true), [
          'task 2',
          'task 1',
          'release 5',
        ]);
      });

      test('a period unticked hides a task waiting too, and no release', () {
        // «Да, как любую другую задачу» (the owner, 2026-12-23).
        expect(places(working, hidden: {TrackerDatePeriod.none}), [
          'task 3',
          'epic 10: working 1 of 10 folded, pending 1 of 10 folded',
          'task 2',
          'task 4',
          'release 5',
        ]);
        // The epic stands by the days of its tasks shown.
        expect(
          places(
            [...working, _item(14, epic: 10, type: 'post', day: '2026-12-23')],
            hidden: {TrackerDatePeriod.today, TrackerDatePeriod.none},
          ).take(2),
          ['task 3', 'epic 10: working 1 of 10 folded, pending 1 of 10 folded'],
        );
      });

      test('an epic with no task shown goes, one waiting itself stays', () {
        final items = [
          _item(10, isEpic: true, more: _led),
          _item(11, epic: 10, type: 'post', status: 'review'),
          _item(20, isEpic: true, more: {'at_gate': 'plan'}),
          _item(21, epic: 20, type: 'post'),
          _item(30, isEpic: true, more: _led),
          _item(40, isEpic: true, more: _led),
        ];
        final archive = [
          _row(41, epic: 40, type: 'post', day: '2026-12-01'),
          _row(42, epic: 40, type: 'post'),
        ];
        const none = {TrackerDatePeriod.none};
        expect(places(items, archive: archive, hidden: none), [
          'epic 20',
          'epic 40: closed 1 of 40 folded',
        ]);
        expect(
          places(items, archive: archive, hidden: none, waitingOnly: true),
          ['epic 20'],
          reason: 'a task hidden does not keep its section among the waiting',
        );
        expect(places(items, archive: archive), [
          'epic 10: working 1 of 10 folded',
          'epic 20: pending 1 of 20 folded',
          'epic 30',
          'epic 40: closed 2 of 40 folded',
        ], reason: 'nothing hidden: an epic stands with none');
      });

      // Task 596.
      group('words typed', () {
        TrackerItem called(TrackerItem item, String title) =>
            TrackerItem.fromJson({
              'number': item.number,
              'folder': item.folder,
              'is_epic': item.isEpic,
              'is_release': item.isRelease,
              'epic': item.epic,
              'title': title,
              'status': item.status?.name,
              'type': item.type?.key,
              'fields': item.fields,
              'at_gate': item.atGate,
              'session': item.session,
              'order': item.number,
            });
        final items = [
          called(_item(1, type: 'post', status: 'review'), 'Courier waits'),
          called(_item(2, type: 'post', status: 'working'), 'Plain'),
          called(
            _item(5, isRelease: true, more: {'at_gate': 'publish'}),
            'Courier 2.0',
          ),
          called(
            _item(6, isRelease: true, more: {'at_gate': 'publish'}),
            'Other',
          ),
          called(_item(10, isEpic: true, more: _led), 'Led'),
          called(_item(11, epic: 10, type: 'post'), 'Courier card'),
          called(_item(12, epic: 10, type: 'post'), 'Plain'),
          called(
            _item(20, isEpic: true, more: {'at_gate': 'plan'}),
            'Asks the owner',
          ),
          called(_item(21, epic: 20, type: 'post'), 'Plain'),
          called(
            _item(30, isEpic: true, more: {'at_gate': 'plan'}),
            'All of the couriers',
          ),
          called(_item(31, epic: 30, type: 'post'), 'Plain'),
        ];

        test('keep what they find alone, those waiting too', () {
          expect(places(items, search: 'courier'), [
            'task 1',
            'release 5',
            'epic 10: pending 1 of 10 found, task 11 of 10',
            'epic 30',
          ], reason: 'by day: all of no day, by number');
        });

        test('find by the number, and one of a folded group', () {
          expect(places(items, search: '#21'), [
            'epic 20: pending 1 of 20 found, task 21 of 20',
          ]);
          expect(places(items, search: '#6'), ['release 6']);
          expect(places(items, search: 'nothing such'), isEmpty);
        });

        test('find an epic waiting itself while a period is hidden', () {
          expect(
            places(
              items,
              search: 'courier',
              hidden: {TrackerDatePeriod.none},
              order: TrackerRowOrder.byNumber,
            ),
            ['release 5', 'epic 30'],
            reason: 'the period hides tasks alone',
          );
        });

        test('go with the person', () {
          expect(
            places(
              items,
              search: 'courier',
              waitingOnly: true,
              order: TrackerRowOrder.byNumber,
            ),
            ['task 1', 'release 5', 'epic 30'],
          );
        });

        test('find an archived task of a section', () {
          expect(
            places(
              items,
              search: '#13',
              archive: [_row(13, epic: 10, type: 'post')],
            ),
            ['epic 10: closed 1 of 10 found, archived 13 of 10'],
          );
        });
      });
    });
  });

  // Task 539: «выполняемые задачи показывать ровно так, как на странице "В
  // работе" проекта» (the owner, 2026-12-26).
  group("the tasks of an epic's own page", () {
    final archive = [
      _row(14, epic: 10),
      _row(12, epic: 10),
      _row(31, epic: 30),
      _row(50),
    ];
    final items = [
      _item(10, isEpic: true, more: _led),
      _item(11, epic: 10, status: 'working'),
      _item(16, epic: 10, status: 'review'),
      _item(13, epic: 10),
      _item(15, epic: 10, status: 'deferred'),
      _item(17, epic: 10),
      _item(18, epic: 10, status: 'done'),
      _item(30, isEpic: true),
      _item(32, epic: 30),
      _item(40),
    ];

    test('of an epic in progress are what its section there holds', () {
      final list = _list(items);
      final section = trackerWorkingPlaces(
        list,
        waitingOnly: false,
        archive: archive,
        folds: const TrackerEpicFolds.none(),
      ).firstWhere((place) => place.item.number == 10).entries;
      final own = trackerEpicEntries(list, items.first, archive: archive);
      expect(_said(own), _said(section));
      expect(
        _said(own),
        containsAll([
          'task 11 of 10',
          'task 15 of 10',
          'task 18 of 10',
          'archived 12 of 10',
        ]),
      );
      expect(_said(own).where((said) => said.contains('of 30')), isEmpty);
    });

    test('are there for one in the Backlog too, which has no section '
        'there', () {
      final list = _list(items);
      expect(
        trackerWorkingPlaces(
          list,
          waitingOnly: false,
          archive: archive,
        ).where((place) => place.item.number == 30),
        isEmpty,
      );
      final epic = items.firstWhere((item) => item.number == 30);
      expect(_said(trackerEpicEntries(list, epic, archive: archive)), [
        'pending 1 of 30',
        'task 32 of 30',
        'closed 1 of 30',
        'archived 31 of 30',
      ]);
    });

    test('a task live again is not its row of the archive too', () {
      final list = _list(items);
      final said = _said(
        trackerEpicEntries(list, items.first, archive: [_row(11, epic: 10)]),
      );
      expect(said, contains('task 11 of 10'));
      expect(said, isNot(contains('archived 11 of 10')));
    });

    test('of an epic of the archive are its snapshot, all closed', () {
      final entries = trackerEpicSnapshotEntries(archive.take(2).toList());
      expect(_said(entries), ['archived 14 of 10', 'archived 12 of 10']);
      expect(
        entries.whereType<TrackerArchivedTaskEntry>().map((it) => it.under),
        everyElement(TrackerEpicGroup.closed),
      );
    });
  });
}
