import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/tracker_held_tabs.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/snapshot_fixtures.dart';
import '../support/window_consoles.dart';

/// Task 62 of the tracker: each session's current tasks pinned beside its
/// console. See `docs/records/2026-12-02-task-tab-pinned-design.md`.
void main() {
  TrackerItem item(int number, {String? session, bool isEpic = false}) =>
      TrackerItem(
        number: number,
        folder: '$number-item',
        isEpic: isEpic,
        epic: null,
        title: 'Item $number',
        status: TrackerStatus.working,
        order: number,
        created: null,
        closed: null,
        entries: 0,
        images: 0,
        headerBroken: false,
        duplicate: false,
        session: session,
      );

  TrackerList list(String project, List<TrackerItem> items) => TrackerList(
    project: project,
    exists: true,
    revision: 1,
    items: items,
    aliases: const {},
    notes: null,
  );

  const rowsByHolder = {'claude a': 'job:0123abcd', 'codex t': 'thread:t'};

  /// Where [rowsByHolder] puts a holder's tasks; `claude away` runs outside
  /// the window.
  ({String? key})? holderOf(String holder) => holder == 'claude away'
      ? (key: null)
      : switch (rowsByHolder[holder]) {
          final key? => (key: key),
          null => null,
        };

  bool everyTracker(String project) => true;

  // «хочу, чтобы выделялся весь эпик целиком, а не только его шапка.
  // текущую задачу в эпике при этом не выделяй. выделяй только, если я на
  // вкладке задачи» (the owner, 2026-12-12, task 268).
  group('trackerItemsHere', () {
    const project = '/p';
    final epic = trackerTabPath(project, TrackerNumber(1));
    final task = trackerTabPath(project, TrackerNumber(2));
    final other = trackerTabPath(project, TrackerNumber(3));
    final loose = trackerTabPath(project, TrackerNumber(5));
    int? epicOf(String path) => path == task || path == other ? 1 : null;
    Set<String> here(String key, FileTabs tabs) => trackerItemsHere(
      WindowLayout(chartRows: const [], fileTabs: {key: tabs}),
      key,
      epicOf: epicOf,
    );

    test('a session leading an epic: the epic, not its task held', () {
      expect(
        here(
          'job:0123abcd',
          FileTabs(files: [epic, task], held: [epic, task, loose]),
        ),
        {epic, loose},
      );
    });

    test('on the task\'s tab, the task too', () {
      expect(
        here(
          'job:0123abcd',
          FileTabs(files: [epic, task], shown: task, held: [epic, task]),
        ),
        {epic, task},
      );
    });

    test('a task held with no epic over it keeps its frame', () {
      expect(here('job:0123abcd', FileTabs(files: [task], held: [task])), {
        task,
      });
    });

    // Task 623: a project's page lists nothing it holds, so only what is read.
    test('on the project\'s page, the item read alone', () {
      const page = 'project-page:/p';
      expect(here(page, FileTabs(files: [epic, task])), isEmpty);
      expect(here(page, FileTabs(files: [epic, task], shown: epic)), {epic});
      expect(here(page, FileTabs(files: [epic, task], shown: task)), {task});
    });
  });

  // Task 623; a task's epic led by a row is of `row_leaves_test.dart`.
  test('trackerPlaceOf: the row that holds the item, one away passed by, or '
      'the page of its project as the panel writes its folder', () {
    const home = '/Users/owner';
    final path = trackerTabPath('$home/dev/app', TrackerNumber(13));
    final far = trackerTabPath('/srv/app', TrackerNumber(13));
    final layout = WindowLayout(
      chartRows: const [],
      fileTabs: {
        'job:0123abcd': FileTabs(files: const [], held: [path]),
        'project-page:~/dev/app': FileTabs(files: [far]),
      },
    );
    String place(String path, {bool Function(String key)? away}) =>
        trackerPlaceOf(path, layout, null, home: home, away: away);
    expect(place(path), 'job:0123abcd');
    expect(place(path, away: (_) => true), 'project-page:~/dev/app');
    // Open on another page is no place of its own.
    expect(place(far), 'project-page:/srv/app');
  });

  group('trackerTasksHeld', () {
    test('each task held goes to its holder\'s row, epics first, then by '
        'number', () {
      final now = trackerTasksHeld(
        lists: [
          list('/p', [
            item(13, session: 'claude a'),
            item(4),
            item(9, session: 'claude a'),
            item(2, session: 'claude a', isEpic: true),
            item(5, session: 'codex t'),
          ]),
        ],
        heldBefore: const [],
        hasTracker: everyTracker,
        holderOf: holderOf,
      );
      expect(now.held, {
        'job:0123abcd': ['tracker:/p#2', 'tracker:/p#9', 'tracker:/p#13'],
        'thread:t': ['tracker:/p#5'],
      });
      expect(now.unsure, isEmpty);
    });

    test('a holder with no row in the window is not judged', () {
      final now = trackerTasksHeld(
        lists: [
          list('/p', [item(13, session: 'claude gone')]),
        ],
        heldBefore: const [],
        hasTracker: everyTracker,
        holderOf: holderOf,
      );
      expect(now.held, isEmpty);
      expect(now.unsure, {'tracker:/p#13'});
    });

    test('a task held of a tracker not read yet is not judged; one read '
        'whose holder let go is', () {
      final now = trackerTasksHeld(
        lists: [
          list('/p', [item(13)]),
        ],
        heldBefore: const ['tracker:/p#13', 'tracker:/q#4'],
        hasTracker: everyTracker,
        holderOf: holderOf,
      );
      expect(now.held, isEmpty);
      expect(now.unsure, {'tracker:/q#4'});
    });

    // The review of 2026-12-02: a task taken by a `claude` run in a terminal
    // of the owner's own stood pinned beside the console that held it
    // before, for as long as the other held it.
    test('a holder whose rows have no console in the window is judged: its '
        'task is pinned nowhere', () {
      final now = trackerTasksHeld(
        lists: [
          list('/p', [item(13, session: 'claude away')]),
        ],
        heldBefore: const ['tracker:/p#13'],
        hasTracker: everyTracker,
        holderOf: holderOf,
      );
      expect(now.held, isEmpty);
      expect(now.unsure, isEmpty);
    });

    // The review of 2026-12-02: a tracker gone while the window was closed
    // is never read, and its task stood pinned for good.
    test('a task held of a project with no tracker any more is judged', () {
      final now = trackerTasksHeld(
        lists: const [],
        heldBefore: const ['tracker:/p#13', 'tracker:/q#4'],
        hasTracker: (project) => project == '/q',
        holderOf: holderOf,
      );
      expect(now.held, isEmpty);
      expect(now.unsure, {'tracker:/q#4'});
    });
  });

  /// Task 182: the tasks a session closed, which its summary names, and
  /// those it let go of, whose folders its page reads too.
  group('trackerTasksHeldBefore', () {
    TrackerArchiveRow row(
      int number, {
      String? heldBy,
      String status = 'done',
      String? closed,
      String kind = 'task',
      int? epic,
      List<String>? heldBefore,
      int? order,
    }) => TrackerArchiveRow.fromJson({
      'number': number,
      'kind': kind,
      'status': kind == 'task' ? status : 'closed',
      'title': 'Row $number',
      'path': '$number-row',
      'commit': 'c$number',
      'closed': closed,
      'epic': ?epic,
      'held_by': ?heldBy,
      'held_before': ?heldBefore,
      'close_order': ?order,
    });

    TrackerItem live(
      int number, {
      String? session,
      TrackerStatus status = TrackerStatus.open,
      String? heldBy,
      List<String> heldBefore = const [],
      String? closed,
      bool isEpic = false,
      int? epic,
      int? order,
    }) => TrackerItem(
      number: number,
      folder: '$number-item',
      isEpic: isEpic,
      epic: epic,
      title: 'Item $number',
      status: status,
      order: number,
      created: null,
      closed: closed,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      session: session,
      heldBy: heldBy,
      heldBefore: heldBefore,
      closeOrder: order,
    );

    // The session is `claude a` and, after its `/clear`, `claude a2`.
    bool holds(String holder) => holder == 'claude a' || holder == 'claude a2';

    test('the tasks it held at their close, the earliest first, each with '
        'its epic; not one it let go of and another closed, nor an epic', () {
      final archives = {
        '/p': TrackerArchiveRows(
          version: 'v',
          complete: true,
          rows: [
            row(3, heldBy: 'claude a', closed: '2026-12-08T10:00:00+05:00'),
            row(
              4,
              heldBy: 'claude a2',
              status: 'dropped',
              closed: '2026-12-08T09:00:00+05:00',
              epic: 16,
            ),
            row(5, heldBy: 'claude b', closed: '2026-12-08T08:00:00+05:00'),
            row(6, closed: '2026-12-08T08:00:00+05:00'),
            row(7, heldBy: 'claude a', kind: 'epic'),
            row(8, heldBy: 'claude a'),
            // Live as well, its list the newer word.
            row(9, heldBy: 'claude a', closed: '2026-12-08T07:00:00+05:00'),
          ],
        ),
      };
      final before = trackerTasksHeldBefore(
        lists: [
          list('/p', [
            // Closed and not archived yet, held at the close.
            live(
              9,
              status: TrackerStatus.done,
              heldBy: 'claude a',
              closed: '2026-12-08T09:30:00+05:00',
              epic: 16,
            ),
            // An epic it led.
            live(
              16,
              isEpic: true,
              status: TrackerStatus.done,
              heldBy: 'claude a',
            ),
            // Let go of by it and closed by another.
            live(
              10,
              status: TrackerStatus.done,
              heldBy: 'claude b',
              heldBefore: ['claude a'],
            ),
          ]),
        ],
        archive: (project) => archives[project],
        holds: holds,
      );
      expect(
        [
          for (final task in before.closed)
            (task.number, task.done, task.epic, task.title),
        ],
        [
          (4, false, 16, 'Row 4'),
          (9, true, 16, 'Item 9'),
          (3, true, null, 'Row 3'),
          // Undated last.
          (8, true, null, 'Row 8'),
        ],
      );
      expect(before.closed[0].row?.number, 4);
      expect(before.closed[1].row, isNull);
      expect(before.closed[1].folder, '/p/.saqlume/tracker/9-item');
      // Let go of and closed by another: its folder, not a closed one.
      expect(
        [for (final task in before.letGo) (task.number, task.folder)],
        [(10, '/p/.saqlume/tracker/10-item')],
      );
    });

    test('the live tasks and epics it let go of and holds not again', () {
      final before = trackerTasksHeldBefore(
        lists: [
          list('/p', [
            live(12, heldBefore: ['claude b', 'claude a']),
            live(11, heldBefore: ['claude a'], isEpic: true),
            live(13, session: 'claude a2', heldBefore: ['claude a']),
            live(14, session: 'claude b', heldBefore: ['claude a2']),
            live(15, heldBefore: ['claude b']),
          ]),
        ],
        archive: (_) => null,
        holds: holds,
      );
      expect(
        [for (final task in before.letGo) '${task.project}#${task.number}'],
        ['/p#11', '/p#12', '/p#14'],
      );
      expect(before.closed, isEmpty);
    });

    // The first review of task 182, finding 2: a task it let go of and
    // another closed lost its folder once archived; its row names it now.
    test('the archived tasks it let go of and another closed, the latest '
        'closed first, after the live ones', () {
      final archives = {
        '/p': TrackerArchiveRows(
          version: 'v',
          complete: true,
          rows: [
            row(
              3,
              heldBy: 'claude b',
              heldBefore: ['claude a'],
              closed: '2026-12-08T09:00:00+05:00',
            ),
            row(
              4,
              heldBy: 'claude b',
              heldBefore: ['claude c', 'claude a2'],
              closed: '2026-12-08T10:00:00+05:00',
            ),
            // Its own close: among those closed, not let go of.
            row(
              5,
              heldBy: 'claude a',
              heldBefore: ['claude a'],
              closed: '2026-12-08T08:00:00+05:00',
            ),
            row(6, heldBy: 'claude b', heldBefore: ['claude c']),
            row(
              7,
              kind: 'epic',
              heldBefore: ['claude a'],
              closed: '2026-12-08T07:00:00+05:00',
            ),
          ],
        ),
      };
      final before = trackerTasksHeldBefore(
        lists: [
          list('/p', [
            live(12, heldBefore: ['claude a']),
          ]),
        ],
        archive: (project) => archives[project],
        holds: holds,
      );
      expect(
        [
          for (final task in before.letGo)
            (task.number, task.folder, task.row?.number),
        ],
        [
          (12, '/p/.saqlume/tracker/12-item', null),
          (4, null, 4),
          (3, null, 3),
          (7, null, 7),
        ],
      );
      expect([for (final task in before.closed) task.number], [5]);
    });

    // The first review of task 182, finding 6: two closed in one second
    // stood by number, #89 before #118 closed first.
    test('of two closed in one second, the earlier closed first', () {
      const second = '2026-12-08T10:00:00+05:00';
      final archives = {
        '/p': TrackerArchiveRows(
          version: 'v',
          complete: true,
          rows: [
            row(89, heldBy: 'claude a', closed: second, order: 7),
            row(118, heldBy: 'claude a', closed: second, order: 6),
            // Without the key, as before it: by number among them.
            row(90, heldBy: 'claude a', closed: second),
          ],
        ),
      };
      final before = trackerTasksHeldBefore(
        lists: [
          list('/p', [
            live(
              120,
              status: TrackerStatus.done,
              heldBy: 'claude a',
              closed: second,
              order: 8,
            ),
            live(
              60,
              status: TrackerStatus.done,
              heldBy: 'claude a',
              closed: second,
              order: 5,
            ),
          ]),
        ],
        archive: (project) => archives[project],
        holds: holds,
      );
      expect(
        [for (final task in before.closed) task.number],
        [60, 118, 89, 120, 90],
      );
    });
  });

  group('trackerHolderTabs', () {
    AgentSession row(Map<String, Object?> json) => AgentSession.fromJson(json);

    test("a holder's job, a holder with no console in the window, and one "
        'with no row', () {
      final job = row(
        agentSessionJson(
          id: 'c',
          vendor: 'claude',
          jobId: '0123abcd',
          conversationId: 'conv-1',
        ),
      );
      final terminal = row(
        agentSessionJson(id: 'd', vendor: 'claude', conversationId: 'conv-2'),
      );
      final rows = [job, terminal];
      expect(trackerHolderTabs('claude conv-1', rows, const []), (
        key: 'job:0123abcd',
      ));
      expect(trackerHolderTabs('claude CONV-2', rows, const []), (key: null));
      expect(trackerHolderTabs('claude conv-3', rows, const []), isNull);
    });

    test("a process's row with no key gives way to an unloaded "
        "conversation's that has one", () {
      const thread = '0123abcd-0123-4567-89ab-0123456789ab';
      final unloaded = UnloadedSession.fromJson(
        unloadedThreadJson(threadId: thread),
      ).asRow;
      final live = row(
        agentSessionJson(id: 'x', tty: 'ttys011', conversationId: thread),
      );
      expect(trackerHolderTabs('codex $thread', [unloaded, live], const []), (
        key: 'thread:$thread',
      ));
    });
  });

  group('rowTabsKey', () {
    AgentSession row(Map<String, Object?> json) => AgentSession.fromJson(json);

    test("a job's row of Claude Code, a conversation's of codex's server", () {
      final job = row(
        agentSessionJson(id: 'c', vendor: 'claude', jobId: '0123abcd'),
      );
      final thread = row(
        agentSessionJson(
          id: 'x',
          threadId: '0123abcd-0123-4567-89ab-0123456789ab',
        ),
      );
      expect(rowTabsKey(job, [job, thread], const []), 'job:0123abcd');
      expect(
        rowTabsKey(thread, [job, thread], const []),
        'thread:0123abcd-0123-4567-89ab-0123456789ab',
      );
    });

    testWidgets("a codex window in the window's terminal, its conversation "
        'in it alone', (tester) async {
      final consoles = windowConsoles();
      final terminal = consoles.conductor.openTerminal('/tmp');
      // Its shell starts once shown; its terminal is asked of the host each
      // second.
      await terminal.shell.start(folder: '/tmp', columns: 80, rows: 24);
      for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
        await tester.pump(const Duration(seconds: 1));
      }
      final tty = terminal.shell.tty;
      expect(tty, isNotNull);
      final codex = row(agentSessionJson(id: 'x', tty: tty));
      final elsewhere = row(agentSessionJson(id: 'y', tty: 'ttys099'));
      final rows = [codex, elsewhere];
      expect(rowTabsKey(codex, rows, [terminal]), 'terminal:${terminal.id}');
      expect(rowTabsKey(elsewhere, rows, [terminal]), isNull);
      consoles.world.ptys.last.leave();
      await tester.pump();
    });

    test('a row with no console in the window has no key', () {
      final terminal = row(agentSessionJson(id: 'c', vendor: 'claude'));
      final codex = row(agentSessionJson(id: 'x'));
      expect(rowTabsKey(terminal, [terminal, codex], const []), isNull);
      expect(rowTabsKey(codex, [terminal, codex], const []), isNull);
    });
  });
}
