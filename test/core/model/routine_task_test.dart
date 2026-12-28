import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/core/model/snapshot.dart';
import 'package:saqlume/core/model/window_values.dart';

import '../../support/snapshot_fixtures.dart';

/// The periodic tasks as the helper's snapshot says them (task 84), and the
/// pill of a row by them.
void main() {
  // The file the helper's case writes and reads too.
  final fixture = jsonDecode(
    File('protocol/fixtures/periodic-summaries.json').readAsStringSync(),
  ) as List<Object?>;

  test('the summaries of the snapshot are read, an odd entry left out', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson()
        ..['routine_tasks'] = [
          ...fixture,
          {'project': '/p', 'number': 1, 'status': 'gone', 'runner': 'agent'},
          {'number': 2},
          'junk',
        ],
    );

    expect(snapshot.routineTasks, hasLength(4));
    final watch = snapshot.routineTasks.first;
    expect(watch.project, '/Users/owner/dev/app');
    expect(watch.key, 'issues');
    expect(watch.title, 'Watch the issues');
    expect(watch.status, RoutineStatus.open);
    expect(watch.runner, RoutineRunner.commandThenAgent);
    expect(watch.rule, 'every 30m');
    expect(watch.next, DateTime.utc(2026, 12, 14, 4, 30));
    expect(watch.nextReason, 'after the release');
    expect(watch.phase, RoutinePhase.agent);
    expect(watch.session, 'claude 019a1b2c');
    expect(watch.last?.outcome, RoutineOutcome.failed);
    expect(watch.last?.why, 'exit 3');
    expect(watch.last?.log, 'issues-11');
    expect(watch.last?.announced, isTrue);
    expect(watch.unannounced?.id, 'issues-7');
    expect(watch.unannounced?.by, RoutineTrigger.catchUp);
    expect(watch.unannounced?.report, '2 new issues');
    expect(watch.unannounced?.next, DateTime.utc(2026, 12, 14, 2));
    expect(watch.unannounced?.nextReason, 'a release at seven');
    expect(watch.unannouncedOthers, 2);
    expect(watch.unannouncedThrough, 'issues-10');
    expect(watch.commandChanged, isFalse);
    expect(watch.editsOpen, 1);

    expect(watch.run, isNull);
    expect(watch.paused, isNull);
    expect(watch.pausable, isFalse);
    expect(watch.lowered, isFalse);
    expect(watch.asks, isFalse);

    final links = snapshot.routineTasks[1];
    expect(links.status, RoutineStatus.paused);
    expect(links.runner, RoutineRunner.command);
    expect(links.next, isNull);
    // Task 152: the condition, the phase waiting for the owner to be away,
    // when it fell due, and the run interrupted three in a row.
    expect(links.when, 'away');
    expect(links.whenAway, isTrue);
    expect(links.phase, RoutinePhase.away);
    expect(links.awaitingAway, isTrue);
    expect(links.running, isFalse);
    expect(links.due, DateTime.utc(2026, 12, 14, 4));
    expect(links.last?.why, 'owner back');
    expect(links.last?.interrupted, 3);
    expect(links.commandChanged, isTrue);
    expect(links.editsOpen, 0);

    // Task 152: a run the owner paused while the Mac is hot.
    final models = snapshot.routineTasks[2];
    expect(models.run, 'models-7');
    expect(models.onReturn, AwayReturn.pause);
    expect(watch.onReturn, isNull);
    expect(models.running, isTrue);
    expect(models.pausable, isTrue);
    expect(models.lowered, isTrue);
    expect(
      models.paused,
      RoutinePause(
        by: const [LoadPauseBy.owner, LoadPauseBy.hot],
        since: DateTime.utc(2026, 12, 14, 4, 12),
      ),
    );

    // Task 393: a routine of one run.
    expect(watch.once, isFalse);
    final release = snapshot.routineTasks.last;
    expect(release.once, isTrue);
    expect(release.rule, 'once 2026-12-20 09:00');
    expect(release.status, RoutineStatus.stopped);
  });

  test('a reason of a pause this build does not know is a plain pause', () {
    expect(LoadPauseBy.listFromWire(['lid', 'hot', 'yield', 3]), [
      LoadPauseBy.owner,
      LoadPauseBy.hot,
    ]);
    expect(LoadPauseBy.listFromWire(null), isEmpty);
  });

  test('a snapshot from a helper before them has none', () {
    expect(Snapshot.fromJson(snapshotJson()).routineTasks, isEmpty);
  });

  group('the pill of a row', () {
    final due = DateTime.utc(2026, 12, 14, 10);
    RoutineTaskSummary task({
      RoutineStatus status = RoutineStatus.open,
      RoutinePhase? phase,
      String? session,
      bool commandChanged = false,
      DateTime? next,
      int editsOpen = 0,
      RoutinePause? paused,
    }) => RoutineTaskSummary(
      project: '/p',
      key: 'mail',
      title: 'Mail',
      status: status,
      runner: RoutineRunner.agent,
      next: next ?? due,
      paused: paused,
      phase: phase,
      session: session,
      commandChanged: commandChanged,
      editsOpen: editsOpen,
    );
    RoutineRowState at(
      RoutineTaskSummary task,
      Duration after, {
      Set<String> waiting = const {},
    }) => RoutineRowState.of(
      task,
      due.add(after),
      waitsForOwner: waiting.contains,
    );

    test('a run going is running, its session waiting for you', () {
      final going = task(phase: RoutinePhase.agent, session: 'claude a');
      expect(at(going, Duration.zero), RoutineRowState.running);
      expect(
        at(going, Duration.zero, waiting: {'claude a'}),
        RoutineRowState.waitingForYou,
      );
      expect(
        at(task(phase: RoutinePhase.command), Duration.zero),
        RoutineRowState.running,
      );
      expect(
        at(task(phase: RoutinePhase.launching), Duration.zero),
        RoutineRowState.running,
      );
    });

    test('a run that stands is not its schedule on pause (task 152)', () {
      final since = RoutinePause(by: const [LoadPauseBy.hot], since: due);
      expect(
        at(task(phase: RoutinePhase.command, paused: since), Duration.zero),
        RoutineRowState.standing,
      );
      // With its schedule on pause as well: what its run does comes first.
      expect(
        at(
          task(
            phase: RoutinePhase.command,
            paused: since,
            status: RoutineStatus.paused,
          ),
          Duration.zero,
        ),
        RoutineRowState.standing,
      );
    });

    test('a run waiting for the owner to be away waits for nobody and is '
        'never overdue (task 152)', () {
      final waiting = task(phase: RoutinePhase.away);
      expect(waiting.running, isFalse);
      expect(waiting.overdueSince(due.add(const Duration(hours: 3))), isNull);
      expect(
        at(waiting, const Duration(hours: 3)),
        RoutineRowState.awaitingAway,
      );
      expect(
        at(
          task(phase: RoutinePhase.away, status: RoutineStatus.paused),
          Duration.zero,
        ),
        RoutineRowState.paused,
      );
    });

    test('paused, stopped and a changed command say so', () {
      expect(
        at(task(status: RoutineStatus.paused), const Duration(hours: 3)),
        RoutineRowState.paused,
      );
      expect(
        at(task(status: RoutineStatus.stopped), const Duration(hours: 3)),
        RoutineRowState.conditionMet,
      );
      expect(
        at(task(commandChanged: true), const Duration(hours: 3)),
        RoutineRowState.commandChanged,
      );
    });

    test('an edit a session proposed waits for you, a changed command '
        'first (task 334)', () {
      expect(
        at(task(editsOpen: 1), const Duration(hours: 3)),
        RoutineRowState.waitingForYou,
        reason: 'over overdue',
      );
      expect(
        at(task(editsOpen: 1, commandChanged: true), Duration.zero),
        RoutineRowState.commandChanged,
      );
      expect(
        at(task(editsOpen: 1, status: RoutineStatus.paused), Duration.zero),
        RoutineRowState.paused,
      );
    });

    test('overdue five minutes past its time, or waiting for the window', () {
      expect(at(task(), const Duration(minutes: 4)), RoutineRowState.idle);
      expect(at(task(), const Duration(minutes: 5)), RoutineRowState.overdue);
      expect(
        at(task(phase: RoutinePhase.waiting), const Duration(minutes: 6)),
        RoutineRowState.overdue,
      );
      expect(
        at(task(phase: RoutinePhase.waiting), const Duration(minutes: 1)),
        RoutineRowState.idle,
      );
      expect(task().overdueSince(due.add(const Duration(hours: 1))), due);
      expect(task().overdueSince(due), isNull);
      // routines.overdue_after
      final hour = WindowValues.fromJson({'routines.overdue_after': 60})!;
      final half = due.add(const Duration(minutes: 30));
      expect(task().overdueSince(half), due);
      expect(task().overdueSince(half, hour), isNull);
      expect(RoutineRowState.of(task(), half), RoutineRowState.overdue);
      expect(
        RoutineRowState.of(task(), half, values: hour),
        isNot(RoutineRowState.overdue),
      );
      expect(
        task(phase: RoutinePhase.agent)
            .overdueSince(due.add(const Duration(hours: 1))),
        isNull,
        reason: 'a run going is not overdue',
      );
    });
  });
}
