import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/owner_only.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/core/model/window_values.dart';

void main() {
  late Directory root;
  late Directory runs;
  final asked = DateTime.utc(2026, 10, 19, 10, 0, 0);

  setUp(() {
    root = Directory.systemTemp.createTempSync('saqlume-journal-');
    addTearDown(() => root.deleteSync(recursive: true));
    runs = Directory('${root.path}/runs');
  });

  RunRecord record(
    String id, {
    RunStatus status = RunStatus.exited,
    DateTime? at,
  }) => RunRecord(
    runId: id,
    sessionId: 'session-1',
    sessionName: 'saqlume',
    sessionCwd: '~/development/my/saqlume',
    cwd: '/Users/owner/development/my/saqlume',
    argv: const ['flutter', 'test'],
    reason: 'run the tests',
    status: status,
    exitCode: status == RunStatus.exited ? 0 : null,
    outputPath: '${runs.path}/$id.log',
    askedAt: at ?? asked,
    startedAt: status == RunStatus.awaitingOwner ? null : asked,
    endedAt: status == RunStatus.exited ? asked : null,
  );

  test('a record reads back as it was written, newest first', () async {
    final journal = await RunJournal.open(runs);
    await journal.put(record('run-1'));
    await journal.put(record('run-2', status: RunStatus.denied));

    final again = await RunJournal.open(runs);

    expect(again.records.map((r) => r.runId), ['run-2', 'run-1']);
    final first = again.records.last;
    expect(first.toJson(), record('run-1').toJson());
    expect(first.sessionCwd, '~/development/my/saqlume');
    expect(first.argv, ['flutter', 'test']);
  });

  test('settled waits for a write nobody awaited', () async {
    final journal = await RunJournal.open(runs);
    // Not awaited, as a run's end is not: it is told before it is written.
    unawaited(journal.put(record('run-1')));

    await journal.settled;

    // Read at once, with no turn of the queue for a write still under way.
    final written = File('${runs.path}/runs.json');
    expect(written.existsSync(), isTrue);
    expect(written.readAsStringSync(), contains('"run-1"'));
  });

  test('a put of a known run replaces it where it stands', () async {
    final journal = await RunJournal.open(runs);
    await journal.put(record('run-1', status: RunStatus.running));
    await journal.put(record('run-2'));
    await journal.put(record('run-1'));

    expect(journal.records.map((r) => r.runId), ['run-2', 'run-1']);
    expect(journal.records.last.status, RunStatus.exited);
  });

  test('statuses go on the wire in snake_case', () async {
    final journal = await RunJournal.open(runs);
    await journal.put(record('run-1', status: RunStatus.awaitingOwner));
    await journal.put(record('run-2', status: RunStatus.spawnFailed));

    final written = File('${runs.path}/runs.json').readAsStringSync();
    expect(written, contains('"awaiting_owner"'));
    expect(written, contains('"spawn_failed"'));
    expect(RunStatus.spawnFailed.wireName, 'spawn_failed');
  });

  // Review Focus 1: the application was restarted while a run went on.
  test('a run that was running when the journal was last open is lost, and '
      'one still waiting for the owner is withdrawn', () async {
    final journal = await RunJournal.open(runs);
    await journal.put(record('run-1', status: RunStatus.running));
    await journal.put(record('run-2', status: RunStatus.awaitingOwner));
    await journal.put(record('run-3'));

    final again = await RunJournal.open(runs);

    final byId = {for (final r in again.records) r.runId: r};
    expect(byId['run-1']!.status, RunStatus.lost);
    expect(byId['run-1']!.message, isNotNull);
    expect(byId['run-2']!.status, RunStatus.withdrawn);
    expect(byId['run-3']!.status, RunStatus.exited);
    // Said on disk too, so a third opening does not have to guess again.
    final onDisk = File('${runs.path}/runs.json').readAsStringSync();
    expect(onDisk, isNot(contains('"running"')));
    expect(onDisk, isNot(contains('"awaiting_owner"')));
  });

  // Review Focus 5: the hundredth run.
  test(
    'the 51st record pushes out the first, and its log goes with it',
    () async {
      final journal = await RunJournal.open(runs);
      for (var i = 1; i <= 50; i += 1) {
        await journal.put(
          record('run-$i', at: asked.add(Duration(seconds: i))),
        );
        File('${runs.path}/run-$i.log').writeAsStringSync('output $i');
      }
      expect(journal.records, hasLength(50));

      await journal.put(
        record('run-51', at: asked.add(const Duration(hours: 1))),
      );

      expect(journal.records, hasLength(50));
      expect(journal.records.first.runId, 'run-51');
      expect(journal.records.map((r) => r.runId), isNot(contains('run-1')));
      expect(File('${runs.path}/run-1.log').existsSync(), isFalse);
      expect(File('${runs.path}/run-2.log').existsSync(), isTrue);
      final again = await RunJournal.open(runs);
      expect(again.records, hasLength(50));
    },
  );

  test('a run still going is not pushed out', () async {
    final journal = await RunJournal.open(runs);
    await journal.put(record('run-0', status: RunStatus.running));
    for (var i = 1; i <= 51; i += 1) {
      await journal.put(record('run-$i'));
    }

    expect(journal.records.map((r) => r.runId), contains('run-0'));
    expect(journal.records.map((r) => r.runId), isNot(contains('run-1')));
  });

  test('a stopped run the window still watches is not pushed out', () async {
    final journal = await RunJournal.open(runs);
    await journal.put(record('run-0', status: RunStatus.stopped));
    journal.hold('run-0');
    for (var i = 1; i <= 51; i += 1) {
      await journal.put(record('run-$i'));
    }

    expect(journal.records.map((r) => r.runId), contains('run-0'));
    expect(journal.records.map((r) => r.runId), isNot(contains('run-1')));

    journal.release('run-0');
    await journal.put(record('run-52'));
    expect(journal.records.map((r) => r.runId), isNot(contains('run-0')));
  });

  test('the record just written is never the one pushed out', () async {
    final journal = await RunJournal.open(runs);
    for (var i = 1; i <= 50; i += 1) {
      await journal.put(record('run-$i', status: RunStatus.awaitingOwner));
    }

    await journal.put(record('run-new', status: RunStatus.denied));

    expect(journal.records.first.runId, 'run-new');
    expect(journal.records, hasLength(51));
  });

  test('agents.commands_kept: as many ended are kept, those waiting beside '
      'them', () async {
    var values = WindowValues.fromJson({'agents.commands_kept': 20})!;
    final journal = await RunJournal.open(runs, values: () => values);
    for (var i = 1; i <= 20; i += 1) {
      await journal.put(record('wait-$i', status: RunStatus.awaitingOwner));
    }
    for (var i = 1; i <= 25; i += 1) {
      await journal.put(record('run-$i'));
    }
    expect(journal.records, hasLength(40));
    expect(journal.records.map((r) => r.runId), contains('run-6'));
    expect(journal.records.map((r) => r.runId), isNot(contains('run-5')));

    values = WindowValues.fromJson({'agents.commands_kept': 30})!;
    await journal.put(record('run-26'));
    expect(journal.records, hasLength(41));
  });

  test('a log no record names is cleared when the journal opens', () async {
    final journal = await RunJournal.open(runs);
    await journal.put(record('run-1'));
    File('${runs.path}/run-1.log').writeAsStringSync('kept');
    File('${runs.path}/run-9.log').writeAsStringSync('orphan');
    File('${runs.path}/notes.txt').writeAsStringSync('not ours');

    await RunJournal.open(runs);

    expect(File('${runs.path}/run-1.log').existsSync(), isTrue);
    expect(File('${runs.path}/run-9.log').existsSync(), isFalse);
    expect(File('${runs.path}/notes.txt').existsSync(), isTrue);
  });

  test('a journal that cannot be read takes its logs with it', () async {
    runs.createSync();
    File('${runs.path}/runs.json').writeAsStringSync('{not json');
    File('${runs.path}/run-1.log').writeAsStringSync('orphan');

    await RunJournal.open(runs);

    expect(File('${runs.path}/run-1.log').existsSync(), isFalse);
  });

  test(
    'a log pushed out by a write that failed goes with the next write',
    () async {
      final journal = await RunJournal.open(runs);
      for (var i = 1; i <= 50; i += 1) {
        await journal.put(
          record('run-$i', at: asked.add(Duration(seconds: i))),
        );
        File('${runs.path}/run-$i.log').writeAsStringSync('output $i');
      }
      // A folder where the journal's temporary file goes: the write fails.
      final blocker = Directory('${runs.path}/.runs.json.tmp')..createSync();

      await expectLater(journal.put(record('run-51')), throwsA(anything));
      expect(File('${runs.path}/run-1.log').existsSync(), isTrue);

      blocker.deleteSync();
      await journal.put(record('run-52'));

      expect(File('${runs.path}/run-1.log').existsSync(), isFalse);
      expect(File('${runs.path}/run-2.log').existsSync(), isFalse);
      expect(File('${runs.path}/run-3.log').existsSync(), isTrue);
    },
  );

  test('the folder is the owner\'s alone, and so is the journal', () async {
    final journal = await RunJournal.open(runs);
    await journal.put(record('run-1'));

    expect(runs.statSync().mode & 0x1FF, 0x1C0);
    expect(File('${runs.path}/runs.json').statSync().mode & 0x1FF, 0x180);
    // Written under another name and renamed: nothing half-written is left.
    expect(
      runs.listSync().map((e) => e.uri.pathSegments.last),
      isNot(contains(endsWith('.tmp'))),
    );
  });

  test('a folder left open to everyone is narrowed to the owner', () async {
    runs.createSync();
    Process.runSync('/bin/chmod', ['755', runs.path]);

    final journal = await RunJournal.open(runs);
    await journal.put(record('run-1'));

    expect(runs.statSync().mode & 0x1FF, 0x1C0);
  });

  test('a folder that cannot be narrowed fails the write, and no journal is '
      'left for everyone to read', () async {
    runs.createSync();
    Process.runSync('/bin/chmod', ['755', runs.path]);
    // Immutable: chmod is refused with EPERM, as for a folder not the
    // owner's.
    Process.runSync('/usr/bin/chflags', ['uchg', runs.path]);
    addTearDown(
      () => Process.runSync('/usr/bin/chflags', ['nouchg', runs.path]),
    );

    final journal = await RunJournal.open(runs);

    await expectLater(
      journal.put(record('run-1')),
      throwsA(
        isA<OwnerOnlyFailure>().having(
          (failure) => failure.reason,
          'reason',
          startsWith('chmod 700 failed'),
        ),
      ),
    );
    expect(runs.listSync(), isEmpty);
  }, tags: 'macos');

  test(
    'a journal that cannot be read starts empty rather than failing',
    () async {
      runs.createSync();
      File('${runs.path}/runs.json').writeAsStringSync('{not json');

      final journal = await RunJournal.open(runs);

      expect(journal.records, isEmpty);
      await journal.put(record('run-1'));
      expect(
        jsonDecode(File('${runs.path}/runs.json').readAsStringSync()),
        isA<Map<String, Object?>>(),
      );
    },
  );

  test('a record whose id is not identifier-shaped is not read', () async {
    runs.createSync();
    final good = record('run-1').toJson();
    final bad = record('run-2').toJson()..['run_id'] = '../escape';
    File('${runs.path}/runs.json').writeAsStringSync(
      jsonEncode({
        'records': [good, bad],
      }),
    );

    final journal = await RunJournal.open(runs);

    expect(journal.records.map((r) => r.runId), ['run-1']);
  });
}
