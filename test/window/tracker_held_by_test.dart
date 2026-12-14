import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/tracker/tracker_holding.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/window_tracker_sessions.dart';

import '../support/snapshot_fixtures.dart';

/// What a session's row holds in the trackers, for the questions that take
/// it away to name (task 193).
void main() {
  Map<String, Object?> item(
    int number,
    String? session, {
    bool epic = false,
    bool release = false,
    String? stage,
    bool duplicate = false,
  }) => {
    'number': number,
    'folder': '$number-x',
    'title': 'Item $number',
    'status': 'working',
    'is_epic': epic,
    'is_release': release,
    'session': ?session,
    'stage': ?stage,
    'duplicate': duplicate,
  };

  TrackerList list(String project, List<Map<String, Object?>> items) =>
      TrackerList.fromJson({'project': project, 'items': items});

  AgentSession claude(String conversation) => AgentSession.fromJson(
    agentSessionJson(
      id: 'row',
      vendor: 'claude',
      conversationId: conversation,
      jobId: '975e0f1b',
    ),
  );

  test('an item another running process holds under the row\'s id is not '
      'the row\'s; one of a process with no row is (task 179)', () {
    AgentSession process(String id, int pid, String started) =>
        AgentSession.fromJson(
          agentSessionJson(
            id: id,
            vendor: 'claude',
            conversationId: 'conv-1',
            jobId: '975e0f1b',
            pid: pid,
            startedAt: started,
          ),
        );
    final resumed = process('resumed', 5353, '2026-08-24T09:00:00.000Z');
    final holder = process('holder', 4242, '2026-08-24T08:00:00.123Z');
    final lists = [
      list('/p', [
        {
          ...item(5, 'claude conv-1'),
          'session_process': {
            'pid': 4242,
            'start_time': holder.startedAt!.microsecondsSinceEpoch + 456,
          },
        },
        item(6, 'claude conv-1'),
      ]),
    ];
    List<int> held(AgentSession row, List<AgentSession> rows) => [
      for (final item in trackerHeldBy(row, lists, rows: rows)) item.number,
    ];

    expect(held(resumed, [resumed, holder]), [6]);
    expect(held(holder, [resumed, holder]), [5, 6]);
    expect(held(resumed, [resumed]), [5, 6], reason: 'its process is gone');
  });

  test('names what the row holds: leads first, then tasks, by number', () {
    final lists = [
      list('/p', [
        item(14, 'claude conv-1', stage: 'design'),
        item(3, 'claude conv-1', epic: true),
        item(9, 'claude conv-1', release: true),
        item(5, 'claude conv-1'),
        item(6, 'claude other'),
        item(7, null),
        item(8, 'codex conv-1'),
        item(10, 'claude conv-1', duplicate: true),
      ]),
      list('/q', [item(2, 'claude CONV-1')]),
    ];

    final held = trackerHeldBy(claude('conv-1'), lists);

    expect(
      [for (final item in held) (item.project, item.kind, item.number)],
      [
        ('/p', TrackerHeldKind.epic, 3),
        ('/p', TrackerHeldKind.release, 9),
        ('/p', TrackerHeldKind.task, 5),
        ('/p', TrackerHeldKind.task, 14),
        // A holder is matched as the window finds its row: case aside.
        ('/q', TrackerHeldKind.task, 2),
      ],
    );
    expect(held.first.title, 'Item 3');
    // With no workflow to name it, a stage is said by its key.
    expect(held[3].stage, 'design');
    expect(held[2].stage, isNull);
  });

  test('a release with no name of its own has no title to name it by', () {
    final lists = [
      TrackerList.fromJson({
        'project': '/p',
        'items': [
          {
            ...item(9, 'claude conv-1', release: true),
            'folder': '9-release',
            'title': 'release',
          },
          {
            ...item(11, 'claude conv-1', release: true),
            'folder': '11-v0-6',
            'title': '0.6',
          },
        ],
      }),
    ];

    expect(
      [for (final item in trackerHeldBy(claude('conv-1'), lists)) item.title],
      [null, '0.6'],
    );
  });

  test("codex's row holds by its thread", () {
    final row = AgentSession.fromJson(
      agentSessionJson(id: 'w', vendor: 'codex', threadId: 'thread-1'),
    );
    final lists = [
      list('/p', [item(4, 'codex thread-1'), item(5, 'claude thread-1')]),
    ];

    expect([for (final item in trackerHeldBy(row, lists)) item.number], [4]);
  });

  /// After `/new` a codex window shows its new thread and still holds
  /// under the one it left, until the helper hands what it held on: the
  /// helper names that thread (task 308).
  test("codex's window after /new holds by the thread it left too", () {
    final row = AgentSession.fromJson({
      ...agentSessionJson(id: 'w', vendor: 'codex', conversationId: 'thread-b'),
      'previous_thread_id': 'thread-a',
    });
    final lists = [
      list('/p', [item(4, 'codex thread-a'), item(5, 'codex thread-b')]),
    ];

    expect([for (final item in trackerHeldBy(row, lists)) item.number], [4, 5]);
    expect(trackerHoldersOf(row), {'codex thread-b', 'codex thread-a'});
  });

  test("an unloaded conversation of Claude Code's holds by its job's "
      'conversation', () {
    final row = UnloadedSession.fromJson(
      unloadedSessionJson(conversationId: 'conv-1'),
    ).asRow;
    final lists = [
      list('/p', [item(4, 'claude conv-1'), item(5, 'claude conv-2')]),
    ];

    expect([for (final item in trackerHeldBy(row, lists)) item.number], [4]);
  });

  test('a row with no conversation holds nothing', () {
    final row = AgentSession.fromJson(
      agentSessionJson(id: 't', vendor: 'claude'),
    );
    expect(
      trackerHeldBy(row, [
        list('/p', [item(4, 'claude x')]),
      ]),
      isEmpty,
    );
  });
}
