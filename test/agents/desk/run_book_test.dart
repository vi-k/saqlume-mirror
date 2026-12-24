import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/consent.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/agents/desk/run_log.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/platform/places.dart';

import '../../support/real_shell.dart';

void main() {
  late Directory root;
  late Directory runs;
  late Directory work;
  late AgentRunPolicy policy;
  late List<_Spawn> spawned;
  late Object? spawnFailure;

  /// The case is over: a double spawned now is born ended.
  late bool closing;
  final now = DateTime.utc(2026, 10, 19, 11, 0, 0);

  setUp(() {
    root = Directory.systemTemp.createTempSync('saqlume-runs-');
    addTearDown(() => root.deleteSync(recursive: true));
    runs = Directory('${root.path}/runs');
    work = Directory('${root.path}/work')..createSync();
    policy = AgentRunPolicy.ask;
    spawned = [];
    spawnFailure = null;
    closing = false;
  });

  Future<Process> fakeSpawn(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required Map<String, String> environment,
  }) async {
    final failure = spawnFailure;
    if (failure != null) throw failure;
    final process = _FakeProcess();
    if (closing) process.endIfGoing();
    spawned.add(
      _Spawn(executable, arguments, workingDirectory, environment, process),
    );
    return process;
  }

  Future<RunBook> bookWith({
    RunSpawner? spawn,
    Future<Map<String, String>>? environment,
    DateTime Function()? clock,
    Duration drainPatience = const Duration(seconds: 2),
    int logHead = RunLog.defaultHead,
    int logTail = RunLog.defaultTail,
  }) async {
    final book = RunBook(
      journal: await RunJournal.open(runs),
      consent: Consent(() => policy),
      spawn: spawn ?? fakeSpawn,
      environment:
          environment ??
          SynchronousFuture(const {
            'PATH': '/usr/bin:/bin',
            'HOME': '/Users/owner',
          }),
      now: clock ?? () => now,
      drainPatience: drainPatience,
      logHead: logHead,
      logTail: logTail,
    );
    // The journal's last write runs `chmod`. Left to run after the file's
    // last case, it was forked just as `flutter test` killed the tester, and
    // the fork waited for ever under launchd: seven such `flutter_tester`
    // 2026-11-13…15, all after this file's last case. A double left going
    // ends here, so its watch, which [RunBook.settled] waits for, ends too.
    addTearDown(() async {
      closing = true;
      for (final spawn in spawned) {
        spawn.process.endIfGoing();
      }
      await book.settled;
      book.dispose();
    });
    return book;
  }

  RunAsk askOf({
    String session = 'session-1',
    List<String> argv = const ['flutter', 'test'],
    String? cwd,
  }) => RunAsk(
    sessionId: session,
    sessionName: 'saqlume',
    sessionCwd: '~/development/my/saqlume',
    argv: argv,
    cwd: cwd ?? work.path,
    reason: 'run the tests',
  );

  /// Between the PATH coming in and the spawn lies real file work — the
  /// folder, the log, the journal — and a fixed number of event-queue turns
  /// did not always cover it on a loaded machine.
  Future<void> until(bool Function() done) async {
    final waited = Stopwatch()..start();
    while (!done()) {
      if (waited.elapsed > const Duration(seconds: 5)) {
        fail('still not so after ${waited.elapsed}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  test('under deny the run is denied and nothing is started', () async {
    policy = AgentRunPolicy.deny;
    final book = await bookWith();

    final run = await book.ask(askOf());

    expect(run.status, RunStatus.denied);
    expect(spawned, isEmpty);
    expect(book.describe(run.runId)?.status, RunStatus.denied);
    expect(book.pending, isEmpty);
  });

  test('under allow the command runs, its output goes to its log, and its '
      'end is told with its code', () async {
    policy = AgentRunPolicy.allow;
    final book = await bookWith();

    final run = await book.ask(askOf());

    expect(run.status, RunStatus.running);
    expect(run.startedAt, now);
    final spawn = spawned.single;
    expect(spawn.executable, 'flutter');
    expect(spawn.arguments, ['test']);
    expect(spawn.workingDirectory, work.path);
    expect(spawn.environment, {
      'PATH': '/usr/bin:/bin',
      'HOME': '/Users/owner',
    });
    expect(run.outputPath, '${runs.path}/${run.runId}.log');
    expect(spawn.process.stdinClosed, isTrue);

    spawn.process
      ..out('first\n')
      ..err('oops\n')
      ..out('second\n');
    await pumpEventQueue();
    spawn.process.exit(3);
    await until(() => book.describe(run.runId)!.exitCode != null);

    final done = book.describe(run.runId)!;
    expect(done.status, RunStatus.exited);
    expect(done.exitCode, 3);
    expect(done.endedAt, now);
    expect(File(done.outputPath).readAsStringSync(), 'first\noops\nsecond\n');
    expect(File(done.outputPath).statSync().mode & 0x1FF, 0x180);
    expect(runs.statSync().mode & 0x1FF, 0x1C0);
  });

  test('the runs folder is the owner\'s own, under his home', () {
    expect(
      runsDirectoryPath(
        environment: {'HOME': '/Users/owner'},
        system: PlacesSystem.macos,
      ),
      '/Users/owner/Library/Application Support/Saqlume/runs',
    );
    expect(
      runsDirectoryPath(
        environment: {'HOME': '/home/owner'},
        system: PlacesSystem.linux,
      ),
      '/home/owner/.local/share/saqlume/runs',
    );
  });

  test('a run id has the shape the helper checks identifiers by', () async {
    // Denied, so that twenty asks are twenty records: the same command
    // waiting would be one, and a fourth waiting one refused.
    policy = AgentRunPolicy.deny;
    final book = await bookWith();
    final ids = {
      for (var i = 0; i < 20; i += 1) (await book.ask(askOf())).runId,
    };

    expect(ids, hasLength(20));
    for (final id in ids) {
      expect(id, matches(RegExp(r'^run-[A-Za-z0-9\-_.:]+$')));
      expect(id.length, lessThanOrEqualTo(256));
    }
  });

  test('under ask a session with no answer waits for the owner', () async {
    final book = await bookWith();
    var told = 0;
    book.addListener(() => told += 1);

    final run = await book.ask(askOf());

    expect(run.status, RunStatus.awaitingOwner);
    expect(book.pending.map((r) => r.runId), [run.runId]);
    expect(spawned, isEmpty);
    expect(told, greaterThan(0));
  });

  test('allowing the session starts what it waits with, and its next run '
      'does not wait', () async {
    final book = await bookWith();
    final first = await book.ask(askOf());
    final second = await book.ask(askOf(argv: const ['flutter', 'analyze']));

    await book.settle('session-1', allow: true);

    expect(book.describe(first.runId)!.status, RunStatus.running);
    expect(book.describe(second.runId)!.status, RunStatus.running);
    expect(spawned, hasLength(2));
    expect(book.pending, isEmpty);
    final third = await book.ask(askOf());
    expect(third.status, RunStatus.running);
  });

  test('refusing the session denies what it waits with, and its next run '
      'is denied at once', () async {
    final book = await bookWith();
    final run = await book.ask(askOf());

    await book.settle('session-1', allow: false);

    expect(book.describe(run.runId)!.status, RunStatus.denied);
    expect(spawned, isEmpty);
    expect((await book.ask(askOf())).status, RunStatus.denied);
  });

  test('an answer for one session is not an answer for another', () async {
    final book = await bookWith();
    await book.ask(askOf());
    final other = await book.ask(askOf(session: 'session-2'));

    await book.settle('session-1', allow: true);

    expect(book.describe(other.runId)!.status, RunStatus.awaitingOwner);
    expect(
      (await book.ask(askOf(session: 'session-2'))).status,
      RunStatus.awaitingOwner,
    );
  });

  test('the policy goes before the session\'s answer', () async {
    final book = await bookWith();
    await book.ask(askOf());
    await book.settle('session-1', allow: false);

    policy = AgentRunPolicy.allow;
    expect((await book.ask(askOf())).status, RunStatus.running);
    policy = AgentRunPolicy.ask;
    expect((await book.ask(askOf())).status, RunStatus.denied);
  });

  /// «Always allow» or «always deny», ticked on the plaque or chosen on the
  /// settings page, is an answer to what already waits too: under it nothing
  /// is asked again, so nothing would ever answer those.
  test('a policy of allow or deny settles every session that waits', () async {
    final book = await bookWith();
    final first = await book.ask(askOf());
    final second = await book.ask(askOf(session: 'session-2'));

    await book.followPolicy(AgentRunPolicy.ask);
    expect(book.pending, hasLength(2));

    policy = AgentRunPolicy.allow;
    await book.followPolicy(AgentRunPolicy.allow);
    expect(book.pending, isEmpty);
    expect(book.describe(first.runId)!.status, RunStatus.running);
    expect(book.describe(second.runId)!.status, RunStatus.running);
    expect(spawned, hasLength(2));

    policy = AgentRunPolicy.ask;
    final third = await book.ask(askOf(session: 'session-3'));
    policy = AgentRunPolicy.deny;
    await book.followPolicy(AgentRunPolicy.deny);
    expect(book.describe(third.runId)!.status, RunStatus.denied);
    expect(spawned, hasLength(2));
  });

  /// A run allowed before the PATH is in waits for it before its first
  /// write; whoever shows what waits is told it has left at once.
  test('listeners hear at once that an allowed run no longer waits', () async {
    final path = Completer<Map<String, String>>();
    final book = await bookWith(environment: path.future);
    // Before the book's own teardown, which waits for these starts.
    addTearDown(() => path.complete(const {}));
    await book.ask(askOf());
    await book.ask(askOf(session: 'session-2'));
    var told = 0;
    book.addListener(() => told++);

    unawaited(book.settle('session-1', allow: true));
    expect(told, greaterThan(0));
    expect(book.pending.map((run) => run.sessionId), ['session-2']);

    told = 0;
    policy = AgentRunPolicy.allow;
    unawaited(book.followPolicy(AgentRunPolicy.allow));
    expect(told, greaterThan(0));
    expect(book.pending, isEmpty);
  });

  /// The owner's policy starts what waits, and nobody awaits it: the window
  /// follows the setting on every snapshot. The start writes the log and the
  /// journal with `chmod`, and a test file that ended before them would leave
  /// that fork waiting for ever under launchd.
  test('settled waits for a start nobody awaited', () async {
    // Slow to say no, so the journal is quiet while the start still goes.
    final book = await bookWith(
      spawn: (_, _, {required workingDirectory, required environment}) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        throw const ProcessException('flutter', [], 'no such file');
      },
    );
    final run = await book.ask(askOf());
    policy = AgentRunPolicy.allow;
    unawaited(book.followPolicy(AgentRunPolicy.allow));

    await book.settled;

    // Read at once, with no turn of the queue for a start still under way.
    final journal = File('${runs.path}/runs.json').readAsStringSync();
    expect(journal, contains('"spawn_failed"'));
    expect(book.describe(run.runId)!.status, RunStatus.spawnFailed);
  });

  /// The setting is the owner's word for every session, not an answer to
  /// each: back under «ask», the sessions it settled are asked again.
  test('a policy settles without answering the sessions', () async {
    final book = await bookWith();
    await book.ask(askOf());
    policy = AgentRunPolicy.allow;
    await book.followPolicy(AgentRunPolicy.allow);

    policy = AgentRunPolicy.ask;
    expect((await book.ask(askOf())).status, RunStatus.awaitingOwner);
  });

  // Review Focus 4.
  test(
    'a command that cannot be started ends spawn_failed, with why',
    () async {
      policy = AgentRunPolicy.allow;
      spawnFailure = const ProcessException(
        'nosuch',
        [],
        'No such file or directory',
        2,
      );
      final book = await bookWith();

      final run = await book.ask(askOf(argv: const ['nosuch']));

      expect(run.status, RunStatus.spawnFailed);
      expect(run.message, contains('No such file or directory'));
      expect(run.endedAt, now);
      expect(book.describe(run.runId)!.status, RunStatus.spawnFailed);
    },
  );

  test(
    'a folder that is not there ends spawn_failed before anything starts',
    () async {
      policy = AgentRunPolicy.allow;
      final book = await bookWith();

      final run = await book.ask(askOf(cwd: '${root.path}/nowhere'));

      expect(run.status, RunStatus.spawnFailed);
      expect(run.message, contains('nowhere'));
      expect(spawned, isEmpty);
    },
  );

  test(
    'a stop sends SIGTERM, and the exit after it keeps the run stopped',
    () async {
      policy = AgentRunPolicy.allow;
      final book = await bookWith();
      final run = await book.ask(askOf());

      final stopped = await book.stop(run.runId);

      expect(stopped!.status, RunStatus.stopped);
      expect(spawned.single.process.signals, [ProcessSignal.sigterm]);
      spawned.single.process.exit(-15);
      await until(() => book.describe(run.runId)!.exitCode != null);
      final after = book.describe(run.runId)!;
      expect(after.status, RunStatus.stopped);
      expect(after.exitCode, -15);
      expect(after.endedAt, now);
    },
  );

  test(
    'a stop of a run still waiting withdraws it and starts nothing',
    () async {
      final book = await bookWith();
      final run = await book.ask(askOf());

      final stopped = await book.stop(run.runId);

      expect(stopped!.status, RunStatus.withdrawn);
      expect(book.pending, isEmpty);
      await book.settle('session-1', allow: true);
      expect(spawned, isEmpty);
    },
  );

  test('a stop of a run nobody knows is null', () async {
    final book = await bookWith();

    expect(await book.stop('run-nobody'), isNull);
    expect(book.describe('run-nobody'), isNull);
  });

  test(
    'a session that left takes its waiting runs and its answer with it',
    () async {
      final book = await bookWith();
      final gone = await book.ask(askOf(session: 'session-gone'));
      final staying = await book.ask(askOf());
      await book.settle('session-answered', allow: true);

      book.sessionsLeft({'session-1'});
      await pumpEventQueue();

      expect(book.describe(gone.runId)!.status, RunStatus.withdrawn);
      expect(book.describe(staying.runId)!.status, RunStatus.awaitingOwner);
      // The answer «for this session» went with the session: a new session of
      // that id would be asked again.
      expect(
        (await book.ask(askOf(session: 'session-answered'))).status,
        RunStatus.awaitingOwner,
      );
    },
  );

  test('the records are the journal\'s, newest first', () async {
    final book = await bookWith();
    final first = await book.ask(askOf());
    final second = await book.ask(askOf(session: 'session-2'));

    expect(book.records.map((r) => r.runId), [second.runId, first.runId]);
    expect(book.records.first.sessionCwd, '~/development/my/saqlume');
  });

  test(
    'the owner\'s login shell names the PATH, absolute folders only',
    () async {
      final asked = <Object>[];
      final environment = await runEnvironment(
        console: const {'PATH': '/usr/bin:/bin', 'HOME': '/Users/owner'},
        shell: '/bin/zsh',
        ask: (shell, arguments, {required patience}) async {
          asked.addAll([shell, arguments, patience]);
          return 'saqlume-answer:'
              '/opt/homebrew/bin:relative/bin::/usr/bin:~/bin:/bin';
        },
      );

      // As a terminal starts it: what .zshrc adds is there too.
      expect(asked, [
        '/bin/zsh',
        ['-i', '-l', '-c', 'printf "%s%s\\n" saqlume-answer: "\$PATH"'],
        const Duration(seconds: 5),
      ]);
      expect(environment, {
        'PATH': '/opt/homebrew/bin:/usr/bin:/bin',
        'HOME': '/Users/owner',
      });
    },
  );

  test('a shell that gives no marked answer interactive is asked again as a '
      'login shell', () async {
    for (final interactive in [null, 'something .zshrc printed last']) {
      final asked = <List<String>>[];
      final environment = await runEnvironment(
        console: const {'PATH': '/usr/bin:/bin', 'HOME': '/Users/owner'},
        shell: '/bin/zsh',
        ask: (_, arguments, {required patience}) async {
          asked.add(arguments);
          return arguments.first == '-i'
              ? interactive
              : '/opt/homebrew/bin:/usr/bin';
        },
      );

      expect(asked.last, [
        '-l',
        '-c',
        'printf "%s\\n" "\$PATH"',
      ], reason: '$interactive');
      expect(environment['PATH'], '/opt/homebrew/bin:/usr/bin');
    }
  });

  test('with a real zsh the marked answer is the PATH .zshrc leaves', () async {
    final home = Directory('${root.path}/home')..createSync();
    File('${home.path}/.zshrc').writeAsStringSync(
      'echo chatter from zshrc\nexport PATH=/from/zshrc:\$PATH\n',
    );
    final environment = await runEnvironment(
      console: {'PATH': '/usr/bin:/bin', 'HOME': home.path},
      shell: '/bin/zsh',
      ask: (shell, arguments, {required patience}) => askLoginShell(
        '/usr/bin/env',
        ['ZDOTDIR=${home.path}', 'HOME=${home.path}', shell, ...arguments],
        patience: patience,
      ),
      patience: shellPatience,
    );

    expect(environment['PATH'], startsWith('/from/zshrc:'));
  }, tags: 'macos');

  test(
    'a login shell that says nothing leaves the window\'s own PATH',
    () async {
      for (final answer in [null, '', 'relative:also/relative']) {
        final environment = await runEnvironment(
          console: const {'PATH': '/usr/bin:/bin', 'HOME': '/Users/owner'},
          shell: '/bin/zsh',
          ask: (_, _, {required patience}) async => answer,
        );

        expect(environment['PATH'], '/usr/bin:/bin', reason: '$answer');
      }
    },
  );

  test('an allowed run is answered at once while the PATH is still asked for, '
      'and starts once it is in', () async {
    policy = AgentRunPolicy.allow;
    final path = Completer<Map<String, String>>();
    final book = await bookWith(environment: path.future);

    final run = await book.ask(askOf());

    expect(run.status, RunStatus.running);
    expect(run.startedAt, isNull);
    expect(spawned, isEmpty);
    expect(book.describe(run.runId)!.status, RunStatus.running);

    path.complete(const {'PATH': '/opt/homebrew/bin:/usr/bin', 'HOME': '/x'});
    await until(() => book.describe(run.runId)!.startedAt != null);

    expect(spawned.single.environment['PATH'], '/opt/homebrew/bin:/usr/bin');
    expect(book.describe(run.runId)!.startedAt, now);
    expect(book.describe(run.runId)!.status, RunStatus.running);
  });

  /// The agent reads `awaiting_owner` as «tell the owner and wait». A run the
  /// owner has allowed — on the plaque or by the setting — and that only waits
  /// for the PATH is not that, and its journal must not say it is either: a
  /// window that quit meanwhile would call it withdrawn, before an owner who
  /// had answered.
  test('a run the owner allowed is told as running while it is held back, '
      'and ends as it ends', () async {
    final path = Completer<Map<String, String>>();
    final book = await bookWith(environment: path.future);
    spawnFailure = ProcessException('flutter', const []);
    final run = await book.ask(askOf());
    expect(book.describe(run.runId)!.status, RunStatus.awaitingOwner);

    unawaited(book.settle('session-1', allow: true));

    expect(book.pending, isEmpty);
    expect(book.describe(run.runId)!.status, RunStatus.running);

    path.complete(const {'PATH': '/usr/bin'});
    await until(() => book.describe(run.runId)!.status != RunStatus.running);

    expect(book.describe(run.runId)!.status, RunStatus.spawnFailed);
  });

  test(
    'a run stopped while the PATH is still asked for never starts',
    () async {
      policy = AgentRunPolicy.allow;
      final path = Completer<Map<String, String>>();
      final book = await bookWith(environment: path.future);
      final run = await book.ask(askOf());

      final stopping = book.stop(run.runId);
      path.complete(const {'PATH': '/usr/bin'});
      final stopped = await stopping;

      expect(stopped!.status, RunStatus.stopped);
      expect(stopped.endedAt, now);
      expect(stopped.message, 'Stopped before it started.');
      expect(spawned, isEmpty);
      expect(book.describe(run.runId)!.status, RunStatus.stopped);
    },
  );

  test('a run allowed while the PATH is asked for starts even if its session '
      'has left by then, as a running one goes on', () async {
    policy = AgentRunPolicy.allow;
    final path = Completer<Map<String, String>>();
    final book = await bookWith(environment: path.future);
    final run = await book.ask(askOf());

    book.sessionsLeft(const {});
    path.complete(const {'PATH': '/usr/bin'});
    await until(() => spawned.isNotEmpty);

    expect(book.describe(run.runId)!.status, RunStatus.running);
    expect(book.describe(run.runId)!.startedAt, now);
  });

  test(
    'a stopped run whose process is still alive is not pushed out',
    () async {
      policy = AgentRunPolicy.allow;
      final book = await bookWith();
      final stubborn = await book.ask(askOf());
      await book.stop(stubborn.runId);

      policy = AgentRunPolicy.deny;
      for (var i = 0; i < RunJournal.keep; i += 1) {
        await book.ask(askOf());
      }
      expect(book.records.map((r) => r.runId), contains(stubborn.runId));

      spawned.single.process.exit(-15);
      await until(() => book.describe(stubborn.runId)!.exitCode != null);
      await book.ask(askOf());
      expect(book.records.map((r) => r.runId), isNot(contains(stubborn.runId)));
    },
  );

  test('a refusal does not write over a run stopped meanwhile', () async {
    final book = await bookWith();
    await book.ask(askOf());
    final second = await book.ask(askOf());

    final settling = book.settle('session-1', allow: false);
    final stopped = await book.stop(second.runId);
    await settling;

    expect(book.describe(second.runId)!.status, stopped!.status);
  });

  // The owner's choice of 2026-10-21: a window that stalled past the helper's
  // five seconds answered `app_timeout` for a run it had started, and the
  // agent's second ask started it again.
  group('asks again after a timeout', () {
    late DateTime moment;
    setUp(() {
      policy = AgentRunPolicy.allow;
      moment = now;
    });

    test('the same command still running is the run already started', () async {
      final book = await bookWith(clock: () => moment);
      final first = await book.ask(askOf());
      moment = now.add(const Duration(seconds: 29));

      final again = await book.ask(askOf());

      expect(again.runId, first.runId);
      expect(again.status, RunStatus.running);
      expect(spawned, hasLength(1));
      expect(book.records, hasLength(1));
    });

    test('thirty seconds on it is a new run', () async {
      final book = await bookWith(clock: () => moment);
      final first = await book.ask(askOf());
      moment = now.add(const Duration(seconds: 30));

      final again = await book.ask(askOf());

      expect(again.runId, isNot(first.runId));
      expect(spawned, hasLength(2));
    });

    test('once the first has ended it is a new run', () async {
      final book = await bookWith(clock: () => moment);
      final first = await book.ask(askOf());
      spawned.single.process.exit(0);
      await until(() => book.describe(first.runId)!.exitCode != null);

      final again = await book.ask(askOf());

      expect(again.runId, isNot(first.runId));
      expect(spawned, hasLength(2));
    });

    test('another session or folder is another run', () async {
      final book = await bookWith(clock: () => moment);
      final first = await book.ask(askOf());

      final other = await book.ask(askOf(session: 'session-2'));
      final elsewhere = await book.ask(askOf(cwd: root.path));

      expect(other.runId, isNot(first.runId));
      expect(elsewhere.runId, isNot(first.runId));
      expect(spawned, hasLength(3));
    });
  });

  // Final review I1: an agent that asks again while the owner is away must
  // not pile up runs that one click would then start all at once.
  group('asks while the owner is away', () {
    String journalText() => File('${runs.path}/runs.json').readAsStringSync();

    test('the same command asked again is the run already waiting', () async {
      final book = await bookWith();
      final first = await book.ask(askOf());
      final written = journalText();

      final again = await book.ask(askOf());
      final third = await book.ask(askOf());

      expect(again.runId, first.runId);
      expect(third.runId, first.runId);
      expect(again.status, RunStatus.awaitingOwner);
      expect(book.pending.map((run) => run.runId), [first.runId]);
      expect(book.records, hasLength(1));
      expect(journalText(), written);
    });

    test('the same command in another folder is another run', () async {
      final book = await bookWith();
      final first = await book.ask(askOf());
      final elsewhere = await book.ask(askOf(cwd: root.path));

      expect(elsewhere.runId, isNot(first.runId));
      expect(book.pending, hasLength(2));
    });

    test('three different commands wait, and a fourth is refused', () async {
      final book = await bookWith();
      for (final word in ['one', 'two', 'three']) {
        await book.ask(askOf(argv: ['echo', word]));
      }
      expect(book.pending, hasLength(3));
      final written = journalText();

      await expectLater(
        book.ask(askOf(argv: const ['echo', 'four'])),
        throwsA(
          isA<RunRefusal>().having(
            (refusal) => refusal.code,
            'code',
            'too_many_waiting',
          ),
        ),
      );

      expect(book.pending, hasLength(3));
      expect(book.records, hasLength(3));
      expect(journalText(), written);
      // One of the three asked again is still the run that waits.
      final again = await book.ask(askOf(argv: const ['echo', 'two']));
      expect(again.status, RunStatus.awaitingOwner);
      expect(book.records, hasLength(3));
    });

    test('one session\'s waiting runs do not count against another', () async {
      final book = await bookWith();
      for (final word in ['one', 'two', 'three']) {
        await book.ask(askOf(argv: ['echo', word]));
      }

      final other = await book.ask(
        askOf(session: 'session-2', argv: const ['echo', 'four']),
      );

      expect(other.status, RunStatus.awaitingOwner);
      expect(book.pending, hasLength(4));
    });

    test('sessions together wait for no more than the window holds', () async {
      final book = await bookWith();
      // Two runs from each of six sessions: none is at its own limit.
      for (var i = 0; i < RunBook.maxWaiting; i += 1) {
        await book.ask(
          askOf(session: 'session-${i ~/ 2}', argv: ['echo', '$i']),
        );
      }
      expect(book.pending, hasLength(RunBook.maxWaiting));
      final written = journalText();

      await expectLater(
        book.ask(askOf(session: 'session-new', argv: const ['echo', 'more'])),
        throwsA(
          isA<RunRefusal>().having(
            (refusal) => refusal.code,
            'code',
            'too_many_waiting',
          ),
        ),
      );

      expect(book.pending, hasLength(RunBook.maxWaiting));
      expect(journalText(), written);
      // A run already waiting, asked again, is still that run.
      final again = await book.ask(
        askOf(session: 'session-0', argv: const ['echo', '0']),
      );
      expect(again.status, RunStatus.awaitingOwner);
      expect(book.pending, hasLength(RunBook.maxWaiting));
    });

    test(
      'a session the owner allows is not held by the others\' waiting',
      () async {
        final book = await bookWith();
        for (var i = 0; i < RunBook.maxWaiting; i += 1) {
          await book.ask(
            askOf(session: 'session-${i ~/ 2}', argv: ['echo', '$i']),
          );
        }
        policy = AgentRunPolicy.allow;

        final run = await book.ask(
          askOf(session: 'session-new', argv: const ['echo', 'more']),
        );

        expect(run.status, RunStatus.running);
      },
    );
  });

  group('RunAsk.fromCall', () {
    Map<String, Object?> call() => {
      'argv': ['flutter', 'test'],
      'cwd': '/Users/owner/development/my/saqlume',
      'reason': 'run the tests',
      'session': {
        'id': 'session-1',
        'name': 'saqlume',
        'cwd': '~/development/my/saqlume',
        'vendor': 'claude',
      },
    };

    test('reads what the helper sends', () {
      final ask = RunAsk.fromCall(call());

      expect(ask.sessionId, 'session-1');
      expect(ask.sessionName, 'saqlume');
      expect(ask.sessionCwd, '~/development/my/saqlume');
      expect(ask.argv, ['flutter', 'test']);
      expect(ask.cwd, '/Users/owner/development/my/saqlume');
      expect(ask.reason, 'run the tests');
    });

    test('takes a session with no name and no folder', () {
      final ask = RunAsk.fromCall(
        call()..['session'] = {'id': 'session-1', 'name': null, 'cwd': null},
      );

      expect(ask.sessionName, isNull);
      expect(ask.sessionCwd, isNull);
    });

    // An empty argument is a word a command may need, `git commit -m ''`
    // for one, and the helper lets it through: only the program may not be
    // empty, on both sides.
    test('takes an empty word after the first', () {
      final ask = RunAsk.fromCall(
        call()..['argv'] = ['git', 'commit', '--allow-empty', '-m', ''],
      );

      expect(ask.argv, ['git', 'commit', '--allow-empty', '-m', '']);
    });

    test('refuses a call it cannot read', () {
      for (final broken in <Map<String, Object?>>[
        call()..remove('argv'),
        call()..['argv'] = <Object?>[],
        call()..['argv'] = ['', 'test'],
        call()..['argv'] = ['flutter', 7],
        call()..['cwd'] = 'relative/folder',
        call()..remove('reason'),
        call()..remove('session'),
        call()..['session'] = {'name': 'saqlume'},
      ]) {
        expect(
          () => RunAsk.fromCall(broken),
          throwsFormatException,
          reason: '$broken',
        );
      }
    });
  });

  group('with a real process', () {
    test(
      'both streams land in the log and the code is the command\'s',
      () async {
        policy = AgentRunPolicy.allow;
        final book = await bookWith(spawn: spawnRun);

        final run = await book.ask(
          askOf(
            argv: const ['/bin/sh', '-c', 'echo out; echo err >&2; exit 3'],
          ),
        );
        expect(run.status, RunStatus.running);
        final done = await _settled(book, run.runId);

        expect(done.status, RunStatus.exited);
        expect(done.exitCode, 3);
        final log = File(done.outputPath).readAsStringSync();
        expect(log, contains('out\n'));
        expect(log, contains('err\n'));
      },
    );

    test('a bare command is found on the PATH it is given, not on the '
        'window\'s', () async {
      policy = AgentRunPolicy.allow;
      final bin = Directory('${root.path}/bin')..createSync();
      final script = File('${bin.path}/saqlume-probe-tool')
        ..writeAsStringSync('#!/bin/sh\necho found it in "\$PWD"\n');
      await Process.run('/bin/chmod', ['755', script.path]);
      expect(
        Platform.environment['PATH']!.split(':'),
        isNot(contains(bin.path)),
      );
      final asked = <List<String>>[];
      final book = await bookWith(
        spawn: spawnRun,
        // What the owner's login shell says his PATH is; the console's is
        // the window's own.
        environment: runEnvironment(
          console: {'PATH': '/usr/bin:/bin', 'HOME': root.path},
          shell: '/bin/zsh',
          ask: (shell, arguments, {required patience}) async {
            asked.add([shell, ...arguments, '$patience']);
            return '${bin.path}:/usr/bin:/bin';
          },
        ),
      );

      final run = await book.ask(askOf(argv: const ['saqlume-probe-tool']));
      final done = await _settled(book, run.runId);

      expect(done.status, RunStatus.exited, reason: done.message);
      expect(done.exitCode, 0);
      expect(File(done.outputPath).readAsStringSync(), contains('found it in'));
    });

    // Dart 3.14 starts a child with posix_spawnp, which searches the window's
    // PATH: a name it lacks would be found there and run.
    test('a bare command missing from the PATH it is given is not looked for '
        'on the window\'s', () async {
      policy = AgentRunPolicy.allow;
      final bin = Directory('${root.path}/bin')..createSync();
      expect(File('/bin/ls').existsSync(), isTrue);
      final book = await bookWith(
        spawn: spawnRun,
        environment: runEnvironment(
          console: {'PATH': '/usr/bin:/bin', 'HOME': root.path},
          shell: '/bin/zsh',
          ask: (shell, arguments, {required patience}) async => bin.path,
        ),
      );

      final run = await book.ask(askOf(argv: const ['ls']));
      final done = await _settled(book, run.runId);

      expect(done.status, RunStatus.spawnFailed);
      expect(done.message, 'ls did not start: No such file or directory');
    });

    test('the child has the environment it is given and nothing of the '
        'window\'s', () async {
      policy = AgentRunPolicy.allow;
      final own = Platform.environment.keys
          .where((name) => name != 'PATH' && name != 'HOME')
          .toList();
      expect(own, isNotEmpty, reason: 'the test needs a variable of its own');
      final book = await bookWith(spawn: spawnRun);

      final run = await book.ask(askOf(argv: const ['/usr/bin/env']));
      final done = await _settled(book, run.runId);

      final said = File(done.outputPath).readAsStringSync();
      expect(said, contains('HOME=/Users/owner'));
      for (final name in own) {
        expect(said, isNot(contains('\n$name=')), reason: name);
        expect(said, isNot(startsWith('$name=')), reason: name);
      }
    });

    test('a bare command on no PATH at all is spawn_failed', () async {
      policy = AgentRunPolicy.allow;
      final book = await bookWith(spawn: spawnRun);

      final run = await book.ask(
        askOf(argv: const ['saqlume-surely-no-such-tool']),
      );

      expect(run.status, RunStatus.spawnFailed);
      expect(run.message, isNotEmpty);
    });

    test(
      'a child left holding the output does not keep the run going',
      () async {
        policy = AgentRunPolicy.allow;
        final book = await bookWith(
          spawn: spawnRun,
          drainPatience: const Duration(milliseconds: 200),
        );
        final clock = Stopwatch()..start();

        // The sleep left behind holds both pipes for three seconds after the
        // shell has exited.
        final run = await book.ask(
          askOf(argv: const ['/bin/sh', '-c', 'echo before; sleep 3 & exit 4']),
        );
        final done = await _settled(book, run.runId);

        expect(done.status, RunStatus.exited);
        expect(done.exitCode, 4);
        expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
        expect(File(done.outputPath).readAsStringSync(), contains('before\n'));
      },
    );

    test('a long output keeps its start and its end, and the log stays '
        'under its ceiling', () async {
      policy = AgentRunPolicy.allow;
      final book = await bookWith(spawn: spawnRun, logHead: 100, logTail: 50);

      final run = await book.ask(
        askOf(
          argv: const [
            '/bin/sh',
            '-c',
            'i=0; while [ \$i -lt 2000 ]; do echo line-\$i; i=\$((i+1)); '
                'done; echo last',
          ],
        ),
      );
      final done = await _settled(book, run.runId);

      expect(done.exitCode, 0);
      final log = File(done.outputPath).readAsStringSync();
      expect(log, startsWith('line-0\nline-1\n'));
      expect(log, contains('bytes of output left out]\n'));
      expect(log, endsWith('line-1999\nlast\n'));
      expect(log.length, lessThan(100 + 50 + 64));
    });

    test('the child gets no stdin to wait on', () async {
      policy = AgentRunPolicy.allow;
      final book = await bookWith(spawn: spawnRun);

      // `cat` with an open stdin would wait for ever.
      final run = await book.ask(askOf(argv: const ['/bin/cat']));
      final done = await _settled(book, run.runId);

      expect(done.status, RunStatus.exited);
      expect(done.exitCode, 0);
    });
  });
}

/// Waits for a real process to end, up to a few seconds.
Future<RunRecord> _settled(RunBook book, String runId) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    final record = book.describe(runId)!;
    if (record.status != RunStatus.running) return record;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('the run $runId never ended');
}

final class _Spawn {
  _Spawn(
    this.executable,
    this.arguments,
    this.workingDirectory,
    this.environment,
    this.process,
  );

  final String executable;
  final List<String> arguments;
  final String workingDirectory;
  final Map<String, String> environment;
  final _FakeProcess process;
}

final class _FakeProcess implements Process {
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();
  final _exit = Completer<int>();
  // Closed by the book under test; that it was is what the case asks.
  // ignore: close_sinks
  final _stdin = _ClosedSink();
  final signals = <ProcessSignal>[];

  bool get stdinClosed => _stdin.closed;

  void out(String text) => _stdout.add(utf8.encode(text));
  void err(String text) => _stderr.add(utf8.encode(text));

  /// Ends it as a kill would, unless it has ended already.
  void endIfGoing() {
    if (!_exit.isCompleted) exit(-9);
  }

  void exit(int code) {
    unawaited(_stdout.close());
    unawaited(_stderr.close());
    _exit.complete(code);
  }

  @override
  Stream<List<int>> get stdout => _stdout.stream;

  @override
  Stream<List<int>> get stderr => _stderr.stream;

  @override
  IOSink get stdin => _stdin;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  int get pid => 4321;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    return true;
  }
}

final class _ClosedSink implements IOSink {
  bool closed = false;

  @override
  Future<void> close() async => closed = true;

  @override
  Future<void> get done async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
