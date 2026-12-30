import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/bottom_terminal.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/console_pty.dart';
import 'package:saqlume/console/project_history.dart';
import 'package:saqlume/console/routine_line.dart';
import 'package:saqlume/console/saqlume_run_bin.dart';
import 'package:saqlume/console/shell_place.dart';

import '../support/fake_console_pty.dart';
import '../support/linux_helper_elsewhere.dart';

void main() {
  late FakeConsoleWorld world;
  late Directory project;

  setUp(() {
    world = FakeConsoleWorld();
    project = Directory.systemTemp.createTempSync('bottom_terminal_test');
  });

  tearDown(() {
    world.cleanUp();
    project.deleteSync(recursive: true);
  });

  BottomTerminal bottom() =>
      BottomTerminal(job: 'aaaaaaaa', runtime: world.runtime());

  /// [terminal] started in the project at 100×20, and its shell's pty.
  FakeConsolePty started(FakeAsync async, BottomTerminal terminal) {
    unawaited(terminal.start(folder: project.path, columns: 100, rows: 20));
    async.flushMicrotasks();
    expect(terminal.state, isA<BottomLive>());
    return world.ptys.last;
  }

  test('the shell starts in the folder with the place\'s variable', () {
    fakeAsync((async) {
      final terminal = bottom();

      started(async, terminal);

      final spawn = world.spawns.single;
      expect(spawn.executable, '/bin/zsh');
      expect(spawn.arguments, ['-l']);
      expect(spawn.workingDirectory, project.path);
      expect(
        spawn.environment['ZDOTDIR'],
        '${world.shellRoot}/shells/${shellFolderKey(project.path)}',
      );
      expect((spawn.columns, spawn.rows), (100, 20));
      expect(terminal.folder, project.path);
      expect(world.journal, ['bottom aaaaaaaa: opened']);
      terminal.dispose();
    });
  });

  test('a shell that cannot start says so and can be started again', () {
    fakeAsync((async) {
      final terminal = bottom();
      world.spawnThrows = true;

      unawaited(terminal.start(folder: project.path, columns: 100, rows: 20));
      async.flushMicrotasks();

      expect(terminal.state, isA<BottomFailed>());
      expect(world.journal, ['bottom aaaaaaaa: failed: forkpty failed']);

      world.spawnThrows = false;
      started(async, terminal);
      expect(world.spawns, hasLength(2));
      terminal.dispose();
    });
  });

  test('exit closes it and the next start is a new shell', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);

      pty.leave();
      async.flushMicrotasks();

      expect(terminal.state, isA<BottomIdle>());
      expect(world.journal.last, 'bottom aaaaaaaa: exited');

      final next = started(async, terminal);
      expect(world.spawns, hasLength(2));
      expect(next, isNot(same(pty)));
      terminal.dispose();
    });
  });

  /// Decision of task 149, §3: the helper lays its `saqlume-run` out as it
  /// starts, and that may come after the window.
  test("the next shell is told the helper's saqlume-run once it is there", () {
    final home = Directory.systemTemp.createTempSync('saqlume-run-bin');
    addTearDown(() => home.deleteSync(recursive: true));
    fakeAsync((async) {
      world.home = home.path;
      final runtime = world.runtime();
      final first = BottomTerminal(job: 'aaaaaaaa', runtime: runtime);
      final second = BottomTerminal(job: 'bbbbbbbb', runtime: runtime);

      started(async, first);
      final bin = File(saqlumeRunBinPath(home.path))
        ..createSync(recursive: true)
        ..writeAsStringSync('#!/bin/sh\n');
      Process.runSync('/bin/chmod', ['755', bin.path]);
      started(async, second);

      expect(world.spawns.first.environment['SAQLUME_RUN_BIN'], isNull);
      expect(world.spawns.last.environment['SAQLUME_RUN_BIN'], bin.path);
      first.dispose();
      second.dispose();
    });
  });

  /// Task 456: a terminal the window brings back at its start comes before
  /// the first word of where the helper is installed.
  test("a shell waits to be told the installed helper's saqlume-run", () {
    final home = Directory.systemTemp.createTempSync('saqlume-run-bin');
    addTearDown(() => home.deleteSync(recursive: true));
    fakeAsync((async) {
      final helper = LinuxHelperElsewhere(home.path);
      world.home = home.path;
      final runtime = world.runtime();
      final kept = BottomTerminal(job: 'aaaaaaaa', runtime: runtime);
      final closed = BottomTerminal(job: 'bbbbbbbb', runtime: runtime);
      unawaited(helper.host.helperStatus());
      for (final each in [kept, closed]) {
        unawaited(each.start(folder: project.path, columns: 100, rows: 20));
      }
      async.flushMicrotasks();
      expect(world.spawns, isEmpty);

      closed.dispose();
      helper.answer();
      async.flushMicrotasks();
      expect(world.spawns.single.environment['SAQLUME_RUN_BIN'], helper.runBin);
      expect(kept.state, isA<BottomLive>());
      kept.dispose();
    });
  });

  // Task 624: a launch of codex waits for its settings, and there is no line
  // to type into meanwhile.
  test('a shell told to start after something starts then, as wide as the '
      'terminal is by then', () {
    fakeAsync((async) {
      final before = Completer<void>();
      final terminal = bottom()
        ..startsAfter = before.future
        ..runAtPrompt('codex');
      unawaited(terminal.start(folder: project.path, columns: 100, rows: 20));
      async.flushMicrotasks();
      expect(world.spawns, isEmpty);
      expect(terminal.state, isA<BottomStarting>());
      expect(terminal.terminal.viewWidth, 100);

      terminal.terminal.resize(70, 15);
      before.complete();
      async.flushMicrotasks();

      final spawn = world.spawns.single;
      expect((spawn.columns, spawn.rows), (70, 15));
      expect(terminal.terminal.viewWidth, 70);
      world.ptys.single.say('\x1b]133;A\x07% \x1b]133;B\x07');
      async.flushMicrotasks();
      expect(world.ptys.single.written.last, '\x05\x15codex\r');
      terminal.dispose();
    });
  });

  test('a shell starts though the helper\'s service never answers', () {
    final home = Directory.systemTemp.createTempSync('saqlume-run-bin');
    addTearDown(() => home.deleteSync(recursive: true));
    fakeAsync((async) {
      LinuxHelperElsewhere(home.path);
      world.home = home.path;
      final terminal = bottom();
      unawaited(terminal.start(folder: project.path, columns: 100, rows: 20));
      async.elapse(const Duration(seconds: 3));
      expect(terminal.state, isA<BottomLive>());
      expect(world.spawns.single.environment['SAQLUME_RUN_BIN'], isNull);
      terminal.dispose();
    });
  });

  test('starting a live shell again starts nothing', () {
    fakeAsync((async) {
      final terminal = bottom();
      started(async, terminal);

      unawaited(terminal.start(folder: project.path, columns: 100, rows: 20));
      async.flushMicrotasks();

      expect(world.spawns, hasLength(1));
      terminal.dispose();
    });
  });

  test('busy is read every two seconds while it lives', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      world.children[pty.pid] = ['flutter'];

      expect(terminal.isBusy, isFalse);
      async.elapse(const Duration(seconds: 2));

      expect(terminal.busy, ['flutter']);
      expect(terminal.isBusy, isTrue);

      pty.leave();
      async.flushMicrotasks();
      final asked = world.askedChildren.length;
      async.elapse(const Duration(seconds: 10));

      expect(world.askedChildren, hasLength(asked));
      expect(terminal.busy, isEmpty);
      terminal.dispose();
    });
  });

  // What a codex window's row names, for the window to know it is its own:
  // `docs/records/2026-10-22-own-codex-session-design.md`.
  test('the terminal is asked with the poll until the host names it', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      final tty = world.ttys.remove(pty.pid);

      expect(terminal.tty, isNull);
      async.elapse(const Duration(seconds: 2));
      expect(terminal.tty, isNull, reason: 'the host has no name yet');

      var told = 0;
      terminal.addListener(() => told++);
      world.ttys[pty.pid] = tty!;
      async.elapse(const Duration(seconds: 2));
      expect(terminal.tty, tty);
      expect(told, 1);

      final asked = world.askedTerminals.length;
      async.elapse(const Duration(seconds: 4));
      expect(world.askedTerminals, hasLength(asked), reason: 'named once');

      pty.leave();
      async.flushMicrotasks();
      expect(terminal.tty, isNull);
      terminal.dispose();
    });
  });

  test('busy read now asks the host at once', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      world.children[pty.pid] = ['npm'];

      List<String>? busy;
      unawaited(terminal.readBusy().then((names) => busy = names));
      async.flushMicrotasks();

      expect(busy, ['npm']);
      expect(terminal.busy, ['npm']);
      terminal.dispose();
    });
  });

  test('a shell that is not live is busy with nothing and asks nobody', () {
    fakeAsync((async) {
      final terminal = bottom();

      List<String>? busy;
      unawaited(terminal.readBusy().then((names) => busy = names));
      async.flushMicrotasks();

      expect(busy, isEmpty);
      expect(world.askedChildren, isEmpty);
      terminal.dispose();
    });
  });

  test('release hangs up, then kills', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);

      unawaited(terminal.release());
      async.elapse(const Duration(seconds: 1));

      expect(pty.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
      expect(world.journal.last, 'bottom aaaaaaaa: released by kill');
      terminal.dispose();
    });
  });

  test('a hang-up ends the shell, and the next start is a new one', () {
    fakeAsync((async) {
      world.leavesOnSignal = {ConsoleSignal.kill};
      final terminal = bottom();
      final pty = started(async, terminal);

      unawaited(terminal.hangUp());
      async.elapse(const Duration(seconds: 1));

      expect(pty.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
      expect(terminal.state, isA<BottomIdle>());
      expect(world.journal, contains('bottom aaaaaaaa: hung up'));
      started(async, terminal);
      expect(world.spawns, hasLength(2));
      terminal.dispose();
    });
  });

  test('a shell that leaves on the hang-up is not killed', () {
    fakeAsync((async) {
      world.leavesOnSignal = {ConsoleSignal.hangUp};
      final terminal = bottom();
      final pty = started(async, terminal);

      unawaited(terminal.release());
      async.elapse(const Duration(seconds: 2));

      expect(pty.signals, [ConsoleSignal.hangUp]);
      expect(world.journal.last, 'bottom aaaaaaaa: released by hang-up');
      terminal.dispose();
    });
  });

  test('at quit release only hangs up', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);

      var done = false;
      unawaited(terminal.release(quitting: true).then((_) => done = true));
      async.flushMicrotasks();

      expect(done, isTrue);
      async.elapse(const Duration(seconds: 2));
      expect(pty.signals, [ConsoleSignal.hangUp]);
      terminal.dispose();
    });
  });

  test('a shell let go while it starts is hung up once it is there', () {
    fakeAsync((async) {
      world.spawnTakes = const Duration(milliseconds: 300);
      final terminal = bottom();

      unawaited(terminal.start(folder: project.path, columns: 100, rows: 20));
      async.flushMicrotasks();
      unawaited(terminal.release());
      async.elapse(const Duration(milliseconds: 300));

      expect(world.ptys.single.signals, [ConsoleSignal.hangUp]);
      expect(terminal.state, isNot(isA<BottomLive>()));
      async.elapse(const Duration(seconds: 2));
      terminal.dispose();
    });
  });

  test('a shell that is gone is not signalled', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      pty.leave();
      async.flushMicrotasks();

      unawaited(terminal.release());
      async.elapse(const Duration(seconds: 2));

      expect(pty.signals, isEmpty);
      terminal.dispose();
    });
  });

  test('the terminal keeps ten thousand lines', () {
    final terminal = bottom();
    expect(terminal.terminal.maxLines, 10000);
    terminal.dispose();
  });

  String report(String token, String command) =>
      '\x1b]$historyOsc;$token;${base64.encode(utf8.encode(command))}\x07';

  String tokenOf(ConsoleSpawn spawn) => spawn.environment['SAQLUME_TOKEN']!;

  test('a report with the token is recorded', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      pty.say(report(tokenOf(world.spawns.single), 'git status'));
      async.flushMicrotasks();

      expect(
        terminal.history.read(project.path).map((entry) => entry.command),
        ['git status'],
      );
      expect(world.journal, ['bottom aaaaaaaa: opened']);
      terminal.dispose();
    });
  });

  test('a command the book cannot keep is said in the journal, without '
      'its words', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      File('${terminal.history.root}/history')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('not a folder');

      pty.say(report(tokenOf(world.spawns.single), 'echo secret'));
      async.flushMicrotasks();

      expect(world.journal, hasLength(2));
      expect(
        world.journal.last,
        startsWith('bottom aaaaaaaa: a command was not kept in the history: '),
      );
      expect(world.journal.last, isNot(contains('secret')));
      expect(terminal.state, isA<BottomLive>());
      terminal.dispose();
    });
  });

  String reportIn(String token, String command, String folder) =>
      '\x1b]$historyOsc;$token;${base64.encode(utf8.encode(command))};'
      '${base64.encode(utf8.encode(folder))}\x07';

  /// `cd my` typed in development came into my's book: the host's folder is
  /// polled, and the report was read after the shell had moved. The owner's
  /// word of 2026-10-22: «почему это не попало в историю development?»
  test('a terminal that follows its folder records where the command was '
      'given', () {
    fakeAsync((async) {
      final there = Directory('${project.path}/my')..createSync();
      final terminal = BottomTerminal(
        job: 'aaaaaaaa',
        runtime: world.runtime(),
        followsFolder: true,
      );
      final pty = started(async, terminal);
      pty.say(reportIn(tokenOf(world.spawns.single), 'ls', there.path));
      async.flushMicrotasks();

      expect(terminal.history.read(there.path).map((entry) => entry.command), [
        'ls',
      ]);
      terminal.dispose();
    });
  });

  test(
    "the bottom terminal keeps its job's folder whatever the shell says",
    () {
      fakeAsync((async) {
        final terminal = bottom();
        final pty = started(async, terminal);
        pty.say(reportIn(tokenOf(world.spawns.single), 'ls /', '/'));
        async.flushMicrotasks();

        expect(
          terminal.history.read(project.path).map((entry) => entry.command),
          ['ls /'],
        );
        terminal.dispose();
      });
    },
  );

  /// The owner's word of 2026-10-22: «команды `cd ..`, `cd ../..`, т.е. всё
  /// то, что уводит из папки можно не сохранять в историю. но команды:
  /// `cd .. && cmd` можно сохранять».
  test('a cd that leaves the folder stays out of the book', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      final token = tokenOf(world.spawns.single);
      for (final command in [
        'cd ..',
        'cd ../..',
        'cd',
        'cd -',
        'cd /',
        'cd .. && ls',
        'cd lib',
      ]) {
        pty.say(report(token, command));
      }
      async.flushMicrotasks();

      expect(
        terminal.history.read(project.path).map((entry) => entry.command),
        ['cd .. && ls', 'cd lib'],
      );
      terminal.dispose();
    });
  });

  /// The owner's word of 2026-10-22: «и тогда можно будет сохранять её
  /// в двух местах».
  test('a cd goes into the book of where it leads too', () {
    fakeAsync((async) {
      final name = 'other-${project.path.split('/').last}';
      final other = Directory('${project.parent.path}/$name')..createSync();
      addTearDown(() => other.deleteSync(recursive: true));
      final terminal = bottom();
      final pty = started(async, terminal);
      final token = tokenOf(world.spawns.single);
      final away = '../$name';
      for (final command in [
        'cd $away',
        'cd $away && make',
        'cd ../nowhere-at-all && make',
        'ls',
      ]) {
        pty.say(report(token, command));
      }
      async.flushMicrotasks();

      expect(
        terminal.history.read(project.path).map((entry) => entry.command),
        ['cd $away && make', 'cd ../nowhere-at-all && make', 'ls'],
      );
      final there = terminal.history.read(other.path);
      expect(there.map((entry) => entry.command), [
        'cd $away',
        'cd $away && make',
      ]);
      expect(there.map((entry) => entry.given), [project.path, project.path]);
      expect(
        historyFrom(
          there,
          other.path,
          home: '/Users/owner',
        ).map((entry) => entry.command),
        ['make'],
      );
      terminal.dispose();
    });
  });

  test('a report with another token is not', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      pty
        ..say(report('ffeeddccbbaa99887766554433221100', 'rm -rf ~'))
        ..say('\x1b]$historyOsc;${base64.encode(utf8.encode('ls'))}\x07');
      async.flushMicrotasks();

      expect(terminal.history.read(project.path), isEmpty);
      terminal.dispose();
    });
  });

  test('every start signs with a token of its own', () {
    fakeAsync((async) {
      final terminal = bottom();
      final first = started(async, terminal);
      first.leave();
      async.flushMicrotasks();
      started(async, terminal);

      final [one, two] = world.spawns;
      expect(tokenOf(one), hasLength(32));
      expect(tokenOf(one), isNot(tokenOf(two)));
      terminal.dispose();
    });
  });

  group('the hint', () {
    const hint = 'No history here · ⌘↑';
    const kept = '↑ here · ⌘↑';
    const none = '⌥⌘R';

    void hinted(FakeAsync async, BottomTerminal terminal) {
      unawaited(
        terminal.start(
          folder: project.path,
          columns: 100,
          rows: 20,
          hints: (none: none, empty: hint, kept: kept),
        ),
      );
      async.flushMicrotasks();
    }

    void ownHistory() => File('${world.shellRoot}/jobs/aaaaaaaa/.zsh_history')
      ..createSync(recursive: true)
      ..writeAsStringSync(': 1760000000:0;ls\n');

    String firstLine(BottomTerminal terminal) =>
        terminal.terminal.buffer.lines[0].getText().trimRight();

    test('stands on the first line, the shell under it, when the project has '
        'a book and the job no history of its own', () {
      fakeAsync((async) {
        final terminal = bottom();
        terminal.history.record(project.path, 'git status');

        hinted(async, terminal);

        expect(firstLine(terminal), hint);
        expect(terminal.terminal.buffer.cursorY, 1);
        expect(terminal.terminal.buffer.cursorX, 0);
        terminal.dispose();
      });
    });

    test('names only the Finder while the project has no book', () {
      fakeAsync((async) {
        final terminal = bottom();

        hinted(async, terminal);

        expect(firstLine(terminal), none);
        terminal.dispose();
      });
    });

    test('names both histories once the job has one of its own', () {
      fakeAsync((async) {
        final terminal = bottom();
        terminal.history.record(project.path, 'git status');
        ownHistory();

        hinted(async, terminal);

        expect(firstLine(terminal), kept);
        expect(terminal.terminal.buffer.cursorY, 1);
        terminal.dispose();
      });
    });

    test('names only the Finder while the project has no book, history of '
        'its own or not', () {
      fakeAsync((async) {
        final terminal = bottom();
        ownHistory();

        hinted(async, terminal);

        expect(firstLine(terminal), none);
        terminal.dispose();
      });
    });

    test('names only the Finder for another shell, which keeps no book', () {
      fakeAsync((async) {
        world.shell = '/bin/tcsh';
        final terminal = bottom();
        terminal.history.record(project.path, 'git status');

        hinted(async, terminal);

        expect(firstLine(terminal), none);
        terminal.dispose();
      });
    });

    test('is written again on the new screen of the next shell', () {
      fakeAsync((async) {
        final terminal = bottom();
        terminal.history.record(project.path, 'git status');
        hinted(async, terminal);
        world.ptys.last
          ..say('% exit\r\n')
          ..leave();
        async.flushMicrotasks();

        hinted(async, terminal);

        expect(firstLine(terminal), hint);
        expect(terminal.terminal.buffer.cursorY, 1);
        terminal.dispose();
      });
    });
  });

  const prompt = '\x1b]133;A\x07% \x1b]133;B\x07';

  test(
    'replacing the input sends Ctrl-E, Ctrl-U and the command, no Return',
    () {
      fakeAsync((async) {
        final terminal = bottom();
        final pty = started(async, terminal);
        pty.say('${prompt}git st');
        async.flushMicrotasks();
        expect(terminal.input, 'git st');

        terminal.replaceInput('git status');

        expect(pty.written.last, '\x05\x15git status');
        terminal.dispose();
      });
    },
  );

  /// The row of a codex conversation no window shows opens a terminal with
  /// `codex resume`: the command waits for the shell's first prompt.
  group('a command to run at the prompt', () {
    test('waits for the first prompt and goes once, with a Return', () {
      fakeAsync((async) {
        final terminal = bottom()..runAtPrompt('codex resume x');
        final pty = started(async, terminal);
        expect(pty.written, isNot(contains('\x05\x15codex resume x\r')));

        pty.say(prompt);
        async.flushMicrotasks();
        expect(pty.written.last, '\x05\x15codex resume x\r');

        final before = pty.written.length;
        pty.say('\r\n\x1b]133;C\x07\x1b]133;D;0\x07$prompt');
        async.flushMicrotasks();
        expect(pty.written, hasLength(before));
        terminal.dispose();
      });
    });

    test('goes at once when the shell waits at its prompt', () {
      fakeAsync((async) {
        final terminal = bottom();
        final pty = started(async, terminal);
        pty.say(prompt);
        async.flushMicrotasks();

        terminal.runAtPrompt('codex resume x');

        expect(pty.written.last, '\x05\x15codex resume x\r');
        terminal.dispose();
      });
    });
  });

  String line(String token, String text) => '\x1b]$inputOsc;$token;$text\x07';

  test('the line the shell reports is the input, not the screen after the '
      'prompt', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      final token = tokenOf(world.spawns.single);
      // zsh reports before it redraws; the right prompt and a suggestion
      // stand after the line, in the cells the prompt's end marked.
      pty.say('${line(token, '')}$prompt\x1b[20CRIGHT\r\x1b[2C');
      async.flushMicrotasks();
      expect(terminal.input, '');

      pty.say('${line(token, 'git;st')}git;st\x1b[90matus\x1b[0m\x1b[4D');
      async.flushMicrotasks();
      expect(terminal.input, 'git;st');
      terminal.dispose();
    });
  });

  test('a line with another token is not the input', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      pty.say('${line('ffeeddccbbaa99887766554433221100', 'rm')}${prompt}ls');
      async.flushMicrotasks();

      expect(terminal.input, 'ls');
      terminal.dispose();
    });
  });

  /// The key fish's stub reports its line on: Control-Option-Shift-F12.
  const askLine = '\x1b[24;8~';

  test('fish is asked for its line while the input is followed, after '
      'every key', () {
    fakeAsync((async) {
      world.shell = '/opt/homebrew/bin/fish';
      final terminal = bottom();
      final pty = started(async, terminal);
      final token = tokenOf(world.spawns.single);
      // fish's suggestion stands after the line, and fish reports nothing.
      pty.say('${prompt}ech\x1b[90mo saqlume-one\x1b[0m\x1b[13D');
      async.flushMicrotasks();
      expect(terminal.input, 'echo saqlume-one');

      terminal.followInput(true);
      expect(pty.written.last, askLine);
      pty.say(line(token, 'ech'));
      async.flushMicrotasks();
      expect(terminal.input, 'ech');

      terminal.terminal.textInput('o');
      expect(pty.written.sublist(pty.written.length - 2), ['o', askLine]);

      terminal.followInput(false);
      expect(terminal.input, 'echo saqlume-one');
      final before = pty.written.length;
      terminal.terminal.textInput('x');
      expect(pty.written.sublist(before), ['x']);
      terminal.dispose();
    });
  });

  test('a key that runs the line is not followed by the question', () {
    fakeAsync((async) {
      world.shell = '/opt/homebrew/bin/fish';
      final terminal = bottom();
      final pty = started(async, terminal);
      pty.say('${prompt}cat');
      async.flushMicrotasks();
      terminal.followInput(true);

      final before = pty.written.length;
      terminal.terminal.textInput('\n');
      // The question would be the command's to read.
      expect(pty.written.sublist(before), ['\n']);
      terminal.dispose();
    });
  });

  test('zsh, which reports its line itself, is never asked', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      pty.say('${prompt}ech');
      async.flushMicrotasks();

      final before = pty.written.length;
      terminal
        ..followInput(true)
        ..terminal.textInput('o');
      expect(pty.written.sublist(before), ['o']);
      terminal.dispose();
    });
  });

  test('a reported line is no input while a command runs', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      final token = tokenOf(world.spawns.single);
      pty.say('$prompt${line(token, 'make')}make\r\n\x1b]133;C\x07');
      async.flushMicrotasks();

      expect(terminal.input, isNull);
      terminal.dispose();
    });
  });

  /// The owner's word of 2026-10-22 on Command-Up after `cd my`: «почему
  /// везде добавлено и выделено cd my?» zsh says the line when it redraws
  /// it, and the prompt after a command had said nothing yet.
  test('the line that ran is not the input at the next prompt', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      final token = tokenOf(world.spawns.single);
      pty
        ..say('$prompt${line(token, 'cd my')}cd my\r\n\x1b]133;C\x07')
        ..say('\x1b]133;D;0\x07$prompt');
      async.flushMicrotasks();

      expect(terminal.input, '');
      terminal.dispose();
    });
  });

  String folderAt(String token, String folder) =>
      '\x1b]$folderOsc;$token;${base64.encode(utf8.encode(folder))}\x07';

  // Task 522: a routine's command goes only where nothing is typed or runs.
  group('a terminal free for a command', () {
    bool? free(FakeAsync async, BottomTerminal terminal) {
      bool? said;
      unawaited(terminal.isFree().then((free) => said = free));
      async.flushMicrotasks();
      return said;
    }

    test('is one not started, not one starting nor one with a command to '
        'come', () {
      fakeAsync((async) {
        final terminal = bottom();
        expect(free(async, terminal), isTrue);
        terminal.runAtPrompt('make');
        expect(free(async, terminal), isFalse);
        terminal.takeBack('another');
        expect(free(async, terminal), isFalse);
        terminal.takeBack('make');
        expect(free(async, terminal), isTrue);

        final pty = started(async, terminal);
        expect(free(async, terminal), isFalse, reason: 'no prompt yet');
        final before = pty.written.length;
        pty.say(prompt);
        async.flushMicrotasks();
        expect(pty.written, hasLength(before), reason: 'taken back');
        expect(free(async, terminal), isTrue);
        terminal.dispose();
      });
    });

    test('zsh with a right prompt is free till a line is typed, and again '
        'after Ctrl-C', () {
      fakeAsync((async) {
        final terminal = bottom();
        final pty = started(async, terminal);
        final token = tokenOf(world.spawns.single);
        final at =
            '${folderAt(token, project.path)}$prompt\x1b[20CRIGHT'
            '\r\x1b[2C';
        pty.say(at);
        async.flushMicrotasks();
        expect(free(async, terminal), isTrue);

        pty.say('${line(token, 'git')}git');
        async.flushMicrotasks();
        expect(free(async, terminal), isFalse);

        // Ctrl-C: a new prompt, and zsh says no line of it.
        pty.say('^C\r\n$at');
        async.flushMicrotasks();
        expect(free(async, terminal), isTrue);

        // The same prompt drawn again keeps the line.
        pty.say('${line(token, 'ls')}$prompt');
        async.flushMicrotasks();
        expect(free(async, terminal), isFalse);
        terminal.dispose();
      });
    });

    test('what runs is asked at once, not told by the last poll', () {
      fakeAsync((async) {
        final terminal = bottom();
        final pty = started(async, terminal);
        pty.say(prompt);
        world.children[pty.pid] = ['flutter'];
        async.elapse(const Duration(seconds: 2));
        expect(free(async, terminal), isFalse);

        world.children[pty.pid] = const [];
        expect(terminal.isBusy, isTrue);
        expect(free(async, terminal), isTrue);

        world.children[pty.pid] = ['vim'];
        expect(terminal.isBusy, isFalse);
        expect(free(async, terminal), isFalse);
        terminal.dispose();
      });
    });

    test('fish is asked for its line, and one that is silent is busy', () {
      fakeAsync((async) {
        world.shell = '/opt/homebrew/bin/fish';
        final terminal = bottom();
        final pty = started(async, terminal);
        final token = tokenOf(world.spawns.single);
        pty.say('$prompt\x1b[20CRIGHT\r\x1b[2C');
        async.flushMicrotasks();

        bool? said;
        Future<void> ask() => terminal.isFree().then((free) => said = free);
        unawaited(ask());
        async.flushMicrotasks();
        expect(pty.written.last, askLine);
        expect(said, isNull);
        pty.say(line(token, ''));
        async.flushMicrotasks();
        expect(said, isTrue);

        said = null;
        unawaited(ask());
        async.flushMicrotasks();
        pty.say(line(token, 'ls'));
        async.flushMicrotasks();
        expect(said, isFalse);

        said = null;
        unawaited(ask());
        async.elapse(const Duration(seconds: 1));
        expect(said, isFalse);
        terminal.dispose();
      });
    });

    test('bash is read from the screen; another shell, once started, never '
        'is', () {
      fakeAsync((async) {
        world.shell = '/bin/bash';
        final terminal = bottom();
        final pty = started(async, terminal);
        pty.say(prompt);
        async.flushMicrotasks();
        expect(free(async, terminal), isTrue);
        pty.say('ls');
        async.flushMicrotasks();
        expect(free(async, terminal), isFalse);
        // A command half given: nothing is typed on its second line.
        pty.say('\x1b[2D\x1b[Kfor i in 1\r\n> ');
        async.flushMicrotasks();
        expect(free(async, terminal), isFalse);
        terminal.dispose();

        world.shell = '/bin/tcsh';
        final other = bottom();
        expect(free(async, other), isTrue);
        started(async, other);
        expect(free(async, other), isFalse);
        other.dispose();
      });
    });
  });

  test('a waiting command goes though the prompt came while the poll still '
      'named a program of the startup files', () {
    fakeAsync((async) {
      final terminal = bottom()..runAtPrompt('make');
      final pty = started(async, terminal);
      world.children[pty.pid] = ['nvm'];
      async.elapse(const Duration(seconds: 2));
      expect(terminal.isBusy, isTrue);
      pty.say(prompt);
      async.flushMicrotasks();
      expect(pty.written, isNot(contains('\x05\x15make\r')));

      world.children[pty.pid] = const [];
      async.elapse(const Duration(seconds: 2));
      expect(pty.written.last, '\x05\x15make\r');
      terminal.dispose();
    });
  });

  test("a routine's line is kept out of the project's book", () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      final token = tokenOf(world.spawns.single);
      String ran(String command) =>
          '\x1b]$historyOsc;$token;${base64.encode(utf8.encode(command))};'
          '${base64.encode(utf8.encode(project.path))}\x07';
      pty
        ..say(
          ran(
            routineLine(
              keeper: '/Users/o/Application Support/Saqlume/bin/saqlume-run',
              language: 'ru',
              address: 'abc/watch/r1',
            ),
          ),
        )
        ..say(ran("'/opt/bin/saqlume-run' --label x -- make"));
      async.flushMicrotasks();

      expect([
        for (final entry in terminal.history.read(project.path)) '$entry',
      ], hasLength(1));
      terminal.dispose();
    });
  });

  /// The same word: Command-Up right after `cd my` opened development's
  /// book, as the host's poll had not named my yet.
  test('a terminal that follows its folder stands where its prompt says, '
      'before the host does', () {
    fakeAsync((async) {
      final there = Directory('${project.path}/my')..createSync();
      final terminal = BottomTerminal(
        job: 'aaaaaaaa',
        runtime: world.runtime(),
        followsFolder: true,
      );
      final pty = started(async, terminal);
      final token = tokenOf(world.spawns.single);
      pty.say('${folderAt(token, there.path)}$prompt');
      async.flushMicrotasks();
      expect(terminal.standsIn, there.path);

      pty.say(folderAt('ffeeddccbbaa99887766554433221100', '/'));
      async.flushMicrotasks();
      expect(terminal.standsIn, there.path, reason: 'not its token');
      terminal.dispose();
    });
  });

  test(
    "the bottom terminal's folder is its job's whatever the prompt says",
    () {
      fakeAsync((async) {
        final terminal = bottom();
        final pty = started(async, terminal);
        pty.say(folderAt(tokenOf(world.spawns.single), '/'));
        async.flushMicrotasks();

        expect(terminal.standsIn, project.path);
        terminal.dispose();
      });
    },
  );

  test('a multi-line command is pasted bracketed', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      pty.say('\x1b[?2004h$prompt');
      async.flushMicrotasks();

      expect(terminal.canReplaceWith('for f\ndo\ndone'), isTrue);
      terminal.replaceInput('for f\ndo\ndone');

      expect(pty.written.last, '\x05\x15\x1b[200~for f\ndo\ndone\x1b[201~');
      terminal.dispose();
    });
  });

  test('a multi-line command is not pasted at all without bracketed paste', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      pty.say(prompt);
      async.flushMicrotasks();
      final before = pty.written.length;

      expect(terminal.canReplaceWith('for f\ndo\ndone'), isFalse);
      expect(terminal.canReplaceWith('ls'), isTrue);
      terminal.replaceInput('for f\ndo\ndone');

      expect(pty.written, hasLength(before));
      terminal.dispose();
    });
  });

  test('not at the prompt while busy', () {
    fakeAsync((async) {
      final terminal = bottom();
      final pty = started(async, terminal);
      expect(terminal.atPrompt, isFalse);
      pty.say(prompt);
      async.flushMicrotasks();
      expect(terminal.atPrompt, isTrue);

      world.children[pty.pid] = ['vim'];
      async.elapse(const Duration(seconds: 2));
      expect(terminal.atPrompt, isFalse);

      world.children[pty.pid] = const [];
      async.elapse(const Duration(seconds: 2));
      pty.say('ls\r\n\x1b]133;C\x07');
      async.flushMicrotasks();
      expect(terminal.atPrompt, isFalse);
      terminal.dispose();
    });
  });

  /// What the card of a terminal's row says of its shell, by its marks: the
  /// owner's word of 2026-10-22, «делай».
  group('the card', () {
    late DateTime now;
    BottomTerminal timed() => BottomTerminal(
      job: 'aaaaaaaa',
      runtime: world.runtime(clock: () => now),
    );

    test('knows when the shell opened, when a command began and how the '
        'last one ended', () {
      fakeAsync((async) {
        now = DateTime(2026, 10, 22, 13);
        final terminal = timed();
        final pty = started(async, terminal);
        final token = tokenOf(world.spawns.single);
        expect(terminal.openedAt, DateTime(2026, 10, 22, 13));
        expect(terminal.commandSince, isNull);
        expect(terminal.lastCommand, isNull);

        now = DateTime(2026, 10, 22, 13, 5);
        pty.say('$prompt${line(token, 'make')}make\r\n\x1b]133;C\x07');
        async.flushMicrotasks();
        expect(terminal.commandSince, DateTime(2026, 10, 22, 13, 5));

        now = DateTime(2026, 10, 22, 13, 8);
        pty.say('\x1b]133;D;2\x07$prompt');
        async.flushMicrotasks();
        expect(terminal.commandSince, isNull);
        expect(terminal.lastCommand, (
          command: 'make',
          status: 2,
          endedAt: DateTime(2026, 10, 22, 13, 8),
        ));
        terminal.dispose();
      });
    });

    /// bash says what it ran at the next prompt, after the command's end.
    test('a command the shell names only after it ended is named', () {
      fakeAsync((async) {
        now = DateTime(2026, 10, 22, 13);
        final terminal = timed();
        final pty = started(async, terminal);
        final token = tokenOf(world.spawns.single);
        pty
          ..say('$prompt\r\n\x1b]133;C\x07')
          ..say('\x1b]133;D;0\x07$prompt')
          ..say(report(token, 'ls -la'));
        async.flushMicrotasks();

        expect(terminal.lastCommand?.command, 'ls -la');
        expect(terminal.lastCommand?.status, 0);
        terminal.dispose();
      });
    });
  });
}
