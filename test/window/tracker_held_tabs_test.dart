import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/tracker_held_tabs.dart';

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
