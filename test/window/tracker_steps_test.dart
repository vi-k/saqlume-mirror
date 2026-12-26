import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/window_tracker_sessions.dart';

import '../support/snapshot_fixtures.dart';

/// Under which task or epic of the tab «In progress» what a session does now
/// stands (task 532).
void main() {
  Map<String, Object?> item(
    int number, {
    String? session = 'claude conv-1',
    String status = 'working',
    int? epic,
    bool isEpic = false,
    bool isRelease = false,
    bool duplicate = false,
    String? closed,
    Map<String, Object?>? process,
  }) => {
    'number': number,
    'folder': epic == null ? '$number-x' : '$epic-x/$number-x',
    'title': 'Item $number',
    'status': isEpic || isRelease ? null : status,
    'is_epic': isEpic,
    'is_release': isRelease,
    'epic': ?epic,
    'session': ?session,
    'duplicate': duplicate,
    'closed': ?closed,
    'session_process': ?process,
  };

  AgentSession session({
    String id = 'row',
    String conversation = 'conv-1',
    String state = 'working',
    String? now = 'Runs the tests',
    bool reviewing = false,
    int pid = 4242,
  }) => AgentSession.fromJson({
    ...agentSessionJson(
      id: id,
      vendor: 'claude',
      conversationId: conversation,
      jobId: '975e0f1b',
      state: state,
      pid: pid,
    ),
    'summary': {
      'overall': 'All of it',
      'now': ?now,
      'at': '2026-08-24T08:00:00.000Z',
    },
    'reviewing': reviewing,
  });

  Map<int, String> steps(
    List<Map<String, Object?>> items, [
    List<AgentSession>? rows,
    List<Map<String, Object?>> elsewhere = const [],
  ]) => trackerSteps(
    TrackerList.fromJson({'project': '/p', 'items': items}),
    rows ?? [session()],
    others: [
      // As the window gives them, this project's own list among them.
      TrackerList.fromJson({'project': '/p', 'items': items}),
      TrackerList.fromJson({'project': '/other', 'items': elsewhere}),
    ],
  );
  const step = 'Runs the tests';

  test('one task held has the line under it, in an epic or in none', () {
    expect(steps([item(5)]), {5: step});
    expect(
      steps([
        item(10, isEpic: true, session: 'claude lead'),
        item(11, epic: 10),
      ]),
      {11: step},
    );
  });

  test('an epic led, or several tasks of it, has the line once, under it', () {
    expect(steps([item(10, isEpic: true)]), {10: step});
    expect(steps([item(10, isEpic: true), item(11, epic: 10)]), {10: step});
    expect(
      steps([
        item(10, isEpic: true, session: 'claude lead'),
        item(11, epic: 10),
        item(12, epic: 10),
      ]),
      {10: step},
    );
  });

  test('things standing apart have none', () {
    expect(steps([item(5), item(6)]), isEmpty);
    expect(steps([item(10, isEpic: true), item(5)]), isEmpty);
    expect(steps([item(10, isEpic: true), item(20, isEpic: true)]), isEmpty);
    // The epic stands in the Backlog: its tasks stand here alone.
    expect(
      steps([
        item(10, isEpic: true, session: null),
        item(11, epic: 10),
        item(12, epic: 10),
      ]),
      isEmpty,
    );
    expect(steps([item(5), item(9, isRelease: true)]), isEmpty);
    expect(steps([item(9, isRelease: true)]), isEmpty);
    expect(steps([item(5, duplicate: true)]), isEmpty);
  });

  // The review of task 532, finding 3: one line stood under a task of each.
  test('a session holding a task of another project too has none', () {
    expect(steps([item(5)], null, [item(7)]), isEmpty);
    expect(steps([item(10, isEpic: true)], null, [item(7)]), isEmpty);
    expect(steps([item(5)], null, [item(7, status: 'done')]), {
      5: step,
    }, reason: 'a closed one is held no more');
    expect(steps([item(5)], null, [item(7, session: 'claude other')]), {
      5: step,
    }, reason: "another session's");
  });

  test('a task the owner has on review has none, a closed one is not held', () {
    expect(steps([item(5, status: 'review')]), isEmpty);
    expect(
      steps([item(5), item(6, status: 'done', closed: '2026-12-26T10:00:00Z')]),
      {5: step},
    );
  });

  test('only a session at work says it', () {
    for (final (state, says) in const [
      ('working', true),
      ('runningSubagents', true),
      ('activeInferred', true),
      ('backgroundJob', true),
      ('waitingInput', false),
      ('waitingPermission', false),
      ('idleInferred', false),
      ('possiblyStuck', false),
      ('ended', false),
    ]) {
      expect(
        steps([item(5)], [session(state: state)]),
        says ? {5: step} : isEmpty,
        reason: state,
      );
    }
    expect(
      steps([item(5)], [session(state: 'waitingInput', reviewing: true)]),
      {5: step},
    );
    expect(steps([item(5)], [session(now: null)]), isEmpty);
    expect(steps([item(5)], [session(now: ' ')]), isEmpty);
    expect(steps([item(5)], []), isEmpty);
  });

  test('of two processes of one conversation, the one that holds it', () {
    final holder = session(id: 'holder', now: 'Holds it');
    final resumed = session(id: 'resumed', pid: 5353, now: 'Looks at it');
    expect(
      steps(
        [
          item(
            5,
            process: {
              'pid': 4242,
              'start_time': holder.startedAt!.microsecondsSinceEpoch,
            },
          ),
        ],
        [resumed, holder],
      ),
      {5: 'Holds it'},
    );
  });
}
