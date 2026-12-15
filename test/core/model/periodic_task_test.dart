import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/periodic_task.dart';
import 'package:saqlume/core/model/snapshot.dart';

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
        ..['periodic_tasks'] = [
          ...fixture,
          {'project': '/p', 'number': 1, 'status': 'gone', 'runner': 'agent'},
          {'number': 2},
          'junk',
        ],
    );

    expect(snapshot.periodicTasks, hasLength(3));
    final watch = snapshot.periodicTasks.first;
    expect(watch.project, '/Users/owner/dev/app');
    expect(watch.number, 84);
    expect(watch.title, 'Watch the issues');
    expect(watch.status, PeriodicStatus.open);
    expect(watch.runner, PeriodicRunner.commandThenAgent);
    expect(watch.rule, 'every 30m');
    expect(watch.next, DateTime.utc(2026, 12, 14, 4, 30));
    expect(watch.nextReason, 'after the release');
    expect(watch.phase, PeriodicPhase.agent);
    expect(watch.session, 'claude 019a1b2c');
    expect(watch.last?.outcome, PeriodicOutcome.failed);
    expect(watch.last?.why, 'exit 3');
    expect(watch.last?.log, '84-11');
    expect(watch.last?.announced, isTrue);
    expect(watch.unannounced?.id, '84-7');
    expect(watch.unannounced?.by, PeriodicTrigger.catchUp);
    expect(watch.unannounced?.report, '2 new issues');
    expect(watch.unannounced?.next, DateTime.utc(2026, 12, 14, 2));
    expect(watch.unannounced?.nextReason, 'a release at seven');
    expect(watch.unannouncedOthers, 2);
    expect(watch.unannouncedThrough, '84-10');
    expect(watch.commandChanged, isFalse);
    expect(watch.editsOpen, 1);

    expect(watch.run, isNull);
    expect(watch.paused, isNull);
    expect(watch.pausable, isFalse);
    expect(watch.lowered, isFalse);
    expect(watch.asks, isFalse);

    final links = snapshot.periodicTasks[1];
    expect(links.status, PeriodicStatus.paused);
    expect(links.runner, PeriodicRunner.command);
    expect(links.next, isNull);
    // Task 152: the condition, the phase waiting for the owner to be away,
    // when it fell due, and the run interrupted three in a row.
    expect(links.when, 'away');
    expect(links.whenAway, isTrue);
    expect(links.phase, PeriodicPhase.away);
    expect(links.awaitingAway, isTrue);
    expect(links.running, isFalse);
    expect(links.due, DateTime.utc(2026, 12, 14, 4));
    expect(links.last?.why, 'owner back');
    expect(links.last?.interrupted, 3);
    expect(links.commandChanged, isTrue);
    expect(links.editsOpen, 0);

    // Task 152: a run the owner paused while the Mac is hot.
    final models = snapshot.periodicTasks.last;
    expect(models.run, '152-7');
    expect(models.onReturn, AwayReturn.pause);
    expect(watch.onReturn, isNull);
    expect(models.running, isTrue);
    expect(models.pausable, isTrue);
    expect(models.lowered, isTrue);
    expect(
      models.paused,
      PeriodicPause(
        by: const [LoadPauseBy.owner, LoadPauseBy.hot],
        since: DateTime.utc(2026, 12, 14, 4, 12),
      ),
    );
  });

  test('a reason of a pause this build does not know is a plain pause', () {
    expect(LoadPauseBy.listFromWire(['lid', 'hot', 'yield', 3]), [
      LoadPauseBy.owner,
      LoadPauseBy.hot,
    ]);
    expect(LoadPauseBy.listFromWire(null), isEmpty);
  });

  test('a snapshot from a helper before them has none', () {
    expect(Snapshot.fromJson(snapshotJson()).periodicTasks, isEmpty);
  });

  group('the pill of a row', () {
    final due = DateTime.utc(2026, 12, 14, 10);
    PeriodicTaskSummary task({
      PeriodicStatus status = PeriodicStatus.open,
      PeriodicPhase? phase,
      String? session,
      bool commandChanged = false,
      DateTime? next,
      int editsOpen = 0,
      PeriodicPause? paused,
    }) => PeriodicTaskSummary(
      project: '/p',
      number: 1,
      title: 'Mail',
      status: status,
      runner: PeriodicRunner.agent,
      next: next ?? due,
      paused: paused,
      phase: phase,
      session: session,
      commandChanged: commandChanged,
      editsOpen: editsOpen,
    );
    PeriodicRowState at(
      PeriodicTaskSummary task,
      Duration after, {
      Set<String> waiting = const {},
    }) => PeriodicRowState.of(
      task,
      due.add(after),
      waitsForOwner: waiting.contains,
    );

    test('a run going is running, its session waiting for you', () {
      final going = task(phase: PeriodicPhase.agent, session: 'claude a');
      expect(at(going, Duration.zero), PeriodicRowState.running);
      expect(
        at(going, Duration.zero, waiting: {'claude a'}),
        PeriodicRowState.waitingForYou,
      );
      expect(
        at(task(phase: PeriodicPhase.command), Duration.zero),
        PeriodicRowState.running,
      );
      expect(
        at(task(phase: PeriodicPhase.launching), Duration.zero),
        PeriodicRowState.running,
      );
    });

    test('a run that stands is not its schedule on pause (task 152)', () {
      final since = PeriodicPause(by: const [LoadPauseBy.hot], since: due);
      expect(
        at(task(phase: PeriodicPhase.command, paused: since), Duration.zero),
        PeriodicRowState.standing,
      );
      // With its schedule on pause as well: what its run does comes first.
      expect(
        at(
          task(
            phase: PeriodicPhase.command,
            paused: since,
            status: PeriodicStatus.paused,
          ),
          Duration.zero,
        ),
        PeriodicRowState.standing,
      );
    });

    test('a run waiting for the owner to be away waits for nobody and is '
        'never overdue (task 152)', () {
      final waiting = task(phase: PeriodicPhase.away);
      expect(waiting.running, isFalse);
      expect(waiting.overdueSince(due.add(const Duration(hours: 3))), isNull);
      expect(
        at(waiting, const Duration(hours: 3)),
        PeriodicRowState.awaitingAway,
      );
      expect(
        at(
          task(phase: PeriodicPhase.away, status: PeriodicStatus.paused),
          Duration.zero,
        ),
        PeriodicRowState.paused,
      );
    });

    test('paused, stopped and a changed command say so', () {
      expect(
        at(task(status: PeriodicStatus.paused), const Duration(hours: 3)),
        PeriodicRowState.paused,
      );
      expect(
        at(task(status: PeriodicStatus.stopped), const Duration(hours: 3)),
        PeriodicRowState.conditionMet,
      );
      expect(
        at(task(commandChanged: true), const Duration(hours: 3)),
        PeriodicRowState.commandChanged,
      );
    });

    test('an edit a session proposed waits for you, a changed command '
        'first (task 334)', () {
      expect(
        at(task(editsOpen: 1), const Duration(hours: 3)),
        PeriodicRowState.waitingForYou,
        reason: 'over overdue',
      );
      expect(
        at(task(editsOpen: 1, commandChanged: true), Duration.zero),
        PeriodicRowState.commandChanged,
      );
      expect(
        at(task(editsOpen: 1, status: PeriodicStatus.paused), Duration.zero),
        PeriodicRowState.paused,
      );
    });

    test('overdue five minutes past its time, or waiting for the window', () {
      expect(at(task(), const Duration(minutes: 4)), PeriodicRowState.idle);
      expect(at(task(), const Duration(minutes: 5)), PeriodicRowState.overdue);
      expect(
        at(task(phase: PeriodicPhase.waiting), const Duration(minutes: 6)),
        PeriodicRowState.overdue,
      );
      expect(
        at(task(phase: PeriodicPhase.waiting), const Duration(minutes: 1)),
        PeriodicRowState.idle,
      );
      expect(task().overdueSince(due.add(const Duration(hours: 1))), due);
      expect(task().overdueSince(due), isNull);
      expect(
        task(phase: PeriodicPhase.agent)
            .overdueSince(due.add(const Duration(hours: 1))),
        isNull,
        reason: 'a run going is not overdue',
      );
    });
  });
}
