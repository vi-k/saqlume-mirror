import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/bottom_terminal.dart';
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/console/console_session.dart';
import 'package:saqlume/console/shell_place.dart';
import 'package:saqlume/console/shell_terminal.dart';
import 'package:saqlume/core/ipc/routine_calls.dart';
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/window/window_routine_terminals.dart';

import '../support/fake_console_pty.dart';

const _project = '/Users/owner/work/panel';
const _prompt = '\x1b]133;A\x07% \x1b]133;B\x07';

/// Task 522: which terminal of the window the command of a routine goes in.
void main() {
  late FakeConsoleWorld world;
  late ConsoleConductor conductor;
  late WindowRoutineTerminals terminals;
  ConsoleSession? console;
  ShellTerminal? codex;
  String? shownProject;
  late List<ShellSpot> shown;
  late Set<String> missing;

  setUp(() {
    world = FakeConsoleWorld();
    console = codex = null;
    shownProject = _project;
    shown = [];
    missing = {};
  });

  tearDown(() => world.cleanUp());

  void run(void Function(FakeAsync async) body) => fakeAsync((async) {
    conductor = ConsoleConductor(runtime: world.runtime());
    terminals = WindowRoutineTerminals(
      consoles: conductor,
      centre: () => (console: console, codex: codex),
      projectShown: () => shownProject,
      show: shown.add,
      folderExists: (folder) => !missing.contains(folder),
      language: () => 'ru',
    );
    body(async);
    unawaited(conductor.releaseAll());
    async.elapse(const Duration(seconds: 5));
  });

  RoutineTerminalOrder order({
    int count = 1,
    String key = 'watch',
    String project = _project,
    RoutinePlace place = RoutinePlace.bottom,
    RoutineTrigger by = RoutineTrigger.owner,
  }) => RoutineTerminalOrder(
    project: project,
    routine: key,
    title: 'Run $key',
    run: '$key-$count',
    place: place,
    by: by,
    keeper: '/Users/owner/Application Support/Saqlume/bin/saqlume-run',
    address: 'abc/$key/$key-$count',
  );

  String typed(int count, {String key = 'watch'}) =>
      "\x05\x15'/Users/owner/Application Support/Saqlume/bin/saqlume-run' "
      '--terminal=ru abc/$key/$key-$count\r';

  String? start(FakeAsync async, RoutineTerminalOrder order) {
    var done = false;
    String? refused;
    unawaited(
      terminals.start(order).then((answer) {
        done = true;
        refused = answer;
      }),
    );
    async.elapse(const Duration(milliseconds: 10));
    expect(done, isTrue);
    return refused;
  }

  /// The shell of [bottom], at its prompt.
  FakeConsolePty live(FakeAsync async, BottomTerminal bottom) {
    unawaited(bottom.start(folder: _project, columns: 80, rows: 20));
    async.flushMicrotasks();
    final pty = world.ptys.last;
    pty.say(_prompt);
    async.flushMicrotasks();
    return pty;
  }

  ConsoleSession conversation(FakeAsync async, [String job = '00000001']) {
    final session = conductor.open(job);
    async.flushMicrotasks();
    return session;
  }

  RoutineTaskSummary summary({
    int? last,
    String key = 'watch',
    String project = _project,
    String title = 'Run watch',
  }) => RoutineTaskSummary(
    project: project,
    key: key,
    title: title,
    status: RoutineStatus.open,
    runner: RoutineRunner.command,
    manual: true,
    inTerminal: true,
    last: last == null
        ? null
        : RoutineRunLine(
            id: '$key-$last',
            started: DateTime(2026, 12, 26),
            ended: DateTime(2026, 12, 26, 1),
            outcome: RoutineOutcome.nothing,
          ),
  );

  test("the owner's run goes under the project's Conversation in the centre, "
      'and that terminal is shown', () {
    run((async) {
      console = conversation(async);
      final pty = live(async, conductor.bottomOf(console!));

      expect(start(async, order()), isNull);
      expect(pty.written.last, typed(1));
      expect(shown.single, isA<ConsoleBottomSpot>());
      expect((shown.single as ConsoleBottomSpot).console, same(console));
      expect(conductor.shellTerminals, isEmpty);
    });
  });

  test("a bottom terminal never opened takes the line at its shell's first "
      'prompt', () {
    run((async) {
      console = conversation(async);
      expect(start(async, order()), isNull);
      expect(shown.single, isA<ConsoleBottomSpot>());
      // The window opens it; its shell starts then.
      final pty = live(async, conductor.bottomOf(console!));
      expect(pty.written.last, typed(1));
    });
  });

  test('under codex as under Claude Code', () {
    run((async) {
      codex = conductor.openTerminal(_project);
      final pty = live(async, conductor.terminalBottomOf(codex!));
      expect(start(async, order()), isNull);
      expect(pty.written.last, typed(1));
      final spot = shown.single as TerminalSpot;
      expect(spot.terminal, same(codex));
      expect(spot.bottom, isTrue);
    });
  });

  test('a busy one, one with a line typed, a page and the Conversation of '
      'another project send it to a terminal of its own, shown', () {
    run((async) {
      console = conversation(async);
      final bottom = conductor.bottomOf(console!);
      final pty = live(async, bottom);

      world.children[pty.pid] = ['vim'];
      expect(start(async, order(key: 'busy')), isNull);
      world.children[pty.pid] = const [];
      final token = world.spawns.last.environment['SAQLUME_TOKEN']!;
      pty.say('\x1b]$inputOsc;$token;git st\x07git st');
      async.flushMicrotasks();
      final before = pty.written.length;
      expect(start(async, order(key: 'typed')), isNull);
      pty.say('\x1b]$inputOsc;$token;\x07');
      async.flushMicrotasks();

      shownProject = '/Users/owner/work/other';
      expect(start(async, order(key: 'other')), isNull);
      shownProject = _project;
      console = null;
      expect(start(async, order(key: 'page')), isNull);

      expect(pty.written, hasLength(before), reason: 'nothing typed there');
      expect(
        [for (final terminal in conductor.shellTerminals) terminal.routine],
        [
          for (final key in ['busy', 'typed', 'other', 'page'])
            (project: _project, key: key),
        ],
      );
      expect(
        [
          for (final spot in shown)
            spot is TerminalSpot && !spot.bottom ? spot.terminal.id : null,
        ],
        [for (final terminal in conductor.shellTerminals) terminal.id],
      );
      expect(conductor.shellTerminalNames.values, [
        'Run busy',
        'Run typed',
        'Run other',
        'Run page',
      ]);
    });
  });

  test('a terminal of its own is taken again once free; while the last run '
      'goes, stopped by Ctrl-Z too, another is opened', () {
    run((async) {
      RoutineTerminalOrder own(int count) =>
          order(count: count, place: RoutinePlace.terminal);
      expect(start(async, own(1)), isNull);
      final first = conductor.shellTerminals.single;
      final pty = live(async, first.shell);
      expect(pty.written.last, typed(1));

      // Its shell at the prompt and nothing running: the run was stopped by
      // Ctrl-Z, and its end is not said.
      conductor.followRoutines([summary()]);
      expect(start(async, own(2)), isNull);
      expect(conductor.shellTerminals, hasLength(2));

      conductor.followRoutines([summary(last: 2)]);
      final before = pty.written.length;
      expect(start(async, own(3)), isNull);
      expect(conductor.shellTerminals, hasLength(2));
      expect(pty.written.sublist(before), [typed(3)]);
      expect((shown.last as TerminalSpot).terminal, same(first));
    });
  });

  test('one key of two projects is two routines', () {
    run((async) {
      expect(start(async, order(place: RoutinePlace.terminal)), isNull);
      live(async, conductor.shellTerminals.single.shell);
      conductor.followRoutines([summary(last: 1)]);
      expect(
        start(
          async,
          order(place: RoutinePlace.terminal, project: '/Users/owner/b'),
        ),
        isNull,
      );
      expect(
        [for (final terminal in conductor.shellTerminals) terminal.startsIn],
        [_project, '/Users/owner/b'],
      );
    });
  });

  test("a session's run goes out of sight, into a shell started for it, never "
      'under the Conversation', () {
    run((async) {
      console = conversation(async);
      final pty = live(async, conductor.bottomOf(console!));
      final before = pty.written.length;
      expect(start(async, order(by: RoutineTrigger.trigger)), isNull);
      expect(shown, isEmpty);
      expect(pty.written, hasLength(before));

      final own = conductor.shellTerminals.single;
      async.flushMicrotasks();
      expect(own.shell.state, isA<BottomLive>());
      world.ptys.last.say(_prompt);
      async.flushMicrotasks();
      expect(world.ptys.last.written.last, typed(1));
    });
  });

  test("the terminal of the window's last run is woken for its routine", () {
    run((async) {
      conductor.restoreTerminals([
        (
          id: 't0000000a',
          folder: '/Users/owner/elsewhere',
          routine: (project: _project, key: 'watch'),
        ),
      ]);
      expect(
        conductor.shellTerminalNames['t0000000a'],
        isNot('Run watch'),
        reason: 'no snapshot has named it yet',
      );
      conductor.followRoutines([summary()]);
      final plain = conductor.openTerminal('/Users/owner/elsewhere');
      expect(conductor.shellTerminalNames, {
        't0000000a': 'Run watch',
        // The first that goes by the folder.
        plain.id: '~/elsewhere',
      });
      conductor.closeTerminal(plain.id);

      expect(start(async, order(by: RoutineTrigger.trigger)), isNull);
      final terminal = conductor.shellTerminals.single;
      expect(terminal.id, 't0000000a');
      expect(terminal.shell.state, isA<BottomLive>());
      world.ptys.last.say(_prompt);
      async.flushMicrotasks();
      expect(world.ptys.last.written.last, typed(1));
    });
  });

  test('a folder that is no more is refused, and nothing opens', () {
    run((async) {
      missing.add(_project);
      expect(start(async, order()), 'no_folder');
      expect(conductor.shellTerminals, isEmpty);
      expect(terminals.showing(_project, 'watch'), isNull);
    });
  });

  test('a run that did not begin takes back its line, and its terminal is '
      'free', () {
    run((async) {
      expect(start(async, order(place: RoutinePlace.terminal)), isNull);
      terminals
        ..end(
          const RoutineTerminalEndOrder(
            project: _project,
            routine: 'watch',
            run: 'watch-9',
          ),
        )
        ..end(
          const RoutineTerminalEndOrder(
            project: _project,
            routine: 'watch',
            run: 'watch-1',
          ),
        );
      final pty = live(async, conductor.shellTerminals.single.shell);
      expect(pty.written, isNot(contains(typed(1))));

      expect(start(async, order(count: 2)), isNull);
      expect(conductor.shellTerminals, hasLength(1));
      expect(pty.written.last, typed(2));
    });
  });

  test('the terminal of a run is shown from its row till the helper says the '
      'end, or till it is closed', () {
    run((async) {
      var told = 0;
      terminals.addListener(() => told++);
      expect(terminals.showing(_project, 'watch'), isNull);
      expect(start(async, order(place: RoutinePlace.terminal)), isNull);
      expect(told, 1);
      shown.clear();
      terminals.showing(_project, 'watch')!();
      expect(shown.single, isA<TerminalSpot>());
      expect(terminals.showing('/Users/owner/b', 'watch'), isNull);

      // An end of a run before it says nothing of this one.
      conductor.followRoutines([summary(last: 0)]);
      expect(terminals.showing(_project, 'watch'), isNotNull);
      conductor.followRoutines([summary(last: 1)]);
      expect(terminals.showing(_project, 'watch'), isNull);
      expect(told, 2);

      expect(
        start(async, order(count: 2, place: RoutinePlace.terminal)),
        isNull,
      );
      conductor.closeTerminal(conductor.shellTerminals.single.id);
      expect(terminals.showing(_project, 'watch'), isNull);
    });
  });

  test('a routine not said yet is not one closed', () {
    run((async) {
      expect(start(async, order(place: RoutinePlace.terminal)), isNull);
      conductor.followRoutines(const []);
      expect(terminals.showing(_project, 'watch'), isNotNull);
      conductor
        ..followRoutines([summary()])
        ..followRoutines(const []);
      expect(terminals.showing(_project, 'watch'), isNull);
    });
  });

  test('a run holds its Conversation and is named by its title, at the '
      'prompt after Ctrl-Z too', () {
    run((async) {
      console = conversation(async);
      live(async, conductor.bottomOf(console!));
      expect(start(async, order()), isNull);
      final session = console!;

      List<String>? named;
      unawaited(
        conductor.busyBottoms().then((busy) => named = busy.single.programs),
      );
      async.flushMicrotasks();
      expect(named, ['Run watch']);

      // The viewer leaves: the console stays for its terminal.
      conductor.hide();
      world.ptys.first.leave();
      async.elapse(const Duration(seconds: 1));
      expect(conductor.existingBottomOf(session), isNotNull);

      conductor.followRoutines([summary(last: 1)]);
      List<Object?>? after;
      unawaited(conductor.busyBottoms().then((busy) => after = busy));
      async.flushMicrotasks();
      expect(after, isEmpty);
    });
  });

  test(
    "a run in codex's bottom terminal keeps it till its end, codex gone",
    () {
      run((async) {
        final terminal = codex = conductor.openTerminal(_project);
        live(async, conductor.terminalBottomOf(terminal));
        conductor.codexIn({terminal});
        expect(start(async, order()), isNull);

        conductor.codexIn({});
        async.elapse(const Duration(seconds: 3));
        expect(conductor.existingTerminalBottomOf(terminal), isNotNull);

        conductor.followRoutines([summary(last: 1)]);
        expect(conductor.existingTerminalBottomOf(terminal), isNull);
      });
    },
  );

  group('the call', () {
    const call = <String, Object?>{
      'project': _project,
      'routine': 'watch',
      'title': 'Run watch',
      'run': 'watch-1',
      'place': 'bottom',
      'by': 'owner',
      'keeper': '/bin dir/saqlume-run',
      'address': 'abc123/watch/watch-1',
    };

    test('is read whole', () {
      final order = RoutineTerminalOrder.fromCall(
        (jsonDecode(jsonEncode(call)) as Map).cast(),
      );
      expect(order.place, RoutinePlace.bottom);
      expect(order.by, RoutineTrigger.owner);
      expect(order.routine, 'watch');
      expect(order.address, 'abc123/watch/watch-1');
    });

    for (final (what, value) in [
      ('place', 'background'),
      ('keeper', 'saqlume-run'),
      ('keeper', '/bin/saqlume-run\nrm'),
      ('address', 'abc; rm -rf ~'),
      ('address', r'a/$(id)/b'),
      ('address', '--help'),
      ('run', ''),
    ]) {
      test('with $what «$value» types nothing', () {
        expect(
          () => RoutineTerminalOrder.fromCall({...call, what: value}),
          throwsFormatException,
        );
      });
    }
  });
}
