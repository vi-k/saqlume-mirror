import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pty2/flutter_pty2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/console_pty.dart';
import 'package:saqlume/console/console_session.dart';
import 'package:saqlume/console/held_sends.dart' show pressTurn;
import 'package:saqlume/console/owner_sends.dart';
import 'package:saqlume/console/sent_prompts.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:xterm2/xterm.dart' show MouseMode, TerminalKey;

import '../support/claude_screens.dart';
import '../support/fake_console_pty.dart';

final _start = DateTime.utc(2026, 10, 17, 9);

/// A console on [world] whose clock is the fake one.
ConsoleSession _console(
  FakeAsync async,
  FakeConsoleWorld world, {
  String job = 'aaaaaaaa',
}) => ConsoleSession(
  job: job,
  runtime: world.runtime(clock: () => _start.add(async.elapsed)),
);

const _request = LaunchRequest(
  folder: '/Users/owner/work/panel',
  storage: '/Users/owner/.claude-auth-1',
);

/// A console launching [request] on [world] whose clock is the fake one.
ConsoleSession _launch(
  FakeAsync async,
  FakeConsoleWorld world, {
  LaunchRequest request = _request,
}) => ConsoleSession.launch(
  launch: request,
  runtime: world.runtime(clock: () => _start.add(async.elapsed)),
);

/// [console] started at 97×31, as a centre with no view would start it, and
/// the pty of its viewer.
FakeConsolePty _started(
  FakeAsync async,
  FakeConsoleWorld world,
  ConsoleSession console,
) {
  unawaited(console.start(columns: 97, rows: 31));
  async.flushMicrotasks();
  expect(console.state, isA<ConsoleLive>());
  return world.ptys.last;
}

/// [_started], and its session up: Claude Code's input line stood.
FakeConsolePty _up(
  FakeAsync async,
  FakeConsoleWorld world,
  ConsoleSession console,
) {
  final pty = _started(async, world, console)..say(claudePrompt);
  async.flushMicrotasks();
  expect(console.awaitsPrompt, isFalse);
  return pty;
}

void main() {
  test('a console starts claude attach on its job and learns its terminal', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world);

      _started(async, world, console);

      final spawn = world.spawns.single;
      expect(spawn.executable, '/Users/owner/.local/bin/claude');
      expect(spawn.arguments, ['attach', 'aaaaaaaa']);
      expect(spawn.workingDirectory, '/Users/owner');
      expect(spawn.environment, world.runtime().environment);
      expect(console.tty, 'ttys010');
      expect(console.startedAt, _start);
      expect(world.journal, ['console aaaaaaaa: opened']);
      console.dispose();
    });
  });

  test('a console started with no view takes its size from the font and the '
      'centre', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world);

      final pty = _started(async, world, console);

      expect((world.spawns.single.columns, world.spawns.single.rows), (97, 31));
      expect(
        (console.terminal.viewWidth, console.terminal.viewHeight),
        (97, 31),
      );
      expect(pty.sizes, isEmpty, reason: 'started at its size, not resized');

      // The first layout of a view, as RenderTerminal sizes the terminal.
      console.terminal.resize(120, 40, 8, 16);

      expect(pty.sizes, [(columns: 120, rows: 40)]);
      console.dispose();
    });
  });

  test('a view laid out while the pty is being made sizes the viewer', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld()
        ..spawnTakes = const Duration(milliseconds: 200);
      final console = _console(async, world);
      unawaited(console.start(columns: 97, rows: 31));
      async.flushMicrotasks();

      console.terminal.resize(120, 40, 8, 16);
      async.elapse(const Duration(milliseconds: 200));

      expect((world.spawns.single.columns, world.spawns.single.rows), (97, 31));
      expect(world.ptys.single.sizes, [(columns: 120, rows: 40)]);
      console.dispose();
    });
  });

  test('the host is asked the terminal again while the viewer has none', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld()..ttys = {};
      final console = _console(async, world);
      _started(async, world, console);
      expect(world.askedTerminals, [4242]);

      async.elapse(const Duration(milliseconds: 100));
      expect(world.askedTerminals, [4242, 4242]);
      world.ttys = {4242: 'ttys010'};
      async.elapse(const Duration(milliseconds: 100));

      expect(console.tty, 'ttys010');
      async.elapse(const Duration(seconds: 1));
      expect(world.askedTerminals, [4242, 4242, 4242]);
      console.dispose();
    });
  });

  test('a viewer the host never names is asked about five times', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld()..ttys = {};
      final console = _console(async, world);
      _started(async, world, console);

      async.elapse(const Duration(seconds: 2));

      expect(world.askedTerminals, List.filled(5, 4242));
      expect(console.tty, isNull);
      expect(console.state, isA<ConsoleLive>());
      console.dispose();
    });
  });

  test('a console that cannot start says why and starts again on retry', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld(claude: null);
      final noClaude = _console(async, world);
      unawaited(noClaude.start(columns: 97, rows: 31));
      async.flushMicrotasks();

      expect(
        noClaude.state,
        isA<ConsoleFailed>().having(
          (s) => s.why,
          'why',
          ConsoleFailure.noClaude,
        ),
      );
      expect(world.spawns, isEmpty);
      expect(world.journal, [
        'console: no claude in ~/.local/bin or in /bin/zsh',
      ]);

      // «Ещё раз» is a new console on the job (ConsoleConductor.reconnect),
      // and a new console looks for claude anew.
      world
        ..claude = '/opt/homebrew/bin/claude'
        ..spawnThrows = true;
      final noPty = _console(async, world);
      unawaited(noPty.start(columns: 97, rows: 31));
      async.flushMicrotasks();

      expect(
        noPty.state,
        isA<ConsoleFailed>().having(
          (s) => s.why,
          'why',
          ConsoleFailure.didNotStart,
        ),
      );
      expect(world.journal.skip(1), [
        'console: /opt/homebrew/bin/claude attach aaaaaaaa did not start: '
            'forkpty failed',
        'console aaaaaaaa: failed',
      ]);

      world.spawnThrows = false;
      final again = _console(async, world);
      _started(async, world, again);

      expect(again.state, isA<ConsoleLive>());
      expect(world.spawns.map((spawn) => spawn.executable), [
        '/opt/homebrew/bin/claude',
        '/opt/homebrew/bin/claude',
      ]);
      expect(world.journal.last, 'console aaaaaaaa: opened');
      for (final console in [noClaude, noPty, again]) {
        console.dispose();
      }
    });
  });

  test('a spawn that threw is named by its native step, never by a value', () {
    expect(
      spawnFailure(
        const PtySpawnException(
          'Starting PTY session failed',
          nativeError: PtyNativeError(
            domain: PtyErrorDomain.posix,
            kind: PtyErrorKind.spawnFailed,
            code: 35,
            message: 'forkpty failed',
          ),
        ),
      ),
      'Starting PTY session failed: spawnFailed, errno 35, forkpty failed',
    );
    expect(
      spawnFailure(ArgumentError.value('TOKEN=secret', 'environment key')),
      'ArgumentError',
    );
  });

  test('a job of the wrong shape starts nothing and is not written down', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world, job: 'aaaaaaaa; rm -rf ~');

      unawaited(console.start(columns: 97, rows: 31));
      async.flushMicrotasks();

      expect(
        console.state,
        isA<ConsoleFailed>().having(
          (s) => s.why,
          'why',
          ConsoleFailure.didNotStart,
        ),
      );
      expect(world.spawns, isEmpty);
      expect(world.journal, [
        'console: no viewer for a job of the wrong shape',
      ]);
      console.dispose();
    });
  });

  group('typing into the session', () {
    const pasted = '\x1b[200~/rename ooo\x1b[201~';

    // Task 282: Claude Code takes a path for a picture only in a paste of
    // paths alone, and takes what follows in turn.
    test('pictures go as one paste of their paths before the words, the '
        'book told of them with marks', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        final pty = _up(async, world, console);

        console.type(
          'look at both',
          send: true,
          images: ['/p/a.png', '/p/my shot.png'],
        );
        expect(
          world.sent!.of(sentKeyOfJob('aaaaaaaa')).single.text,
          '[Image #…] [Image #…] look at both',
        );
        async.elapse(const Duration(milliseconds: 300));
        expect(pty.written, [
          '\x1b[200~/p/a.png /p/my\\ shot.png\x1b[201~',
          '\x1b[200~ look at both\x1b[201~',
        ]);
        async.elapse(const Duration(milliseconds: 600));
        expect(pty.written.last, '\r');

        // Pictures alone: their paste, and the Enter.
        pty.written.clear();
        console.type('', send: true, images: ['/p/a.png']);
        async.elapse(const Duration(seconds: 1));
        expect(pty.written, ['\x1b[200~/p/a.png\x1b[201~', '\r']);
        console.dispose();
      });
    });

    test('the text is pasted, with no Enter, once the viewer takes pastes '
        'and has gone quiet', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);

        console.type('/rename ooo');
        async.elapse(const Duration(seconds: 1));
        expect(pty.written, isEmpty);

        pty.say(claudePrompt);
        async.elapse(const Duration(milliseconds: 100));
        expect(pty.written, isEmpty);
        async.elapse(const Duration(milliseconds: 300));
        expect(pty.written, [pasted]);
        console.dispose();
      });
    });

    test('a text to send is pasted, and Enter follows once the viewer has '
        'drawn it and gone quiet', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        pty.say(claudePrompt);

        console.type('/rename ooo', send: true);
        async.elapse(const Duration(milliseconds: 300));
        expect(pty.written, [pasted]);

        // The prompt draws what was pasted: Enter waits for it to finish.
        for (var i = 0; i < 3; i++) {
          pty.say('drawing $i');
          async.elapse(const Duration(milliseconds: 200));
        }
        expect(pty.written, [pasted]);
        async.elapse(const Duration(milliseconds: 300));
        expect(pty.written, [pasted, '\r']);

        async.elapse(const Duration(seconds: 5));
        expect(pty.written, [pasted, '\r']);
        console.dispose();
      });
    });

    test('a viewer still drawing holds the text until it stops', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);

        console.type('/rename ooo');
        pty.say(claudePrompt);
        for (var i = 0; i < 4; i++) {
          async.elapse(const Duration(milliseconds: 200));
          pty.say('drawing $i');
        }
        expect(pty.written, isEmpty);
        async.elapse(const Duration(milliseconds: 400));
        expect(pty.written, [pasted]);
        console.dispose();
      });
    });

    test('a console that already takes pastes types after a quiet moment', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 5));

        console.type('/rename ooo');
        async.flushMicrotasks();
        expect(pty.written, isEmpty);
        async.elapse(const Duration(milliseconds: 300));
        expect(pty.written, [pasted]);
        async.elapse(const Duration(seconds: 5));
        expect(pty.written, [pasted], reason: 'once');
        console.dispose();
      });
    });

    /// The owner's word of 2026-11-06: «во время твоей работы я нажал на
    /// кнопку "В консоль сессии" для предыдущего промпта. ряд в ToDo стал
    /// зелёным, но задача в консоль не перенеслась». A working agent's
    /// spinner draws all the time; the prompt under it takes the text and
    /// keeps it for after the turn, as it keeps what the owner types.
    test('a prompt up for a while takes the text while its agent draws', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 2));

        // The spinner, ten frames a second, for longer than any patience.
        final spinner = Timer.periodic(
          const Duration(milliseconds: 100),
          (_) => pty.say('✻'),
        );
        console.type('/rename ooo', send: true);
        async.elapse(const Duration(milliseconds: 600));
        expect(pty.written, [pasted]);
        async.elapse(const Duration(milliseconds: 600));
        expect(pty.written, [pasted, '\r']);
        async.elapse(const Duration(seconds: 12));
        expect(pty.written, [pasted, '\r'], reason: 'once');
        spinner.cancel();
        console.dispose();
      });
    });

    /// Task 90 «из Беседы не выполнилась команда /rename»: the console
    /// came up while its agent worked, and its spinner never went quiet.
    /// The prompt settled only after the text was given, and nothing woke
    /// the text then: given up on after ten seconds.
    test('a prompt that settles while its agent draws takes the text then', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        pty.say(claudePrompt);
        final spinner = Timer.periodic(
          const Duration(milliseconds: 100),
          (_) => pty.say('✻'),
        );

        console.type('/rename ooo', send: true);
        async.elapse(const Duration(milliseconds: 900));
        expect(pty.written, isEmpty, reason: 'the prompt just up');
        async.elapse(const Duration(milliseconds: 800));
        expect(pty.written, [pasted]);
        async.elapse(const Duration(milliseconds: 600));
        expect(pty.written, [pasted, '\r']);
        async.elapse(const Duration(seconds: 12));
        expect(pty.written, [pasted, '\r'], reason: 'once');
        spinner.cancel();
        console.dispose();
      });
    });

    /// Task 90: a text pasted in a quiet moment just after the prompt came
    /// up, and the agent at work at once: its Enter waited for a quiet that
    /// never came, and the command stayed in the prompt unsent.
    test('the Enter of a text pasted as its agent starts to draw follows', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        pty.say(claudePrompt);

        console.type('/rename ooo', send: true);
        async.elapse(const Duration(milliseconds: 300));
        expect(pty.written, [pasted]);
        final spinner = Timer.periodic(
          const Duration(milliseconds: 100),
          (_) => pty.say('✻'),
        );
        async.elapse(const Duration(milliseconds: 600));
        expect(pty.written, [pasted], reason: 'the prompt not up a second');
        async.elapse(const Duration(milliseconds: 1400));
        expect(pty.written, [pasted, '\r']);
        async.elapse(const Duration(seconds: 12));
        expect(pty.written, [pasted, '\r'], reason: 'once');
        spinner.cancel();
        console.dispose();
      });
    });

    test('an Enter waiting does not go once the prompt goes', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 2));
        final spinner = Timer.periodic(
          const Duration(milliseconds: 100),
          (_) => pty.say('✻'),
        );

        console.type('/rename ooo', send: true);
        async.elapse(const Duration(milliseconds: 600));
        expect(pty.written, [pasted]);
        // A dialog stands where the prompt was, taking no pastes.
        pty.say('\x1b[?2004l Allow?');
        async.elapse(const Duration(seconds: 12));
        expect(pty.written, [pasted], reason: 'no Enter into the dialog');
        spinner.cancel();
        console.dispose();
      });
    });

    test('a prompt just up waits for quiet even so', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);

        console.type('/rename ooo');
        pty.say(claudePrompt);
        for (var i = 0; i < 8; i++) {
          async.elapse(const Duration(milliseconds: 100));
          pty.say('the conversation drawn again $i');
        }
        expect(pty.written, isEmpty);
        async.elapse(const Duration(milliseconds: 300));
        expect(pty.written, [pasted]);
        console.dispose();
      });
    });

    test('a viewer up that takes no pastes any more is given nothing, even '
        'later', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _up(async, world, console)..say('\x1b[?2004l plain text');
        async.flushMicrotasks();

        console.type('/rename ooo');
        async.elapse(const Duration(seconds: 11));
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 1));
        expect(pty.written, isEmpty);
        console.dispose();
      });
    });

    // «делай оптимистичный прогноз - ставь сразу, а потом уже проверяй»
    // (the owner's task 99).
    test('a text sent is told the book at once, the whole that goes; one '
        'only put in is not', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        _up(async, world, console);
        final key = sentKeyOfJob('aaaaaaaa');

        console.type('first ', after: true);
        expect(world.sent!.of(key), isEmpty);
        console.type('second', send: true, after: true);
        expect(world.sent!.of(key).map((sent) => sent.text), ['first second']);
        console.dispose();
      });
    });

    test('a text sent and dropped is taken back from the book, and its '
        'onDropped still told', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        final pty = _up(async, world, console);
        final key = sentKeyOfJob('aaaaaaaa');
        var dropped = 0;

        console.type('hello', send: true, onDropped: () => dropped++);
        expect(world.sent!.of(key), hasLength(1));
        pty.say('\x1b[?2004l plain text');
        async.elapse(const Duration(seconds: 11));
        expect(world.sent!.of(key), isEmpty);
        expect(dropped, 1);

        // A second text in the place of one waiting takes it back too.
        console.type('one', send: true);
        console.type('two', send: true);
        expect(world.sent!.of(key).map((sent) => sent.text), ['two']);

        // A pasted one stays for the hook to bring.
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, ['\x1b[200~two\x1b[201~', '\r']);
        expect(world.sent!.of(key).map((sent) => sent.text), ['two']);
        console.dispose();
      });
    });

    // Task 178: the console showed another job before the text went, and
    // the text and its Enter went there, to a session not meant to hear it.
    test('a text sent is dropped when the console shows another job before '
        'it goes, and goes nowhere', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        final pty = _started(async, world, console);
        final (a, b) = (sentKeyOfJob('aaaaaaaa'), sentKeyOfJob('bbbbbbbb'));
        var dropped = 0;
        var sent = 0;

        console.type(
          'hello',
          send: true,
          onDropped: () => dropped++,
          onSent: () => sent++,
        );
        console.follow('bbbbbbbb');
        expect(world.sent!.of(a), isEmpty);
        expect(world.sent!.of(b), isEmpty);
        expect(dropped, 1);

        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 11));
        expect(pty.written, isEmpty);
        expect((dropped, sent), (1, 0));
        console.dispose();
        expect(dropped, 1, reason: 'once');
      });
    });

    // The review of 2026-12-05: two sends, two pastes and one Enter, and
    // the book kept two.
    test('a text sent while one pasted waits for its Enter goes with it as '
        'one', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        final pty = _up(async, world, console);
        final key = sentKeyOfJob('aaaaaaaa');

        console.type('one', send: true);
        pty.say(claudePrompt);
        async.elapse(const Duration(milliseconds: 260));
        expect(pty.written, ['\x1b[200~one\x1b[201~']);
        console.type('two', send: true);
        expect(world.sent!.of(key).map((sent) => sent.text), ['onetwo']);
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, [
          '\x1b[200~one\x1b[201~',
          '\x1b[200~two\x1b[201~',
          '\r',
        ]);
        expect(world.sent!.of(key).map((sent) => sent.text), ['onetwo']);
        console.dispose();
      });
    });

    // The second review of 2026-12-05: the third took the pasted start
    // away with the second.
    test('a third text sent before the second is pasted goes with the '
        'first, the second dropped', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        final pty = _up(async, world, console);
        final key = sentKeyOfJob('aaaaaaaa');
        final dropped = <String>[];

        console.type('A', send: true, onDropped: () => dropped.add('A'));
        pty.say(claudePrompt);
        async.elapse(const Duration(milliseconds: 260));
        console.type('B', send: true, onDropped: () => dropped.add('B'));
        async.elapse(const Duration(milliseconds: 50));
        console.type('C', send: true, onDropped: () => dropped.add('C'));
        expect(dropped, ['B']);
        expect(world.sent!.of(key).map((sent) => sent.text), ['AC']);
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, [
          '\x1b[200~A\x1b[201~',
          '\x1b[200~C\x1b[201~',
          '\r',
        ]);
        expect(world.sent!.of(key).map((sent) => sent.text), ['AC']);
        console.dispose();
      });
    });

    // The third review of 2026-12-05, its finding 10: a way to go on put
    // in without its Enter stays in the prompt before the next text sent,
    // until an Enter.
    test('a way put in after a text pasted goes with them both, till an '
        'Enter', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        final pty = _up(async, world, console);
        final key = sentKeyOfJob('aaaaaaaa');
        List<String> book() => [
          for (final sent in world.sent!.of(key)) sent.text,
        ];

        console.type('A', send: true);
        pty.say(claudePrompt);
        async.elapse(const Duration(milliseconds: 260));
        console.type('b');
        async.elapse(const Duration(seconds: 2));
        expect(book(), isEmpty);
        // The terminal's own reports are none of the owner's keys.
        console.terminal.onOutput!('\x1b[<35;10;5M\x1b[I');
        console.type('C', send: true);
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, [
          '\x1b[200~A\x1b[201~',
          '\x1b[200~b\x1b[201~',
          '\x1b[<35;10;5M\x1b[I',
          '\x1b[200~C\x1b[201~',
          '\r',
        ]);
        expect(book(), ['AbC']);

        // The next goes alone.
        console.type('D', send: true);
        async.elapse(const Duration(seconds: 2));
        expect(book(), ['AbC', 'D']);

        // A way put in, the owner's own Enter sends it: the next alone.
        console.type('e');
        async.elapse(const Duration(seconds: 2));
        console.terminal.keyInput(TerminalKey.enter);
        console.type('F', send: true);
        expect(book(), ['AbC', 'D', 'F']);
        async.elapse(const Duration(seconds: 2));

        // The fourth review of 2026-12-06: any key of the owner's in the
        // line, or a paste, and the window knows it no more.
        for (final (way, key, sent) in [
          ('g', () => console.terminal.keyInput(TerminalKey.backspace), 'H'),
          ('i', () => console.terminal.onOutput!('\x03'), 'J'),
          ('k', () => console.terminal.paste('own'), 'L'),
          ('m', () => console.terminal.onOutput!('\x1b\r'), 'N'),
        ]) {
          console.type(way);
          async.elapse(const Duration(seconds: 2));
          key();
          console.type(sent, send: true);
          async.elapse(const Duration(seconds: 2));
        }
        expect(book(), ['AbC', 'D', 'F', 'H', 'J', 'L', 'N']);

        // The owner's Enter before the text waiting is pasted: the way put
        // in went alone, and the text goes alone.
        console.type('p');
        async.elapse(const Duration(seconds: 2));
        console.type('Q', send: true);
        expect(book().last, 'pQ');
        console.terminal.keyInput(TerminalKey.enter);
        async.elapse(const Duration(seconds: 2));
        expect(book().skip(7), ['p', 'Q']);

        // A text pasted and waiting for its Enter, the owner types: their
        // key waits (task 475), and the text goes with the next under one
        // Enter, before the key.
        pty.written.clear();
        console.type('T', send: true);
        async.elapse(const Duration(milliseconds: 260));
        console.terminal.onOutput!('x');
        console.type('U', send: true);
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, [
          '\x1b[200~T\x1b[201~',
          '\x1b[200~U\x1b[201~',
          '\r',
          'x',
        ]);
        expect(book().skip(9), ['TU']);
        console.terminal.onOutput!('\x03');

        // The owner's Enter sends it before the next comes: each goes on
        // its own.
        pty.written.clear();
        console.type('V', send: true);
        async.elapse(const Duration(milliseconds: 260));
        console.type('W', send: true);
        console.terminal.keyInput(TerminalKey.enter);
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, [
          '\x1b[200~V\x1b[201~',
          '\r',
          '\x1b[200~W\x1b[201~',
          '\r',
        ]);
        expect(book().skip(10), ['V', 'W']);

        // The owner's Enter sends it alone: the window's is not sent after.
        pty.written.clear();
        console.type('X', send: true);
        async.elapse(const Duration(milliseconds: 260));
        console.terminal.keyInput(TerminalKey.enter);
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, ['\x1b[200~X\x1b[201~', '\r']);
        expect(book().skip(12), ['X']);

        // The owner's Ctrl+C clears it: sent by none.
        pty.written.clear();
        console.type('Y', send: true);
        async.elapse(const Duration(milliseconds: 260));
        console.terminal.onOutput!('\x03');
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, ['\x1b[200~Y\x1b[201~', '\x03']);
        expect(book().skip(12), ['X']);

        // The terminal's answers to what the agent asks are none of the
        // owner's keys: the size, the status, a mode, the urxvt wheel.
        console.type('/draft');
        async.elapse(const Duration(seconds: 2));
        for (final report in [
          '\x1b[8;31;97t',
          '\x1b[0n',
          '\x1b[4;2\$y',
          '\x1b[48;31;97;620;776t',
          '\x1b[96;10;5M',
        ]) {
          console.terminal.onOutput!(report);
        }
        console.type('GO', send: true);
        async.elapse(const Duration(seconds: 2));
        expect(book().skip(13), ['/draftGO']);

        // The list of conversations shown, a text pasted and waiting for its
        // Enter is dropped: its Enter goes to no conversation (task 178).
        var zDropped = 0;
        console.type('Z', send: true, onDropped: () => zDropped++);
        async.elapse(const Duration(milliseconds: 260));
        pty.written.clear();
        console.follow(null);
        console.follow('bbbbbbbb');
        async.elapse(const Duration(seconds: 2));
        expect(pty.written, isEmpty);
        expect(zDropped, 1);
        expect(book().skip(14), isEmpty);
        expect(world.sent!.of(sentKeyOfJob('bbbbbbbb')), isEmpty);

        // Another conversation shown: what was put into the one before is
        // not before what goes now.
        console.type('r');
        async.elapse(const Duration(seconds: 2));
        console.follow(null);
        console.follow('cccccccc');
        console.type('S', send: true);
        expect(
          world.sent!.of(sentKeyOfJob('cccccccc')).map((sent) => sent.text),
          ['S'],
        );
        console.dispose();
      });
    });

    // Task 178: pasted, waiting for its Enter, its Enter went to the job
    // shown then.
    test('a text pasted is dropped when another job is shown before its '
        'Enter, and its Enter goes nowhere', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        final pty = _started(async, world, console);
        final (a, b) = (sentKeyOfJob('aaaaaaaa'), sentKeyOfJob('bbbbbbbb'));
        var dropped = 0;
        var sent = 0;

        console.type(
          'A',
          send: true,
          onDropped: () => dropped++,
          onSent: () => sent++,
        );
        pty.say(claudePrompt);
        async.elapse(const Duration(milliseconds: 260));
        expect(pty.written, ['\x1b[200~A\x1b[201~']);
        expect((dropped, sent), (0, 0), reason: 'pasted, its Enter waits');
        console.follow('bbbbbbbb');
        expect(world.sent!.of(a), isEmpty);
        expect(world.sent!.of(b), isEmpty);
        async.elapse(const Duration(seconds: 11));
        expect(pty.written, ['\x1b[200~A\x1b[201~']);
        expect((dropped, sent), (1, 0));
        console.dispose();
      });
    });

    // Task 178: the list of conversations is shown, and an Enter waiting
    // would go to it.
    test('a text sent is dropped when the list of conversations is shown', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..sent = SentPrompts(clock: () => _start.add(async.elapsed));
        final console = _console(async, world);
        _up(async, world, console);
        final (a, b) = (sentKeyOfJob('aaaaaaaa'), sentKeyOfJob('bbbbbbbb'));
        var dropped = 0;

        console.follow('bbbbbbbb');
        console.type('later', send: true, onDropped: () => dropped++);
        expect(world.sent!.of(b).map((sent) => sent.text), ['later']);
        console.follow(null);
        expect(world.sent!.of(a), isEmpty);
        expect(world.sent!.of(b), isEmpty);
        expect(dropped, 1);
        console.follow('cccccccc');
        expect(world.sent!.of(sentKeyOfJob('cccccccc')), isEmpty);
        console.dispose();
      });
    });

    test('a text given up on says so once, and one pasted never', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _up(async, world, console);
        var dropped = 0;

        console.type('/rename ooo', send: true, onDropped: () => dropped++);
        pty.say('\x1b[?2004l plain text');
        async.elapse(const Duration(seconds: 9));
        expect(dropped, 0, reason: 'still waited for');
        async.elapse(const Duration(seconds: 2));
        expect(dropped, 1);
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 12));
        expect(pty.written, isEmpty);
        expect(dropped, 1, reason: 'once');

        console.type('/rename ooo', send: true, onDropped: () => dropped++);
        async.elapse(const Duration(seconds: 12));
        expect(pty.written, [pasted, '\r']);
        expect(dropped, 1, reason: 'pasted and sent');
        console.dispose();
      });
    });

    // A console let go of while the owner's word waited for the prompt lost
    // the word with no word of it: the model of the word reaching a session
    // (tool/delivery_model, world console).
    test('a text waiting when the console is let go of says it was dropped, '
        'and is pasted never', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        var dropped = 0;

        console.type('/rename ooo', send: true, onDropped: () => dropped++);
        unawaited(console.release());
        expect(dropped, 1);
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 12));
        expect(pty.written, isNot(contains(pasted)));
        console.dispose();
        expect(dropped, 1, reason: 'once');
      });
    });

    test('a text waiting when the console is disposed says it was dropped', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        _started(async, world, console);
        var dropped = 0;

        console.type('/rename ooo', onDropped: () => dropped++);
        console.dispose();
        expect(dropped, 1);
      });
    });

    test('a text another takes the place of says it was dropped', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _up(async, world, console);
        var dropped = 0;

        console.type('/rename first', send: true, onDropped: () => dropped++);
        console.type('/rename ooo');
        expect(dropped, 1);
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 1));
        expect(pty.written, [pasted]);
        expect(dropped, 1);
        console.dispose();
      });
    });

    // Task 346: three words sent from the window to a session asking about
    // its account were lost, and the Enter of each chose «exit». Claude Code
    // keeps bracketed paste on in its menus.
    group('a question of Claude Code where its input line was', () {
      const pastedA = '\x1b[200~A\x1b[201~';

      for (final MapEntry(key: what, value: screen) in claudeDialogs.entries) {
        test('takes no words and no Enter, and the word says it never went: '
            '$what', () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _console(async, world);
            final pty = _started(async, world, console);
            pty.say(claudePrompt);
            async.elapse(const Duration(seconds: 2));
            pty.say(screen);
            async.elapse(const Duration(seconds: 2));

            var (dropped, sent) = (0, 0);
            console.type(
              'A',
              send: true,
              onDropped: () => dropped++,
              onSent: () => sent++,
            );
            async.elapse(const Duration(seconds: 12));
            expect(pty.written, isEmpty);
            expect((dropped, sent), (1, 0));
            console.dispose();
          });
        });

        test('come up after the paste, takes no Enter: $what', () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _console(async, world);
            final pty = _started(async, world, console);
            pty.say(claudePrompt);
            async.elapse(const Duration(seconds: 2));

            var (dropped, sent) = (0, 0);
            console.type(
              'A',
              send: true,
              onDropped: () => dropped++,
              onSent: () => sent++,
            );
            async.elapse(const Duration(milliseconds: 300));
            expect(pty.written, [pastedA]);
            pty.say(screen);
            async.elapse(const Duration(seconds: 12));
            expect(pty.written, [pastedA]);
            expect((dropped, sent), (1, 0));
            console.dispose();
          });
        });
      }

      for (final MapEntry(key: what, value: screen) in claudePrompts.entries) {
        test('is told from an input line, which takes words: $what', () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _console(async, world);
            final pty = _started(async, world, console);
            pty.say(screen);
            console.type('A', send: true);
            async.elapse(const Duration(seconds: 2));
            expect(pty.written, [pastedA, '\r']);
            console.dispose();
          });
        });
      }

      test('says it asks while it stands, and the prompt does not', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          expect(console.asksInstead, isFalse, reason: 'not started');
          final pty = _started(async, world, console);
          for (final (screen, prompt, asks) in [
            ('drawing', false, false),
            (claudePrompt, true, false),
            (claudeLimitMenu, false, true),
            (claudePrompt, true, false),
            // A permission that takes pastes no more than the rest.
            ('\x1b[?2004l Allow?', false, false),
          ]) {
            pty.say(screen);
            async.flushMicrotasks();
            expect((console.promptStands, console.asksInstead), (prompt, asks));
          }
          console.dispose();
          expect(console.asksInstead, isFalse);
        });
      });

      // Task 411: the Conversation shows it, and the tracker's words wait
      // for it to go.
      test('keeps the owner\'s prompts while a question stands in its input '
          'line\'s place, types them in turn once it goes, and drops them '
          'once let go (task 411)', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(seconds: 2));
          pty.written.clear();
          final dropped = <String>[];
          console.typeOnceAnswered('one', onDropped: () => dropped.add('one'));
          console.typeOnceAnswered('two', onDropped: () => dropped.add('two'));
          async.elapse(const Duration(seconds: 5));
          expect(pty.written, isEmpty);
          expect(console.holdsWords, isTrue);

          pty.say(claudePrompt);
          // A moment after the question went (codex review of task 411,
          // rounds 1 and 2, finding 1).
          async.elapse(const Duration(seconds: 5));
          expect(pty.written, isEmpty);
          expect(console.askedLately, isTrue);
          async.elapse(const Duration(seconds: 3));
          expect(console.askedLately, isFalse);
          expect(pty.written.join(), contains('one'));
          // The next once the first went and the prompt is drawn again.
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 5));
          expect(pty.written.join(), contains('two'));
          expect(console.holdsWords, isFalse);
          expect(dropped, isEmpty);

          pty.say(claudeLimitMenu);
          async.elapse(const Duration(seconds: 2));
          console.typeOnceAnswered(
            'three',
            onDropped: () => dropped.add('three'),
          );
          expect(console.holdsWords, isTrue);
          console.dispose();
          expect(dropped, ['three']);
          expect(console.holdsWords, isFalse);
        });
      });

      // Codex review of task 411, round 1, finding 1: Claude Code compacts
      // once the owner chose it in its question as it resumes, and drops
      // what is typed meanwhile.
      test('keeps a prompt a moment after its question went, and while the '
          'session compacts', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(seconds: 2));
          pty.written.clear();
          var compacting = false;
          console.typeOnceAnswered(
            'one',
            onDropped: () {},
            holds: () => compacting,
          );

          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 1));
          expect(pty.written, isEmpty, reason: 'the question just went');
          compacting = true;
          async.elapse(const Duration(seconds: 30));
          expect(pty.written, isEmpty, reason: 'it compacts');
          expect(console.holdsWords, isTrue);

          compacting = false;
          async.elapse(const Duration(seconds: 3));
          expect(pty.written.join(), contains('one'));
          expect(console.holdsWords, isFalse);
          console.dispose();
        });
      });

      // Codex review of task 411, round 2, finding 3: typed after the
      // owner's own words, begun in the seconds it waited, it went with
      // them, unfinished. Round 3, finding 2: kept for them, it waited for
      // ever after a line typed and wiped out.
      test('gives the prompts it keeps back, typing none, when the owner\'s '
          'own words stand in the input line once its question went', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(seconds: 2));
          final back = <String>[];
          for (final text in ['one', 'two']) {
            console.typeOnceAnswered(text, onDropped: () => back.add(text));
          }
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 1));
          console.terminal.textInput('x');
          pty.written.clear();
          async.elapse(const Duration(seconds: 20));
          expect(pty.written.join(), isNot(contains('one')));
          expect(console.holdsWords, isFalse);
          expect(back, ['two', 'one'], reason: 'the last first');
          console.dispose();
        });
      });

      // Codex review of task 411, round 3, finding 1: a prompt whose time
      // came a moment after the question went was typed at once, into the
      // compaction chosen in it.
      test('keeps a prompt given a moment after a question went, and one '
          'given while the session compacts', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(seconds: 2));
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 1));
          pty.written.clear();
          console.typeOnceAnswered('one', onDropped: () {});
          expect(console.holdsWords, isTrue);
          async.elapse(const Duration(seconds: 3));
          expect(pty.written, isEmpty);
          async.elapse(const Duration(seconds: 5));
          expect(pty.written.join(), contains('one'));

          pty.written.clear();
          var compacting = true;
          console.typeOnceAnswered(
            'two',
            onDropped: () {},
            holds: () => compacting,
          );
          async.elapse(const Duration(seconds: 10));
          expect(pty.written, isEmpty);
          compacting = false;
          async.elapse(const Duration(seconds: 3));
          expect(pty.written.join(), contains('two'));
          console.dispose();
        });
      });

      // Codex review of task 411, round 1, finding 8: each dropped one put
      // its words before those put back already, the second over the first.
      test('tells the prompts it keeps that they never go the last first, '
          'that each put back before the rest stands in the order given', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(seconds: 2));
          final field = <String>[];
          for (final text in ['one', 'two', 'three']) {
            console.typeOnceAnswered(
              text,
              onDropped: () => field.insert(0, text),
            );
          }
          console.dispose();
          expect(field, ['one', 'two', 'three']);
        });
      });

      test('says it is asking once a question stood for a second, hears '
          'each change, and not a question gone sooner', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          var heard = 0;
          console.addListener(() => heard++);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          expect(console.asking, isFalse);

          // A question gone within the second is no question.
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(milliseconds: 500));
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          expect(console.asking, isFalse);

          heard = 0;
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(milliseconds: 900));
          expect(console.asking, isFalse, reason: 'not a second yet');
          async.elapse(const Duration(milliseconds: 200));
          expect(console.asking, isTrue);
          expect(heard, greaterThan(0));

          // Redraws of the question change nothing.
          heard = 0;
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(seconds: 2));
          expect(console.asking, isTrue);
          expect(heard, 0);

          pty.say(claudePrompt);
          async.flushMicrotasks();
          expect(console.asking, isFalse);
          expect(heard, greaterThan(0));
          console.dispose();
          expect(console.asking, isFalse);
        });
      });

      test('the text waiting says at its end that it asks, and the journal '
          'says so too', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _up(async, world, console);
          pty.say(claudeLimitMenu);
          final asked = <bool>[];
          console.type(
            'A',
            send: true,
            onDropped: () => asked.add(console.asksInstead),
          );
          async.elapse(const Duration(seconds: 11));
          expect(asked, [true]);
          expect(world.journal.last, endsWith('a question in its place'));
          console.dispose();
        });
      });

      // The spinner's frames may come in two reads, the input line only in
      // the second: a word waiting loses nothing to it.
      test('is not seen in a frame that comes in two reads', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          console.type('A', send: true, alone: true);
          for (var i = 0; i < 30; i++) {
            pty.say('\x1b[2J\x1b[H✻ Pontificating…');
            async.elapse(const Duration(milliseconds: 50));
            pty.say(claudePrompt);
            async.elapse(const Duration(milliseconds: 70));
          }
          expect(pty.written, [pastedA, '\r'], reason: 'it never goes quiet');
          // The owner's key between the reads is a key in the line.
          pty.say('\x1b[2J\x1b[H✻ Pontificating…');
          async.flushMicrotasks();
          console.terminal.textInput('x');
          expect(console.hasDraft, isTrue);
          console.dispose();
        });
      });

      // Task 530: the session the owner writes to is not removed, and the
      // window hears of the Enter before the helper does.
      test("the owner's Enter with words in the prompt is told, the window's "
          'and one into an empty prompt are not', () {
        fakeAsync((async) {
          final said = <String>[];
          ownerSends.addListener(said.add);
          addTearDown(() => ownerSends.removeListener(said.add));
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));

          console.type('Saqlume: a word', send: true, alone: true);
          async.elapse(const Duration(seconds: 2));
          expect(pty.written.last, '\r');
          console.terminal.keyInput(TerminalKey.enter);
          expect(said, isEmpty);

          console.terminal.textInput('x');
          expect(said, isEmpty);
          console.terminal.keyInput(TerminalKey.enter);
          expect(said, [sentKeyOfJob(console.job!)]);
          console.dispose();
        });
      });

      test("the owner's keys answer it: the word waiting goes no further, "
          'and no draft is told of but for a paste', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(seconds: 1));

          var (dropped, sent) = (0, 0);
          console.type(
            'A',
            send: true,
            onDropped: () => dropped++,
            onSent: () => sent++,
          );
          console.terminal.keyInput(TerminalKey.arrowDown);
          expect((dropped, sent), (1, 0));
          console.terminal.keyInput(TerminalKey.enter);
          expect(console.hasDraft, isFalse);
          console.terminal.paste('words');
          expect(console.hasDraft, isTrue);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 12));
          expect(pty.written, isNot(contains(pastedA)));
          console.dispose();
        });
      });

      test('drops a word alone at once, not one the prompt is not up for '
          'yet', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          // «Attaching…», bracketed paste on before the input line.
          pty.say('\x1b[?2004hAttaching…');
          var dropped = 0;
          console.type(
            'A',
            send: true,
            alone: true,
            onDropped: () => dropped++,
          );
          pty.say('.');
          async.elapse(const Duration(seconds: 3));
          expect(dropped, 0);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 1));
          expect(pty.written, [pastedA, '\r']);

          console.type(
            'B',
            send: true,
            alone: true,
            onDropped: () => dropped++,
          );
          pty.say(claudeAsks);
          async.elapse(const Duration(milliseconds: 400));
          expect(dropped, 1);
          console.dispose();
        });
      });

      test('answered in time, lets the word go to the input line', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _up(async, world, console);
          pty.say(claudeLimitMenu);
          console.type('A', send: true);
          async.elapse(const Duration(seconds: 5));
          expect(pty.written, isEmpty);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA, '\r']);
          console.dispose();
        });
      });
    });

    // Task 572: a session unloaded comes up in seconds, or, the Mac busy,
    // in minutes; what was sent it meanwhile came back after ten seconds.
    group('a session still waking', () {
      const pastedOne = '\x1b[200~one\x1b[201~';
      const pastedTwo = '\x1b[200~two\x1b[201~';
      const waking = "Session can't redraw right now";

      test('keeps a prompt for minutes, and types it once its input line '
          'first stands', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(waking);
          final dropped = <String>[];
          console.typeOnceAnswered('one', onDropped: () => dropped.add('one'));
          async.elapse(const Duration(minutes: 5));
          expect(dropped, isEmpty);
          expect(pty.written, isEmpty);
          expect(console.awaitsPrompt, isTrue);
          expect(console.heldWords, ['one']);

          pty.say(claudePrompt);
          async.flushMicrotasks();
          expect(console.awaitsPrompt, isFalse);
          async.elapse(const Duration(seconds: 3));
          expect(pty.written, [pastedOne, '\r']);
          expect(dropped, isEmpty);
          expect(console.holdsWords, isFalse);
          console.dispose();
          expect(dropped, isEmpty);
        });
      });

      // Seen live as the owner tried the task: the line drawn under the
      // transcript looks like the input line and is none.
      test('takes the input line drawn while it starts for none', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console)..say(claudeWaking);
          final dropped = <String>[];
          console.typeOnceAnswered('one', onDropped: () => dropped.add('one'));
          async.elapse(const Duration(seconds: 40));
          expect(console.awaitsPrompt, isTrue);
          expect(console.asksInstead, isFalse);
          expect(pty.written, isEmpty);

          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 3));
          expect(pty.written, [pastedOne, '\r']);
          expect(dropped, isEmpty);
          console.dispose();
        });
      });

      test('types all that was sent it in turn, whoever sent it, none in '
          'the place of another, and what is only put in after them', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          final dropped = <String>[];
          console.type('/rename ooo', onDropped: () => dropped.add('name'));
          console.typeOnceAnswered('one', onDropped: () => dropped.add('one'));
          // A task from the tracker, and a way pressed on the strip.
          console.type('two', send: true, onDropped: () => dropped.add('two'));
          console.type('three', send: true, after: true);
          async.elapse(const Duration(minutes: 1));
          expect(pty.written, isEmpty);
          expect(console.heldWords, ['/rename ooo', 'one', 'two', 'three']);

          pty.say(claudePrompt);
          for (var i = 0; i < 20; i++) {
            async.elapse(const Duration(milliseconds: 500));
            pty.say(claudePrompt);
          }
          expect(pty.written, [
            pastedOne,
            '\r',
            pastedTwo,
            '\r',
            '\x1b[200~three\x1b[201~',
            '\r',
            '\x1b[200~/rename ooo\x1b[201~',
          ]);
          expect(dropped, isEmpty);
          console.dispose();
        });
      });

      test('one sent while another out of the wait is being typed goes '
          'after it', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          final dropped = <String>[];
          console.type('one', send: true, onDropped: () => dropped.add('one'));
          pty.say(claudePrompt);
          async.elapse(const Duration(milliseconds: 300));
          expect(console.typingWaits, isTrue);
          console.type('two', send: true, onDropped: () => dropped.add('two'));
          for (var i = 0; i < 10; i++) {
            async.elapse(const Duration(milliseconds: 500));
            pty.say(claudePrompt);
          }
          expect(pty.written, [pastedOne, '\r', pastedTwo, '\r']);
          expect(dropped, isEmpty);
          console.dispose();
        });
      });

      // The window holds a prompt a few seconds before it gives it (the
      // review of the task, round 1, findings 3 and 4).
      test('one pressed while it came up goes in the order pressed, given '
          'once it is up too, and makes no second of the same be refused', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          final dropped = <String>[];
          final first = pressTurn();
          var held = true;
          console.type(
            'two',
            send: true,
            holds: () => held,
            onDropped: () => dropped.add('two'),
          );
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 3));
          expect(pty.written, isEmpty);
          console.typeOnceAnswered(
            'one',
            queued: true,
            turn: first,
            onDropped: () => dropped.add('one'),
          );
          held = false;
          expect(console.heldWords, ['one', 'two']);
          for (var i = 0; i < 10; i++) {
            async.elapse(const Duration(milliseconds: 500));
            pty.say(claudePrompt);
          }
          expect(pty.written, [pastedOne, '\r', pastedTwo, '\r']);
          expect(dropped, isEmpty);
          console.dispose();
        });
      });

      test('ways gathered go under the Enter of the one sent after them', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          console.type('first ', after: true);
          console.type('second', send: true, after: true);
          async.elapse(const Duration(seconds: 30));
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 3));
          expect(pty.written, ['\x1b[200~first second\x1b[201~', '\r']);
          console.dispose();
        });
      });

      test('waits out the question it asks as it comes up, the owner\'s '
          'answer to it, and the compaction chosen in it', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          var compacting = false;
          final dropped = <String>[];
          for (final text in ['one', 'two']) {
            console.type(
              text,
              send: true,
              onDropped: () => dropped.add(text),
              holds: () => compacting,
            );
          }
          async.elapse(const Duration(seconds: 30));
          pty.say(claudeLimitMenu);
          async.elapse(const Duration(minutes: 1));
          expect(pty.written, isEmpty);
          // The owner's own Enter answers it.
          console.terminal.onOutput!('\r');
          pty.written.clear();
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          compacting = true;
          async.elapse(const Duration(seconds: 40));
          expect(pty.written, isEmpty);
          compacting = false;
          for (var i = 0; i < 10; i++) {
            async.elapse(const Duration(milliseconds: 500));
            pty.say(claudePrompt);
          }
          expect(pty.written, [pastedOne, '\r', pastedTwo, '\r']);
          expect(dropped, isEmpty);
          console.dispose();
        });
      });

      for (final (how, end) in [
        ('its viewer ended', (FakeConsolePty pty) => pty.leave(code: 1)),
        (
          'its viewer ended at its question',
          (FakeConsolePty pty) {
            pty.say(claudeLimitMenu);
            pty.leave();
          },
        ),
      ]) {
        test('gives everything back once $how, the last first', () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _console(async, world);
            final pty = _started(async, world, console);
            final back = <String>[];
            for (final text in ['one', 'two']) {
              console.type(text, send: true, onDropped: () => back.add(text));
            }
            async.elapse(const Duration(seconds: 30));
            expect(back, isEmpty);
            end(pty);
            async.elapse(const Duration(seconds: 1));
            expect(back, ['two', 'one']);
            expect(console.holdsWords, isFalse);
            expect(console.awaitsPrompt, isFalse);
            console.dispose();
            expect(back, ['two', 'one']);
          });
        });
      }

      test('gives everything back when claude is not there to wake it', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld()..claude = null;
          final console = _console(async, world);
          final back = <String>[];
          console.type('one', send: true, onDropped: () => back.add('one'));
          unawaited(console.start(columns: 97, rows: 31));
          async.flushMicrotasks();
          expect(console.state, isA<ConsoleFailed>());
          expect(back, ['one']);
          console.dispose();
        });
      });

      test('gives everything back once another conversation is shown, and '
          'waits for that one\'s input line anew', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          final back = <String>[];
          console.type('one', send: true, onDropped: () => back.add('one'));
          console.follow('bbbbbbbb');
          expect(back, ['one']);

          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          expect(console.awaitsPrompt, isFalse);
          pty.say('\x1b[?2004l\x1b[2J$waking');
          async.flushMicrotasks();
          console.follow('cccccccc');
          expect(console.awaitsPrompt, isTrue);
          console.type('two', send: true, onDropped: () => back.add('two'));
          async.elapse(const Duration(minutes: 1));
          expect(back, ['one']);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 3));
          expect(pty.written, [pastedTwo, '\r']);
          console.dispose();
        });
      });

      // The helper names no session on the viewer's terminal till Claude
      // Code writes its file, and the window took that for the list of
      // conversations ten seconds after the console started.
      test('is not taken for the list of conversations while the helper '
          'names no session on its terminal', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          final back = <String>[];
          console.type('one', send: true, onDropped: () => back.add('one'));
          async.elapse(const Duration(seconds: 15));
          console.follow(null);
          expect(back, isEmpty);
          expect(console.showing, 'aaaaaaaa');
          console.follow('aaaaaaaa');
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 3));
          expect(pty.written, [pastedOne, '\r']);
          console.dispose();
        });
      });

      test('gives what waits back when asked, the last first, telling it '
          'was taken back and not dropped', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          final said = <String>[];
          for (final text in ['one', 'two']) {
            console.typeOnceAnswered(
              text,
              onDropped: () => said.add('$text dropped'),
              onTakenBack: () => said.add('$text back'),
            );
          }
          console.type('three', send: true, onDropped: () => said.add('three'));
          expect(console.takeBack(), isTrue);
          expect(said, ['three', 'two back', 'one back']);
          expect(console.takeBack(), isFalse);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 20));
          expect(pty.written, isEmpty);
          console.dispose();
          expect(said, hasLength(3));
        });
      });

      test('once up, waits the usual ten seconds again', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          pty.say('\x1b[?2004l Allow?');
          final back = <String>[];
          console.type('one', send: true, onDropped: () => back.add('one'));
          async.elapse(const Duration(seconds: 11));
          expect(back, ['one']);
          console.dispose();
        });
      });
    });

    // Tasks 178 and 180: the book is told the outcome of each text, sent or
    // dropped, once, and the helper keeps the owner's word as a note till
    // then (tool/delivery_model, worlds lost, follow and draft).
    group('the outcome of a text', () {
      const pastedA = '\x1b[200~A\x1b[201~';

      // A console up, a text given; its outcome as `(dropped, sent)`.
      (int, int) Function() given(
        ConsoleSession console, {
        bool send = true,
        bool alone = false,
        String text = 'A',
      }) {
        var (dropped, sent) = (0, 0);
        console.type(
          text,
          send: send,
          alone: alone,
          onDropped: () => dropped++,
          onSent: () => sent++,
        );
        return () => (dropped, sent);
      }

      // Task 205: the window wrote nothing of what it typed, and a word
      // that went nowhere could not be followed.
      test('is told in the journal by its print: given, pasted, and how it '
          'went or why not', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _up(async, world, console);
          final before = world.journal.length;
          final (a, b, c) = (wordPrint('A'), wordPrint('B'), wordPrint('C'));

          given(console);
          async.elapse(const Duration(milliseconds: 260));
          async.elapse(const Duration(seconds: 2));
          given(console, text: 'B');
          async.elapse(const Duration(milliseconds: 260));
          console.terminal.onOutput!('\x03');
          pty.say('\x1b[?2004l Allow?');
          async.elapse(const Duration(milliseconds: 10));
          given(console, text: 'C', send: false);
          async.elapse(const Duration(seconds: 11));

          expect(world.journal.skip(before), [
            'console aaaaaaaa: word $a given, to send',
            'console aaaaaaaa: word $a pasted, its Enter to follow',
            "console aaaaaaaa: word $a sent: the window's Enter",
            'console aaaaaaaa: word $b given, to send',
            'console aaaaaaaa: word $b pasted, its Enter to follow',
            'console aaaaaaaa: word $b dropped: the line cleared',
            'console aaaaaaaa: word $c given',
            'console aaaaaaaa: word $c dropped: no prompt to paste into in '
                '10 s',
          ]);
          console.dispose();
        });
      });

      // The first review of task 205: a prompt sent is in the book from
      // its `type`, its Enter later; the hook of the one before, come
      // meanwhile, brought it, and the one that got there was said lost.
      for (final otherWords in [false, true]) {
        test('the hook of the word before does not bring one whose Enter '
            'has not gone${otherWords ? ', of other words' : ''}', () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            DateTime clock() => _start.add(async.elapsed);
            final book = world.sent = SentPrompts(clock: clock);
            final console = _console(async, world);
            final pty = _up(async, world, console);
            final key = sentKeyOfJob('aaaaaaaa');
            int enters() => pty.written.where((bytes) => bytes == '\r').length;

            if (otherWords) console.terminal.onOutput!('draft ');
            console.type('first', send: true);
            final first = book.of(key).single;
            async.elapse(const Duration(milliseconds: 750));
            expect(enters(), 1);

            console.type(otherWords ? 'second' : 'first', send: true);
            final second = book.of(key).last;
            async.elapse(const Duration(milliseconds: 280));
            expect(console.typingWaits, isTrue);
            expect(enters(), 1);

            final came = ConversationEntry(
              kind: ConversationEntryKind.prompt,
              text: otherWords ? 'draft first' : 'first',
              at: _start.add(const Duration(milliseconds: 550)),
            );
            book.confirm(key, [came]);
            console.terminal.onOutput!('\x03');
            async.elapse(const Duration(seconds: 31));
            expect(enters(), 1);
            expect(book.cameAs(first.entry), same(came));
            expect(book.cameAs(second.entry), isNull);
            expect(book.of(key), isNot(contains(first)));
            console.dispose();
          });
        });
      }

      // The second review of task 205: the helper dates a prompt when it
      // takes the hook, seconds after its Enter while Claude Code queues
      // it; the first word's hook came after the second was in the book,
      // and brought it. Dropped before its Enter, the second never went:
      // the hook was the first's, and the first is not said lost.
      for (final otherWords in [false, true]) {
        test('a word dropped before its Enter gives the hook that brought it '
            'to another${otherWords ? ', of other words' : ''}', () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            DateTime clock() => _start.add(async.elapsed);
            final book = world.sent = SentPrompts(clock: clock);
            final console = _console(async, world);
            final pty = _up(async, world, console);
            final key = sentKeyOfJob('aaaaaaaa');
            int enters() => pty.written.where((bytes) => bytes == '\r').length;

            if (otherWords) console.terminal.onOutput!('draft ');
            console.type('repeat', send: true);
            final first = book.of(key).single;
            async.elapse(const Duration(milliseconds: 750));
            expect(enters(), 1);

            console.type(otherWords ? 'other' : 'repeat', send: true);
            final second = book.of(key).last;
            async.elapse(const Duration(milliseconds: 280));
            expect(console.typingWaits, isTrue);
            // A dialog: the second's paste waits.
            pty.say('\x1b[?2004l');
            async.elapse(const Duration(seconds: 5));
            expect(console.typingWaits, isTrue);

            final came = ConversationEntry(
              kind: ConversationEntryKind.prompt,
              text: otherWords ? 'draft repeat' : 'repeat',
              at: second.at.add(const Duration(milliseconds: 150)),
            );
            book.confirm(key, [came]);
            pty.say(claudePrompt);
            console.terminal.onOutput!('\x03');
            expect(enters(), 1);
            async.elapse(const Duration(seconds: 31));
            book.confirm(key, [came]);

            expect(book.cameAs(second.entry), isNull);
            expect(book.cameAs(first.entry), same(came));
            expect(book.of(key), isEmpty);
            console.dispose();
          });
        });
      }

      test("is sent once the window's Enter goes, not at the paste", () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console);
          async.elapse(const Duration(milliseconds: 260));
          expect(pty.written, [pastedA]);
          expect(outcome(), (0, 0));
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA, '\r']);
          expect(outcome(), (0, 1));
          console.dispose();
          expect(outcome(), (0, 1), reason: 'once');
        });
      });

      test("is sent with the owner's Enter, the window's not after it", () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console);
          async.elapse(const Duration(milliseconds: 260));
          console.terminal.keyInput(TerminalKey.enter);
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA, '\r']);
          expect(outcome(), (0, 1));
          expect(console.hasDraft, isFalse);
          console.dispose();
        });
      });

      test('without Enter is sent once pasted, and leaves a draft', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, send: false);
          expect(console.hasDraft, isFalse);
          async.elapse(const Duration(milliseconds: 260));
          expect(pty.written, [pastedA]);
          expect(outcome(), (0, 1));
          expect(console.hasDraft, isTrue);
          console.dispose();
        });
      });

      test('is dropped when its Enter never goes, and stays a draft', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          async.elapse(const Duration(seconds: 2));
          final spinner = Timer.periodic(
            const Duration(milliseconds: 100),
            (_) => pty.say('✻'),
          );
          final outcome = given(console);
          async.elapse(const Duration(milliseconds: 600));
          expect(pty.written, [pastedA]);
          // A dialog stands where the prompt was: the Enter waits, then no
          // longer.
          pty.say('\x1b[?2004l Allow?');
          async.elapse(const Duration(seconds: 9));
          expect(outcome(), (0, 0));
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA]);
          expect(outcome(), (1, 0));
          expect(console.hasDraft, isTrue);
          spinner.cancel();
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test('is dropped when the owner clears the line before its Enter', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console);
          async.elapse(const Duration(milliseconds: 260));
          console.terminal.onOutput!('\x03');
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA, '\x03']);
          expect(outcome(), (1, 0));
          expect(console.hasDraft, isFalse);
          console.dispose();
        });
      });

      test('is dropped when the console is let go of before its Enter', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console);
          async.elapse(const Duration(milliseconds: 260));
          unawaited(console.release());
          expect(outcome(), (1, 0));
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test(
        'pasted and overtaken by a second goes or stays with the second',
        () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _console(async, world);
            final pty = _started(async, world, console);
            pty.say(claudePrompt);

            final first = given(console);
            async.elapse(const Duration(milliseconds: 260));
            final second = given(console, text: 'B');
            expect(first(), (0, 0));
            async.elapse(const Duration(seconds: 2));
            expect(pty.written.last, '\r');
            expect((first(), second()), ((0, 1), (0, 1)));

            // Overtaken, and the line cleared: both dropped.
            final third = given(console, text: 'C');
            async.elapse(const Duration(milliseconds: 260));
            final fourth = given(console, text: 'D');
            async.elapse(const Duration(milliseconds: 260));
            console.terminal.onOutput!('\x03');
            expect((third(), fourth()), ((1, 0), (1, 0)));
            console.dispose();
          });
        },
      );

      test('given alone is dropped when the owner types into the line before '
          'its paste', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);

          // Before the paste: never pasted.
          pty.say(claudePrompt);
          async.flushMicrotasks();
          final waiting = given(console, alone: true);
          console.terminal.onOutput!('x');
          expect(waiting(), (1, 0));
          expect(console.hasDraft, isTrue);
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, ['x']);
          console.dispose();
        });
      });

      // Task 475: the window's words stood in the line beside the owner's.
      for (final alone in [true, false]) {
        test('pasted goes with its Enter though the owner types before it, '
            'and their keys after it${alone ? ', given alone' : ''}', () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _console(async, world);
            final pty = _started(async, world, console);
            pty.say(claudePrompt);

            final outcome = given(console, alone: alone);
            async.elapse(const Duration(milliseconds: 260));
            expect(pty.written, [pastedA]);
            console.terminal.onOutput!('x');
            // An answer of the terminal's own waits for nothing.
            console.terminal.onOutput!('\x1b[4;3R');
            console.terminal.onOutput!('\x1b[<0;4;3M');
            console.terminal.onOutput!('\x1b[<0;4;3m');
            console.terminal.keyInput(TerminalKey.backspace);
            console.terminal.onOutput!('y');
            expect(pty.written, [pastedA, '\x1b[4;3R']);
            expect((outcome(), console.hasDraft), ((0, 0), true));
            async.elapse(const Duration(seconds: 2));
            expect(pty.written.skip(2), [
              '\r',
              'x',
              '\x1b[<0;4;3M',
              '\x1b[<0;4;3m',
              '\x7f',
              'y',
            ]);
            expect((outcome(), console.hasDraft), ((0, 1), true));

            // Nothing waits any more: a key goes as it is pressed.
            console.terminal.onOutput!('z');
            expect(pty.written.last, 'z');
            console.dispose();
          });
        });
      }

      test("pasted, the owner's Enter and Ctrl+C after their keys wait in "
          'their order', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          console.terminal.onOutput!('x');
          console.terminal.keyInput(TerminalKey.enter);
          console.terminal.onOutput!('w');
          console.terminal.onOutput!('\x03');
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA, '\r', 'x', '\r', 'w', '\x03']);
          expect((outcome(), console.hasDraft), ((0, 1), false));
          console.dispose();
        });
      });

      test("the owner's keys that wait for its Enter go into no dialog that "
          'comes first, but into the line once it is back', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          console.terminal.onOutput!('1');
          pty.say('\x1b[?2004l Allow?');
          async.elapse(const Duration(seconds: 1));
          expect(pty.written, [pastedA]);
          expect((outcome(), console.hasDraft), ((1, 0), true));
          // The owner answers the dialog: that goes there at once.
          console.terminal.onOutput!('2');
          expect(pty.written, [pastedA, '2']);
          pty.say('${claudePrompt}A');
          async.flushMicrotasks();
          expect(pty.written, [pastedA, '2', '1']);
          expect(console.hasDraft, isTrue);
          console.dispose();
        });
      });

      // The first review of task 475: a paste of the clipboard's went in
      // between, whether pressed before the window's own or after it.
      for (final before in [false, true]) {
        test(
          "the owner's paste goes after its Enter, "
          '${before ? 'begun before it was pasted' : 'and their keys too'}',
          () {
            fakeAsync((async) {
              final world = FakeConsoleWorld();
              final console = _console(async, world);
              final pty = _started(async, world, console);
              pty.say(claudePrompt);

              final outcome = given(console, alone: true);
              void Function(void Function()?)? release;
              if (before) release = console.holdForPaste();
              async.elapse(const Duration(milliseconds: 260));
              release ??= console.holdForPaste();
              console.terminal.onOutput!('x');
              release(() => console.terminal.paste('own'));
              console.terminal.onOutput!('y');
              expect(pty.written, [pastedA]);
              expect((outcome(), console.hasDraft), ((0, 0), true));
              async.elapse(const Duration(seconds: 2));
              expect(pty.written, [
                pastedA,
                '\r',
                '\x1b[200~own\x1b[201~',
                'x',
                'y',
              ]);
              expect(outcome(), (0, 1));
              console.dispose();
            });
          },
        );
      }

      test("the owner's paste that came too late for its place waits for its "
          'Enter too', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);
          final release = console.holdForPaste();
          async.elapse(ConsoleSession.pasteHoldLimit);

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          release(() => console.terminal.paste('own'));
          expect(pty.written, [pastedA]);
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA, '\r', '\x1b[200~own\x1b[201~']);
          expect(outcome(), (0, 1));
          console.dispose();
        });
      });

      test("the owner's Enter that waited for its Enter sends no words given "
          'up on', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          console.terminal.onOutput!('x');
          console.terminal.keyInput(TerminalKey.enter);
          console.terminal.onOutput!('y');
          pty.say('\x1b[?2004l Allow?');
          async.elapse(const Duration(seconds: 1));
          expect(outcome(), (1, 0));
          pty.say(claudePromptWith('A'));
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA, 'x', 'y']);
          expect(console.hasDraft, isTrue);

          // Pressed again, it sends the line.
          console.terminal.keyInput(TerminalKey.enter);
          expect(pty.written.last, '\r');
          console.dispose();
        });
      });

      test(
        "the owner's keys come between it and no second that overtook it",
        () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _console(async, world);
            final pty = _up(async, world, console);

            final first = given(console);
            async.elapse(const Duration(milliseconds: 260));
            final second = given(console, text: 'B');
            console.terminal.onOutput!('x');
            expect(pty.written, [pastedA]);
            async.elapse(const Duration(seconds: 2));
            expect(pty.written, [pastedA, '\x1b[200~B\x1b[201~', '\r', 'x']);
            expect((first(), second()), ((0, 1), (0, 1)));

            // The second given with no Enter: none comes, and the owner's own
            // that waited sends neither.
            pty.written.clear();
            final third = given(console, text: 'C');
            async.elapse(const Duration(milliseconds: 260));
            console.terminal.onOutput!('y');
            console.terminal.keyInput(TerminalKey.enter);
            final fourth = given(console, text: 'D', send: false);
            async.elapse(const Duration(seconds: 2));
            expect(pty.written, [
              '\x1b[200~C\x1b[201~',
              '\x1b[200~D\x1b[201~',
              'y',
            ]);
            expect((third(), fourth()), ((1, 0), (0, 1)));
            console.dispose();
          });
        },
      );

      test("the owner's keys that wait for its Enter go into no other "
          'conversation', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          console.terminal.onOutput!('x');
          console.follow('bbbbbbbb');
          pty.say(claudePromptWith('B'));
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA]);
          expect((outcome(), console.hasDraft), ((1, 0), false));
          console.terminal.onOutput!('y');
          expect(pty.written.last, 'y');
          console.dispose();
        });
      });

      // Task 473.
      group('a draft erased to its last letter', () {
        void erased(
          void Function(
            FakeAsync async,
            ConsoleSession console,
            FakeConsolePty pty,
          )
          body,
        ) => fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePromptBox());
          async.flushMicrotasks();
          body(async, console, pty);
          console.dispose();
        });

        for (final (keys, how) in [
          ('\x7f', 'Backspace'),
          ('\x15', 'Ctrl-U'),
          ('\x17', 'Ctrl-W'),
          ('\x1b\x7f', 'Option-Backspace'),
          ('\x1b[127u', "kitty's Backspace"),
          ('\x1b[117;5u', "kitty's Ctrl-U"),
        ]) {
          test('by $how is none a second after the line stands empty', () {
            erased((async, console, pty) {
              console.terminal.onOutput!('a');
              pty.say(claudePromptBox('a'));
              async.elapse(const Duration(seconds: 3));
              expect(console.hasDraft, isTrue);
              console.terminal.onOutput!(keys);
              async.elapse(const Duration(seconds: 3));
              expect(console.hasDraft, isTrue, reason: 'still on the screen');
              pty.say(claudePromptBox());
              async.elapse(const Duration(milliseconds: 900));
              expect(console.hasDraft, isTrue);
              // A spinner's frame begins no new wait.
              pty.say(claudePromptBox());
              async.elapse(const Duration(milliseconds: 200));
              expect(console.hasDraft, isFalse);

              // The window's word goes there now, alone.
              pty.written.clear();
              final outcome = given(console, alone: true);
              async.elapse(const Duration(seconds: 2));
              expect(pty.written, [pastedA, '\r']);
              expect(outcome(), (0, 1));
            });
          });
        }

        // The first review of task 473.
        for (final send in [true, false]) {
          test("the wait ends with the window's own paste"
              '${send ? '' : ' without Enter'}', () {
            erased((async, console, pty) {
              console.terminal.onOutput!('a');
              pty.say(claudePromptBox('a'));
              console.terminal.onOutput!('\x7f');
              pty.say(claudePromptBox());
              async.elapse(const Duration(milliseconds: 740));
              pty.written.clear();
              final outcome = given(console, send: send);
              async.elapse(const Duration(milliseconds: 255));
              expect(pty.written, [pastedA]);
              // The second since the last key is over, the paste not drawn.
              async.elapse(const Duration(milliseconds: 30));
              expect(console.hasDraft, isTrue);
              pty.say(claudePromptBox('A'));
              async.elapse(const Duration(seconds: 3));
              expect(pty.written, [pastedA, if (send) '\r']);
              expect((outcome(), console.hasDraft), ((0, 1), !send));
            });
          });
        }

        test('is none five seconds after, erased before it was drawn', () {
          erased((async, console, pty) {
            console.terminal.onOutput!('a');
            console.terminal.onOutput!('\x7f');
            async.elapse(const Duration(milliseconds: 4900));
            expect(console.hasDraft, isTrue, reason: 'may be drawn yet');
            async.elapse(const Duration(milliseconds: 200));
            expect(console.hasDraft, isFalse);

            // Words seen, one more typed and all erased at once.
            console.terminal.onOutput!('ab');
            pty.say(claudePromptBox('ab'));
            async.flushMicrotasks();
            console.terminal.onOutput!('c');
            console.terminal.onOutput!('\x7f\x7f\x7f');
            pty.say(claudePromptBox());
            async.elapse(const Duration(milliseconds: 4900));
            expect(console.hasDraft, isTrue);
            async.elapse(const Duration(milliseconds: 200));
            expect(console.hasDraft, isFalse);
          });
        });

        test("is none under Claude Code's faint hint", () {
          erased((async, console, pty) {
            console.terminal.onOutput!('a');
            pty.say(claudePromptBox('a'));
            console.terminal.onOutput!('\x7f');
            pty.say(claudePromptBox('', 'Try "fix lint"'));
            async.elapse(const Duration(milliseconds: 1100));
            expect(console.hasDraft, isFalse);
          });
        });

        test('is one still while a key pressed after is not drawn', () {
          erased((async, console, pty) {
            console.terminal.onOutput!('a');
            async.elapse(const Duration(seconds: 5));
            expect(console.hasDraft, isTrue, reason: 'typed, not drawn');
            pty.say(claudePromptBox('a'));
            async.flushMicrotasks();
            console.terminal.onOutput!('\x7f');
            console.terminal.onOutput!('b');
            pty.say(claudePromptBox());
            async.elapse(const Duration(seconds: 5));
            expect(console.hasDraft, isTrue, reason: 'the second not drawn');
            pty.say(claudePromptBox('b'));
            async.elapse(const Duration(seconds: 5));
            expect(console.hasDraft, isTrue);
          });
        });

        test('is one still in a line with blanks, a line under it, in shell '
            'mode or with a question over it', () {
          for (final screen in [
            claudePromptBox('  '),
            claudePromptBox().replaceFirst('❯ ', '❯ \r\n  x'),
            claudePromptBox().replaceFirst('❯', '!'),
            claudeLimitMenu,
          ]) {
            erased((async, console, pty) {
              console.terminal.onOutput!('ab');
              pty.say(claudePromptBox('ab'));
              console.terminal.onOutput!('\x7f');
              pty.say(screen);
              async.elapse(const Duration(seconds: 5));
              expect(console.hasDraft, isTrue, reason: screen);
            });
          }
        });

        test('takes the suggestion put into the line without Enter', () {
          erased((async, console, pty) {
            given(console, send: false);
            async.elapse(const Duration(seconds: 2));
            expect(console.hasDraft, isTrue);
            pty.say(claudePromptBox('A'));
            console.terminal.onOutput!('\x7f');
            pty.say(claudePromptBox());
            async.elapse(const Duration(milliseconds: 1100));
            expect(console.hasDraft, isFalse);
          });
        });
      });

      test("not alone is the owner's own and goes on under a draft", () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          async.flushMicrotasks();
          final outcome = given(console);
          console.terminal.onOutput!('x');
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, ['x', pastedA, '\r']);
          expect(outcome(), (0, 1));
          console.dispose();
        });
      });

      test("a draft is the owner's key, Backspace among them, and goes with "
          "Enter, Ctrl+C and another conversation shown", () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          _started(async, world, console).say(claudePrompt);
          async.flushMicrotasks();

          expect(console.hasDraft, isFalse);
          for (final (key, clears) in [
            (() => console.terminal.keyInput(TerminalKey.enter), true),
            (() => console.terminal.onOutput!('\x03'), true),
            (() => console.follow('bbbbbbbb'), true),
            (() => console.terminal.onOutput!('\x1b[<35;10;5M'), false),
          ]) {
            console.terminal.keyInput(TerminalKey.backspace);
            expect(console.hasDraft, isTrue);
            key();
            expect(console.hasDraft, !clears);
          }
          console.dispose();
        });
      });

      // The first review of tasks 178 and 180: the paths below confirmed a
      // word that never went, or left one with no outcome.
      test('a dialog that stands drops a word alone, left in the line', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          expect(pty.written, [pastedA]);
          pty.say('\x1b[?2004l Allow?');
          async.flushMicrotasks();
          expect(outcome(), (0, 0), reason: 'the prompt may blink');
          async.elapse(const Duration(milliseconds: 300));
          expect(outcome(), (1, 0));
          expect(console.hasDraft, isTrue);
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA]);
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test('the window sends no Enter into a dialog that went quiet', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console);
          async.elapse(const Duration(milliseconds: 260));
          expect(pty.written, [pastedA]);
          pty.say('\x1b[?2004l Allow?');
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA]);
          expect(outcome(), (0, 0));

          // The prompt back, its Enter goes.
          pty.say('${claudePrompt}A');
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [pastedA, '\r']);
          expect(outcome(), (0, 1));
          console.dispose();
        });
      });

      test("the owner's Enter into a dialog answers it and drops what waits, "
          'left in the line', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console);
          async.elapse(const Duration(milliseconds: 260));
          pty.say('\x1b[?2004l Allow?');
          async.flushMicrotasks();
          console.terminal.keyInput(TerminalKey.enter);
          expect(pty.written, [pastedA, '\r']);
          expect(outcome(), (1, 0));
          expect(console.hasDraft, isTrue, reason: 'pasted, never sent');
          pty.say('${claudePrompt}A');
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, [
            pastedA,
            '\r',
          ], reason: 'no Enter of the window');
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test("the owner's Enter into a dialog drops a text not yet pasted", () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _up(async, world, console);
          pty.say('\x1b[?2004l Allow?');
          async.flushMicrotasks();

          final outcome = given(console);
          console.terminal.keyInput(TerminalKey.enter);
          expect(outcome(), (1, 0));
          expect(console.hasDraft, isFalse, reason: 'nothing pasted');
          pty.say(claudePrompt);
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, ['\r']);
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test('a viewer that ended drops what waits, its Enter never sent', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          pty.leave(code: 1);
          async.elapse(const Duration(seconds: 2));
          expect(console.state, isA<ConsoleAttachFailed>());
          expect(pty.written, [pastedA]);
          expect(outcome(), (1, 0));
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test("the owner's press drops a word alone before the helper says "
          'another conversation is shown', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, alone: true);
          // A move and the wheel are no press.
          console.terminal.onOutput!('\x1b[<35;4;2M\x1b[<64;4;2M');
          expect(outcome(), (0, 0));
          console.terminal.onOutput!('\x1b[<0;4;2M');
          pty.say('\x1b[?2004l List of conversations');
          async.elapse(const Duration(milliseconds: 100));
          console.terminal.onOutput!('\x1b[<0;4;3M');
          pty.say(claudePromptWith('B'));
          async.elapse(const Duration(milliseconds: 600));
          console.follow('bbbbbbbb');
          expect(pty.written, [
            '\x1b[<35;4;2M\x1b[<64;4;2M',
            '\x1b[<0;4;2M',
            '\x1b[<0;4;3M',
          ]);
          expect(outcome(), (1, 0));
          console.dispose();
        });
      });

      // Task 475: the key went in between the two, and the word was dropped.
      test('a word alone overtaken by a suggestion goes with it, a key of the '
          "owner's after both", () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final word = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          final suggestion = given(console, text: 'B');
          console.terminal.keyInput(TerminalKey.backspace);
          async.elapse(const Duration(seconds: 1));
          expect(pty.written, [pastedA, '\x1b[200~B\x1b[201~', '\r', '\x7f']);
          expect((word(), suggestion()), ((0, 1), (0, 1)));
          console.dispose();
        });
      });

      test('a paste overtaken by a text that never goes is dropped with it, '
          'and stays a draft', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final word = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          pty.say('\x1b[?2004l Allow?');
          final second = given(console, text: 'B');
          async.elapse(const Duration(seconds: 11));
          expect(pty.written, [pastedA]);
          expect((word(), second(), console.hasDraft), ((1, 0), (1, 0), true));
          console.dispose();
        });
      });

      test('Ctrl+C under the kitty keyboard protocol clears the line', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say('$claudePrompt\x1b[>5u');
          async.flushMicrotasks();

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          console.terminal.keyInput(TerminalKey.keyC, ctrl: true);
          expect(pty.written.last, '\x1b[99;5u');
          expect((outcome(), console.hasDraft), ((1, 0), false));
          console.dispose();
        });
      });

      test(
        "a launch's text is for the job it learned, not one shown later",
        () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _launch(async, world);
            unawaited(console.start(columns: 97, rows: 31));
            async.flushMicrotasks();
            final outcome = given(console);
            world.ptys.single
              ..say('backgrounded · ab12cd34\r\n')
              ..leave();
            async.flushMicrotasks();
            expect(console.showing, 'ab12cd34');

            console.follow('bbbbbbbb');
            world.ptys.last.say(claudePrompt);
            async.elapse(const Duration(seconds: 1));
            expect(outcome(), (1, 0));
            expect(world.ptys.last.written, isEmpty);
            console.dispose();
          });
        },
      );

      test('a word pasted, then a paste with no Enter, never went', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);

          final outcome = given(console, alone: true);
          async.elapse(const Duration(milliseconds: 260));
          expect(pty.written, [pastedA]);
          // A suggestion Command-clicked: pasted, no Enter.
          final draft = given(console, send: false, text: 'B');
          async.elapse(const Duration(milliseconds: 260));
          expect(pty.written, [pastedA, '\x1b[200~B\x1b[201~']);
          expect(outcome(), (1, 0));
          expect(draft(), (0, 1));
          expect(console.hasDraft, isTrue);
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test('keys in a dialog edit no line and leave no draft', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say('\x1b[?2004l Allow?');
          async.flushMicrotasks();
          console.terminal.keyInput(TerminalKey.arrowDown);
          console.terminal.keyInput(TerminalKey.enter);
          pty.say(claudePrompt);
          async.flushMicrotasks();
          expect(console.hasDraft, isFalse);
          console.dispose();
        });
      });

      test('keys in the list of conversations drop what waits, a send of To '
          'Do too', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);
          async.flushMicrotasks();

          // The tracker sends while the owner goes to the list and picks
          // another conversation.
          final outcome = given(console);
          console.terminal.keyInput(TerminalKey.arrowLeft);
          async.elapse(const Duration(milliseconds: 100));
          console.terminal.keyInput(TerminalKey.arrowLeft);
          pty.say('\x1b[?2004l List of conversations');
          async.flushMicrotasks();
          expect(outcome(), (0, 0), reason: 'keys in a line');
          console.terminal.keyInput(TerminalKey.arrowDown);
          expect(outcome(), (1, 0));
          console.terminal.keyInput(TerminalKey.enter);
          pty.say(claudePromptWith('B'));
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, ['\x1b[D', '\x1b[D', '\x1b[B', '\r']);
          console.follow('bbbbbbbb');
          expect(console.hasDraft, isFalse, reason: 'another conversation');
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test('a word queued in the list is not sent by the Enter that leaves '
          'it', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say('\x1b[?2004l List of conversations');
          async.flushMicrotasks();

          final outcome = given(console, alone: true);
          console.terminal.keyInput(TerminalKey.enter);
          expect(outcome(), (1, 0));
          pty.say(claudePromptWith('B'));
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, ['\r']);
          console.dispose();
          expect(outcome(), (1, 0), reason: 'once');
        });
      });

      test('a press in the list drops what waits', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _up(async, world, console);
          pty.say('\x1b[?2004l List of conversations');
          async.flushMicrotasks();

          final outcome = given(console);
          console.terminal.onOutput!('\x1b[<0;4;2M');
          expect(outcome(), (1, 0));
          console.dispose();
        });
      });

      test('a press in the prompt lets only a word alone go; another text '
          'goes on', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _console(async, world);
          final pty = _started(async, world, console);
          pty.say(claudePrompt);
          async.flushMicrotasks();

          final outcome = given(console);
          console.terminal.onOutput!('\x1b[<0;4;2M');
          async.elapse(const Duration(seconds: 2));
          expect(pty.written, ['\x1b[<0;4;2M', pastedA, '\r']);
          expect(outcome(), (0, 1));
          console.dispose();
        });
      });

      test(
        'a prompt that blinks off and on in two reads keeps a word alone',
        () {
          fakeAsync((async) {
            final world = FakeConsoleWorld();
            final console = _console(async, world);
            final pty = _started(async, world, console);
            pty.say(claudePrompt);
            async.flushMicrotasks();

            final outcome = given(console, alone: true);
            pty.say('\x1b[?2004l');
            async.flushMicrotasks();
            pty.say(claudePrompt);
            async.elapse(const Duration(seconds: 2));
            expect(pty.written, [pastedA, '\r']);
            expect(outcome(), (0, 1));
            console.dispose();
          });
        },
      );

      test("a launch's text is for the job it learns, not dropped by it", () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final console = _launch(async, world);
          final outcome = given(console);

          console.follow('cccccccc');
          expect(outcome(), (0, 0));
          console.follow('dddddddd');
          expect(outcome(), (1, 0));
          console.dispose();
        });
      });
    });

    test('a second text before the first is out takes its place', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _up(async, world, console);

        console.type('/rename first');
        console.type('/rename ooo');
        pty.say(claudePrompt);
        async.elapse(const Duration(seconds: 1));
        expect(pty.written, [pasted]);
        console.dispose();
      });
    });
  });

  group('letting a viewer go', () {
    test('a viewer that stays is hung up a second after Ctrl+Z and killed a '
        'second after that', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        ConsoleRelease? step;

        unawaited(console.release().then((released) => step = released));
        async.flushMicrotasks();

        expect(pty.written, ['\x1a']);
        expect(console.isLeaving, isTrue);
        async.elapse(const Duration(milliseconds: 999));
        expect(pty.signals, isEmpty);
        async.elapse(const Duration(milliseconds: 2));
        expect(pty.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(milliseconds: 998));
        expect(pty.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(milliseconds: 2));
        expect(pty.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        expect(step, ConsoleRelease.kill);
        expect(world.journal.last, 'console ttys010: released by kill');
        console.dispose();
      });
    });

    test('a viewer that leaves on Ctrl+Z is sent no signal', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
        final console = _console(async, world);
        final pty = _started(async, world, console);
        ConsoleRelease? step;

        unawaited(console.release().then((released) => step = released));
        async.elapse(const Duration(seconds: 3));

        expect(pty.signals, isEmpty);
        expect(step, ConsoleRelease.ctrlZ);
        expect(world.journal.last, 'console ttys010: released by ctrl-z');
        expect(
          console.state,
          isA<ConsoleLive>(),
          reason: 'a viewer let go is not one that closed by itself',
        );
        console.dispose();
      });
    });

    test('a viewer that leaves on the hang-up is not killed', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..leavesOnSignal = {ConsoleSignal.hangUp};
        final console = _console(async, world);
        final pty = _started(async, world, console);
        ConsoleRelease? step;

        unawaited(console.release().then((released) => step = released));
        async.elapse(const Duration(seconds: 3));

        expect(pty.signals, [ConsoleSignal.hangUp]);
        expect(step, ConsoleRelease.hangUp);
        expect(world.journal.last, 'console ttys010: released by hang-up');
        console.dispose();
      });
    });

    test('a viewer that leaves after the hang-up is not killed', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        ConsoleRelease? step;

        unawaited(console.release().then((released) => step = released));
        async.elapse(const Duration(milliseconds: 1500));
        pty.leave();
        async.elapse(const Duration(seconds: 2));

        expect(pty.signals, [ConsoleSignal.hangUp]);
        expect(step, ConsoleRelease.hangUp);
        console.dispose();
      });
    });

    test('under the kitty keyboard Ctrl+Z goes as CSI u', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()..leavesOnWrite = {'\x1b[122;5u'};
        final console = _console(async, world);
        final pty = _started(async, world, console);
        pty.say('\x1b[>1u');
        async.flushMicrotasks();

        unawaited(console.release());
        async.elapse(const Duration(seconds: 3));

        expect(pty.written, ['\x1b[122;5u']);
        expect(pty.signals, isEmpty);
        console.dispose();
      });
    });

    test('a viewer that has left is sent nothing at all', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        pty.leave();
        async.flushMicrotasks();
        ConsoleRelease? step;

        unawaited(console.release().then((released) => step = released));
        async.elapse(const Duration(seconds: 3));

        expect(step, ConsoleRelease.alreadyGone);
        expect(pty.written, isEmpty);
        expect(pty.signals, isEmpty);
        expect(world.journal, ['console aaaaaaaa: opened']);
        console.dispose();
      });
    });

    test('quitting hangs up a viewer that stays and sends no kill', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        ConsoleRelease? step;

        unawaited(
          console.release(quitting: true).then((released) => step = released),
        );
        async.elapse(const Duration(milliseconds: 1001));

        expect(step, ConsoleRelease.hangUp);
        expect(pty.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(seconds: 5));
        expect(pty.signals, [ConsoleSignal.hangUp]);
        console.dispose();
      });
    });

    test('quitting while a viewer waits on its Ctrl+Z stops it at the '
        'hang-up', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        unawaited(console.release());
        async.elapse(const Duration(milliseconds: 500));
        ConsoleRelease? step;

        unawaited(
          console.release(quitting: true).then((released) => step = released),
        );
        async.elapse(const Duration(milliseconds: 499));
        expect(step, isNull);
        async.elapse(const Duration(milliseconds: 2));

        expect(step, ConsoleRelease.hangUp);
        expect(pty.written, ['\x1a']);
        async.elapse(const Duration(seconds: 5));
        expect(pty.signals, [ConsoleSignal.hangUp]);
        console.dispose();
      });
    });

    test('quitting while a hung-up viewer waits stops before the kill', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);
        unawaited(console.release());
        async.elapse(const Duration(milliseconds: 1500));
        ConsoleRelease? step;

        unawaited(
          console.release(quitting: true).then((released) => step = released),
        );
        async.elapse(const Duration(milliseconds: 501));

        expect(step, ConsoleRelease.hangUp);
        async.elapse(const Duration(seconds: 5));
        expect(pty.signals, [ConsoleSignal.hangUp]);
        expect(world.journal.last, 'console ttys010: released by hang-up');
        console.dispose();
      });
    });

    test('a viewer is let go once however often it is asked', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        final pty = _started(async, world, console);

        unawaited(console.release());
        async.elapse(const Duration(milliseconds: 500));
        unawaited(console.release());
        async.elapse(const Duration(seconds: 3));

        expect(pty.written, ['\x1a']);
        expect(pty.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        console.dispose();
      });
    });

    test('a console let go before claude is found starts no viewer', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _console(async, world);
        unawaited(console.start(columns: 97, rows: 31));
        ConsoleRelease? step;

        unawaited(console.release().then((released) => step = released));
        async.elapse(const Duration(seconds: 1));

        expect(step, ConsoleRelease.alreadyGone);
        expect(world.spawns, isEmpty);
        expect(console.state, isA<ConsoleStarting>());
        console.dispose();
      });
    });

    test('a console let go while its pty is made lets the viewer go once '
        'there is one', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..spawnTakes = const Duration(milliseconds: 200);
        final console = _console(async, world);
        unawaited(console.start(columns: 97, rows: 31));
        async.flushMicrotasks();

        unawaited(console.release());
        async.elapse(const Duration(milliseconds: 200));

        final pty = world.ptys.single;
        expect(pty.written, ['\x1a']);
        async.elapse(const Duration(milliseconds: 2001));
        expect(pty.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        expect(console.state, isA<ConsoleStarting>());
        expect(world.journal, isNot(contains('console aaaaaaaa: opened')));
        console.dispose();
      });
    });

    test('a console disposed while its pty is made still lets the viewer go '
        'and reads the pty to its end', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..spawnTakes = const Duration(milliseconds: 200);
        final console = _console(async, world);
        unawaited(console.start(columns: 97, rows: 31));
        async.flushMicrotasks();

        // As the conductor does with a console it lets go before its pty.
        unawaited(console.release());
        console.dispose();
        async.elapse(const Duration(milliseconds: 200));

        final pty = world.ptys.single;
        expect(pty.isRead, isTrue, reason: 'unread output holds the pty open');
        pty.say('still drawing');
        expect(pty.written, ['\x1a']);
        async.elapse(const Duration(milliseconds: 2001));
        expect(pty.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        expect(world.journal, contains('console aaaaaaaa: released by kill'));
      });
    });

    test('a console disposed while its pty is made is told nothing of its '
        'failing', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..spawnTakes = const Duration(milliseconds: 200)
          ..spawnThrows = true;
        final console = _console(async, world);
        unawaited(console.start(columns: 97, rows: 31));
        async.flushMicrotasks();

        unawaited(console.release());
        console.dispose();
        async.elapse(const Duration(milliseconds: 200));

        expect(console.state, isA<ConsoleStarting>());
        expect(world.journal, [
          'console: /Users/owner/.local/bin/claude attach aaaaaaaa did not '
              'start: forkpty failed',
          'console aaaaaaaa: failed',
        ]);
      });
    });
  });

  test('a viewer that leaves by itself closes the console', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world);
      final pty = _started(async, world, console);
      var told = 0;
      console.addListener(() => told++);

      pty.leave();
      async.flushMicrotasks();

      expect(console.state, isA<ConsoleClosed>());
      expect(told, 1);
      expect(world.journal, ['console aaaaaaaa: opened']);
      console.dispose();
    });
  });

  /// `claude attach` exits with 1 when it cannot wake the job (a folder
  /// not trusted) and with 0 when the viewer leaves the usual way: Claude
  /// Code 2.1.332, `qr(v.outcome==="error"?1:0)` and the wake's `qr(1)`.
  test('a viewer that ends with a code other than 0 keeps its words', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world);
      final pty = _started(async, world, console);

      pty.say("Couldn't wake aaaaaaaa \u2014 Workspace not trusted.");
      pty.leave(code: 1);
      async.flushMicrotasks();

      expect(
        console.state,
        isA<ConsoleAttachFailed>().having((s) => s.code, 'code', 1),
      );
      expect(
        console.terminal.buffer.lines[0].getText(),
        "Couldn't wake aaaaaaaa \u2014 Workspace not trusted.",
      );
      expect(world.journal, [
        'console aaaaaaaa: opened',
        'console aaaaaaaa: failed code 1',
      ]);
      console.dispose();
    });
  });

  test('a viewer ended by a signal closes the console', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world);
      final pty = _started(async, world, console);

      pty.leave(signal: 15);
      async.flushMicrotasks();

      expect(console.state, isA<ConsoleClosed>());
      console.dispose();
    });
  });

  test('what the viewer draws reaches the terminal and the keys reach the '
      'viewer', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world);
      final pty = _started(async, world, console);

      pty.say('saqlume console');
      async.flushMicrotasks();
      console.terminal.textInput('x');

      expect(console.terminal.buffer.lines[0].getText(), 'saqlume console');
      expect(pty.written, ['x']);
      console.dispose();
    });
  });

  test('the journal hears the conversation name once for every change', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world);
      final pty = _started(async, world, console);

      pty
        ..say('\x1b]0;✳ Panel rows\x07')
        ..say('\x1b]0;⠂ Panel rows\x07')
        ..say('\x1b]0;✳ Panel rows\x07')
        ..say('\x1b]0;✳ Banner\x07');
      async.flushMicrotasks();

      expect(world.journal.skip(1), [
        'console aaaaaaaa: title Panel rows',
        'console aaaaaaaa: title Banner',
      ]);
      console.dispose();
    });
  });

  test('the clipboard is never read to the viewer', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final console = _console(async, world);
      final pty = _started(async, world, console);

      pty.say('\x1b]52;c;?\x07');
      async.flushMicrotasks();

      expect(pty.written, isEmpty);
      expect(console.terminal.onClipboardQuery, isNotNull);
      console.dispose();
    });
  });

  test('colour questions are answered with no view, in the app brightness', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld()..brightness = Brightness.dark;
      final console = _console(async, world);
      final pty = _started(async, world, console);

      pty
        ..say('\x1b]11;?\x1b\\')
        ..say('\x1b[?996n');
      async.flushMicrotasks();
      world.brightness = Brightness.light;
      pty
        ..say('\x1b]10;?\x1b\\')
        ..say('\x1b[?996n');
      async.flushMicrotasks();

      expect(pty.written, [
        '\x1b]11;rgb:1212/1313/1414\x1b\\',
        '\x1b[?997;1n',
        '\x1b]10;rgb:2020/2020/2020\x1b\\',
        '\x1b[?997;2n',
      ]);
      console.dispose();
    });
  });

  test('following another job reads its folder for the links', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld()
        ..folders = {
          'aaaaaaaa': '/Users/owner/work/panel',
          'bbbbbbbb': '/Users/owner/work/banner',
        };
      final console = _console(async, world);
      _up(async, world, console);
      expect(
        (console.showing, console.folder),
        ('aaaaaaaa', '/Users/owner/work/panel'),
      );

      console.follow('bbbbbbbb');
      async.flushMicrotasks();
      expect(
        (console.showing, console.folder),
        ('bbbbbbbb', '/Users/owner/work/banner'),
      );

      console.follow(null);
      async.flushMicrotasks();
      expect(
        (console.showing, console.folder),
        (null, '/Users/owner/work/panel'),
        reason: 'in the list, links are read from the job it was opened on',
      );
      console.dispose();
    });
  });

  /// A conversation that went into a worktree by `cd` while its console was
  /// open kept the checkout for its links, and a folder it wrote from the
  /// worktree did not open (the owner, 2026-11-13).
  test('the folder for the links is read again while the console is open', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld()
        ..viewerPoll = const Duration(seconds: 1)
        ..folders = {'aaaaaaaa': '/Users/owner/work/panel'};
      final console = _console(async, world);
      _started(async, world, console);
      expect(console.folder, '/Users/owner/work/panel');

      world.folders['aaaaaaaa'] = '/Users/owner/work/panel/.claude/worktrees/w';
      async.elapse(const Duration(seconds: 1));
      expect(console.folder, '/Users/owner/work/panel/.claude/worktrees/w');

      world.folders['aaaaaaaa'] = '/Users/owner/work/panel';
      async.elapse(const Duration(seconds: 1));
      expect(console.folder, '/Users/owner/work/panel', reason: 'and back');
      console.dispose();
    });
  });

  group('a launch', () {
    test('is named in the journal by the last part of its folder', () {
      final world = FakeConsoleWorld();
      ConsoleSession made(String folder) {
        final console = ConsoleSession.launch(
          launch: LaunchRequest(folder: folder, storage: ''),
          runtime: world.runtime(),
        );
        addTearDown(console.dispose);
        return console;
      }

      final viewer = ConsoleSession(job: 'aaaaaaaa', runtime: world.runtime());
      addTearDown(viewer.dispose);

      expect(made('/Users/owner/work/panel/').name, 'launch panel');
      expect(made('/').name, 'launch /');
      expect(
        (viewer.name, viewer.launch, viewer.isLaunching),
        ('aaaaaaaa', null, false),
      );
    });

    test('runs claude --bg in its folder under its login and asks no '
        'terminal', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        expect(
          (console.job, console.isLaunching, console.name, console.folder),
          (null, true, 'launch panel', '/Users/owner/work/panel'),
        );

        _started(async, world, console);
        async.elapse(const Duration(seconds: 1));

        final spawn = world.spawns.single;
        expect(spawn.executable, '/Users/owner/.local/bin/claude');
        expect(spawn.arguments, ['--bg']);
        expect(spawn.workingDirectory, '/Users/owner/work/panel');
        expect(spawn.environment, {
          ...world.runtime().environment,
          'CLAUDE_SECURESTORAGE_CONFIG_DIR': '/Users/owner/.claude-auth-1',
        });
        expect((spawn.columns, spawn.rows), (97, 31));
        expect(console.launch, _request);
        expect((console.showing, console.tty), (null, null));
        expect(world.askedTerminals, isEmpty);
        expect(console.startedAt, _start);
        expect(world.journal, ['launch panel: started']);
        console.dispose();
      });
    });

    test('that says its job becomes the viewer of that job', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        var told = 0;
        console.addListener(() => told++);

        async.elapse(const Duration(seconds: 5));
        launch
          ..say('backgrounded · \x1b[36mab12cd34\x1b[39m · panel\r\n')
          ..leave();
        async.flushMicrotasks();

        expect(world.spawns, hasLength(2));
        final attach = world.spawns.last;
        expect(attach.executable, '/Users/owner/.local/bin/claude');
        expect(attach.arguments, ['attach', 'ab12cd34']);
        expect(attach.workingDirectory, '/Users/owner');
        expect(attach.environment, world.runtime().environment);
        expect((attach.columns, attach.rows), (97, 31));
        expect(
          (console.job, console.showing, console.isLaunching, console.name),
          ('ab12cd34', 'ab12cd34', false, 'ab12cd34'),
        );
        expect(console.state, isA<ConsoleLive>());
        expect(console.startedAt, _start.add(const Duration(seconds: 5)));
        expect(console.tty, 'ttys011');
        expect(world.askedTerminals, [4243]);
        expect(console.folder, '/Users/owner/work/panel');
        expect(told, greaterThan(0));
        expect(world.journal, [
          'launch panel: started',
          'launch panel: backgrounded ab12cd34',
          'console ab12cd34: opened',
        ]);

        console.terminal.textInput('x');
        expect(world.ptys.last.written, ['x']);
        expect(launch.written, isEmpty);
        console.dispose();
      });
    });

    test('hands the viewer a clean screen', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        final terminal = console.terminal;
        // The trust screen: the alternate screen, kitty's flags, bracketed
        // paste, the mouse and focus reports, and a word selected on it.
        launch.say(
          '\x1b[?1049h\x1b[>5u\x1b[?2004h\x1b[?1003h\x1b[?1004h'
          'Trust this folder?\r\n',
        );
        async.flushMicrotasks();
        console.controller.setSelection(
          terminal.buffer.createAnchor(0, 0),
          terminal.buffer.createAnchor(5, 0),
        );
        expect(terminal.kittyKeyboardMode, 5);

        launch
          ..say('backgrounded · ab12cd34\r\n')
          // Cut off inside a title.
          ..say('\x1b]0;✳ pan')
          ..leave();
        async.flushMicrotasks();
        world.ptys.last.say('viewer');
        async.flushMicrotasks();

        expect(terminal.buffer.getText().trim(), 'viewer');
        expect(terminal.isUsingAltBuffer, isFalse);
        expect(terminal.kittyKeyboardMode, 0);
        expect(terminal.bracketedPasteMode, isFalse);
        expect(terminal.mouseMode, MouseMode.none);
        expect(terminal.reportFocusMode, isFalse);
        expect(console.controller.selection, isNull);
        console.dispose();
      });
    });

    test('finds its job in output that comes after the exit', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);

        launch.leave(endsOutput: false);
        async.flushMicrotasks();
        launch.say('backgrounded · ab12cd34');
        async.elapse(const Duration(milliseconds: 500));
        expect(world.spawns, hasLength(1), reason: 'its output goes on');

        launch.endOutput();
        async.flushMicrotasks();

        expect(world.spawns.last.arguments, ['attach', 'ab12cd34']);
        console.dispose();
      });
    });

    test('whose output never ends is over a second after the exit', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);

        launch
          ..say('backgrounded · ab12cd34')
          ..leave(endsOutput: false);
        async.elapse(const Duration(milliseconds: 999));
        expect(world.spawns, hasLength(1));

        async.elapse(const Duration(milliseconds: 2));

        expect(world.spawns.last.arguments, ['attach', 'ab12cd34']);
        expect(
          launch.isRead,
          isFalse,
          reason: 'what it says later is nobody’s',
        );
        console.dispose();
      });
    });

    test('that exits 1 fails with its code, keeps its screen and journals '
        'none of it', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);

        launch
          ..say('\x1b]0;✳ /Users/owner/work/panel\x07')
          ..say('Trust /Users/owner/work/panel?\r\n')
          ..say('backgrounded · ab12cd34')
          ..leave(code: 1);
        async.flushMicrotasks();

        expect(
          console.state,
          isA<ConsoleLaunchFailed>()
              .having((s) => s.code, 'code', 1)
              .having((s) => s.signal, 'signal', null),
        );
        expect(world.spawns, hasLength(1));
        expect((console.job, console.isLaunching), (null, true));
        expect(
          console.terminal.buffer.lines[0].getText(),
          'Trust /Users/owner/work/panel?',
        );
        expect(world.journal, [
          'launch panel: started',
          'launch panel: failed code 1',
        ]);
        console.dispose();
      });
    });

    test('that exits 0 without a job fails with code 0', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);

        launch
          ..say('backgrounded · ab12cd345')
          ..leave();
        async.flushMicrotasks();

        expect(
          console.state,
          isA<ConsoleLaunchFailed>()
              .having((s) => s.code, 'code', 0)
              .having((s) => s.signal, 'signal', null),
        );
        expect(world.spawns, hasLength(1));
        expect(world.journal.last, 'launch panel: failed no job');
        console.dispose();
      });
    });

    test('ended by a signal fails with the signal', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);

        launch.leave(signal: 9);
        async.flushMicrotasks();

        expect(
          console.state,
          isA<ConsoleLaunchFailed>()
              .having((s) => s.code, 'code', null)
              .having((s) => s.signal, 'signal', 9),
        );
        expect(world.journal.last, 'launch panel: failed signal 9');
        console.dispose();
      });
    });

    test('whose exit could not be read fails with neither', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);

        launch.leave(code: null);
        async.flushMicrotasks();

        expect(
          console.state,
          isA<ConsoleLaunchFailed>()
              .having((s) => s.code, 'code', null)
              .having((s) => s.signal, 'signal', null),
        );
        expect(world.journal.last, 'launch panel: failed');
        console.dispose();
      });
    });

    test('with no claude says so and starts nothing', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld(claude: null);
        final console = _launch(async, world);

        unawaited(console.start(columns: 97, rows: 31));
        async.flushMicrotasks();

        expect(
          console.state,
          isA<ConsoleFailed>().having(
            (s) => s.why,
            'why',
            ConsoleFailure.noClaude,
          ),
        );
        expect(world.spawns, isEmpty);
        expect(world.journal, [
          'console: no claude in ~/.local/bin or in /bin/zsh',
        ]);
        console.dispose();
      });
    });

    test('whose pty does not start, as in a folder gone from the disk, says '
        'so', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()..spawnThrows = true;
        final console = _launch(async, world);

        unawaited(console.start(columns: 97, rows: 31));
        async.flushMicrotasks();

        expect(
          console.state,
          isA<ConsoleFailed>().having(
            (s) => s.why,
            'why',
            ConsoleFailure.didNotStart,
          ),
        );
        expect(world.spawns.single.arguments, ['--bg']);
        expect(world.journal, [
          'console: /Users/owner/.local/bin/claude --bg did not start: '
              'forkpty failed',
          'launch panel: failed',
        ]);
        console.dispose();
      });
    });

    test('let go is hung up, then killed, and sent no Ctrl+Z', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        // The trust screen's keyboard: kitty's flags, as 2.1.302 sets them.
        launch.say('\x1b[>5u');
        async.flushMicrotasks();
        ConsoleRelease? step;

        unawaited(console.release().then((released) => step = released));
        async.flushMicrotasks();
        expect(launch.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(milliseconds: 999));
        expect(launch.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(milliseconds: 2));

        expect(launch.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        expect(launch.written, isEmpty);
        expect(step, ConsoleRelease.kill);
        expect(world.journal, [
          'launch panel: started',
          'launch panel: let go',
          'console launch panel: released by kill',
        ]);
        console.dispose();
      });
    });

    test('let go at quit is hung up and sent nothing more', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        ConsoleRelease? step;

        unawaited(
          console.release(quitting: true).then((released) => step = released),
        );
        async.flushMicrotasks();
        expect(step, ConsoleRelease.hangUp);
        async.elapse(const Duration(seconds: 3));

        expect(launch.signals, [ConsoleSignal.hangUp]);
        expect(launch.written, isEmpty);
        console.dispose();
      });
    });

    test('let go while its pty is made is hung up once there is one', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..spawnTakes = const Duration(milliseconds: 100);
        final console = _launch(async, world);
        unawaited(console.start(columns: 97, rows: 31));
        async.flushMicrotasks();

        unawaited(console.release());
        async.elapse(const Duration(milliseconds: 100));
        final launch = world.ptys.single;
        expect(launch.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(milliseconds: 1001));

        expect(launch.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        expect(launch.written, isEmpty);
        console.dispose();
      });
    });

    test('let go while its viewer is made lets the viewer go once there is '
        'one', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        world.spawnTakes = const Duration(milliseconds: 100);
        launch
          ..say('backgrounded · ab12cd34')
          ..leave();
        async.flushMicrotasks();
        expect(
          (world.spawns.length, world.ptys.length),
          (2, 1),
          reason: 'the viewer is being made',
        );

        unawaited(console.release());
        async.elapse(const Duration(milliseconds: 100));

        final viewer = world.ptys.last;
        expect(viewer.written, ['\x1a']);
        async.elapse(const Duration(milliseconds: 999));
        expect(viewer.signals, isEmpty);
        async.elapse(const Duration(milliseconds: 2));
        expect(viewer.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(milliseconds: 998));
        expect(viewer.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(milliseconds: 2));
        expect(viewer.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        expect(launch.signals, isEmpty);
        expect(world.journal, isNot(contains('console ab12cd34: opened')));
        console.dispose();
      });
    });

    test('let go after it exited is sent nothing and attaches to nothing', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        launch
          ..say('backgrounded · ab12cd34')
          ..leave(endsOutput: false);
        async.flushMicrotasks();
        ConsoleRelease? step;

        unawaited(console.release().then((released) => step = released));
        async.elapse(const Duration(seconds: 3));

        expect(step, ConsoleRelease.alreadyGone);
        expect(launch.signals, isEmpty);
        expect(launch.written, isEmpty);
        expect(world.spawns, hasLength(1));
        expect(world.journal, [
          'launch panel: started',
          'launch panel: let go',
        ]);
        console.dispose();
      });
    });
  });

  // «Закрыть» under a launch that goes on (task 289): `claude --bg` is hung
  // up, then killed, as a launch let go is, but its output is read to the
  // end: a job it says it started is the launch's, and no viewer opens on
  // it.
  group('a launch closed', () {
    test('is hung up, then killed, and ends closed with no job', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        launch.say('Trust this folder?\r\n');
        async.flushMicrotasks();

        console.cancel();
        async.flushMicrotasks();
        expect(console.isCancelled, isTrue);
        expect(console.isLeaving, isFalse, reason: 'it reads on');
        expect(launch.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(milliseconds: 1001));
        expect(launch.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        expect(launch.written, isEmpty);

        launch.leave(signal: 9);
        async.flushMicrotasks();
        expect(console.state, isA<ConsoleClosed>());
        expect((console.job, world.spawns.length), (null, 1));
        expect(world.journal, [
          'launch panel: started',
          'launch panel: closed',
          'console launch panel: released by kill',
          'launch panel: closed with no job',
        ]);
        console.dispose();
      });
    });

    test('that says its job keeps it and opens no viewer', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        launch.say('backgrounded · ab12cd');
        async.flushMicrotasks();

        console.cancel();
        launch.leave(signal: 1, endsOutput: false);
        async.flushMicrotasks();
        launch
          ..say('34\r\n')
          ..endOutput();
        async.flushMicrotasks();

        expect(console.job, 'ab12cd34');
        expect(console.isLaunching, isFalse);
        expect(console.state, isA<ConsoleClosed>());
        expect(world.spawns, hasLength(1), reason: 'no viewer');
        expect(world.journal, [
          'launch panel: started',
          'launch panel: closed',
          'console launch panel: released by hang-up',
          'launch panel: closed, backgrounded ab12cd34',
        ]);
        console.dispose();
      });
    });

    test('after it exited is sent nothing and keeps the job it said', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);
        launch
          ..say('backgrounded · ab12cd34')
          ..leave(endsOutput: false);
        async.flushMicrotasks();

        console.cancel();
        async.elapse(const Duration(seconds: 3));

        expect(launch.signals, isEmpty);
        expect(console.job, 'ab12cd34');
        expect(console.state, isA<ConsoleClosed>());
        expect(world.spawns, hasLength(1));
        console.dispose();
      });
    });

    test('before claude is found runs nothing', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        unawaited(console.start(columns: 97, rows: 31));

        console.cancel();
        async.elapse(const Duration(seconds: 3));

        expect(world.spawns, isEmpty);
        expect(console.state, isA<ConsoleClosed>());
        console.dispose();
      });
    });

    test('while its pty is made is hung up once there is one', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..spawnTakes = const Duration(milliseconds: 100)
          ..leavesOnSignal = {ConsoleSignal.hangUp};
        final console = _launch(async, world);
        unawaited(console.start(columns: 97, rows: 31));
        async.flushMicrotasks();

        console.cancel();
        async.elapse(const Duration(milliseconds: 100));
        final launch = world.ptys.single;
        expect(launch.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(seconds: 2));

        expect(console.state, isA<ConsoleClosed>());
        expect(world.spawns, hasLength(1));
        console.dispose();
      });
    });

    test('is closed once, and a viewer is not closed at all', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final console = _launch(async, world);
        final launch = _started(async, world, console);

        console
          ..cancel()
          ..cancel();
        async.flushMicrotasks();
        expect(launch.signals, [ConsoleSignal.hangUp]);

        final viewer = _console(async, world);
        final pty = _started(async, world, viewer);
        viewer.cancel();
        async.flushMicrotasks();
        expect(viewer.isCancelled, isFalse);
        expect(pty.signals, isEmpty);
        viewer.dispose();
        console.dispose();
      });
    });
  });

  group('flutter_pty2 as a console pty', () {
    test('split UTF-8 comes out whole and broken bytes as replacements', () {
      fakeAsync((async) {
        final session = _Session();
        final pty = consolePtyOf(session);
        final text = <String>[];
        pty.text.listen(text.add);

        session
          ..say([0xd0])
          ..say([0xbf, 0xd1, 0x80, 0xf0, 0x9f])
          ..say([0x91, 0x8d, 0xff]);
        async.flushMicrotasks();

        expect(text.join(), 'пр\u{1F44D}�');
      });
    });

    test('signals go to the viewer group and none after it exited', () {
      fakeAsync((async) {
        final session = _Session();
        final pty = consolePtyOf(session);

        pty
          ..signal(ConsoleSignal.hangUp)
          ..signal(ConsoleSignal.kill);
        session.exit();
        async.flushMicrotasks();
        pty
          ..signal(ConsoleSignal.hangUp)
          ..write('x')
          ..resize(100, 30);

        expect(session.signals, [
          (PosixSignal.hup, PosixSignalTarget.shellProcessGroup),
          (PosixSignal.kill, PosixSignalTarget.shellProcessGroup),
        ]);
        expect(session.written, isEmpty);
        expect(session.sizes, isEmpty);
        expect(pty.hasExited, isTrue);
        expect(pty.pid, 4242, reason: 'the pid is read once, while it is good');
      });
    });

    test('keys and sizes reach the session while the viewer is there', () {
      fakeAsync((async) {
        final session = _Session();
        final pty = consolePtyOf(session);

        pty
          ..write('п')
          ..resize(120, 40);
        async.flushMicrotasks();

        expect(session.written, [
          [0xd0, 0xbf],
        ]);
        expect(session.sizes.single.columns, 120);
        expect(session.sizes.single.rows, 40);
      });
    });

    test('the session is closed once all of its output is in', () {
      fakeAsync((async) {
        final session = _Session();
        consolePtyOf(session);

        session.exit();
        async.flushMicrotasks();
        expect(session.closed, isFalse);
        session.finish();
        async.flushMicrotasks();

        expect(session.closed, isTrue);
      });
    });

    /// What a launch's line says: the code, or the signal, and neither while
    /// the program runs.
    test('the exit says its code or its signal once the viewer has left', () {
      fakeAsync((async) {
        final coded = _Session();
        final codedPty = consolePtyOf(coded);
        final signalled = _Session();
        final signalledPty = consolePtyOf(signalled);
        expect((codedPty.exitCode, codedPty.exitSignal), (null, null));

        coded.exit(const PtyExitCode(3));
        signalled.exit(const PtySignalExit(9));
        async.flushMicrotasks();

        expect((codedPty.exitCode, codedPty.exitSignal), (3, null));
        expect((signalledPty.exitCode, signalledPty.exitSignal), (null, 9));
      });
    });

    test('the code is there by the time the exit is heard', () {
      fakeAsync((async) {
        final session = _Session();
        final pty = consolePtyOf(session);
        final heard = <(int?, int?)>[];
        unawaited(
          pty.exited.then((_) => heard.add((pty.exitCode, pty.exitSignal))),
        );

        session.exit(const PtyExitCode(1));
        async.flushMicrotasks();

        expect(heard, [(1, null)]);
      });
    });

    test('an exit that could not be read says neither', () {
      fakeAsync((async) {
        final session = _Session();
        final pty = consolePtyOf(session);

        session.exitUnread();
        async.flushMicrotasks();

        expect(pty.hasExited, isTrue);
        expect((pty.exitCode, pty.exitSignal), (null, null));
      });
    });
  });

  group('the fake pty of the cases', () {
    test('leaves with a code, or with a signal', () {
      final coded = FakeConsolePty(pid: 1)..leave(code: 3);
      final signalled = FakeConsolePty(pid: 2)..leave(signal: 9);
      final plain = FakeConsolePty(pid: 3)..leave();
      final running = FakeConsolePty(pid: 4);

      expect((coded.exitCode, coded.exitSignal), (3, null));
      expect((signalled.exitCode, signalled.exitSignal), (null, 9));
      expect((plain.exitCode, plain.exitSignal), (0, null));
      expect((running.exitCode, running.exitSignal), (null, null));
    });

    /// The last of a launch's output may come after its exit, or never.
    test('can go on saying things after it left', () async {
      final pty = FakeConsolePty(pid: 1);
      final text = <String>[];
      var ended = false;
      pty.text.listen(text.add, onDone: () => ended = true);

      pty
        ..say('a')
        ..leave(code: 1, endsOutput: false)
        ..say('b');
      await pumpEventQueue();
      expect(pty.hasExited, isTrue);
      expect(ended, isFalse);

      pty.endOutput();
      await pumpEventQueue();

      expect(text, ['a', 'b']);
      expect(ended, isTrue);
    });
  });
}

/// A flutter_pty2 session with no process: the pid throws once it is
/// closed, as the real one's does.
final class _Session implements PtySession {
  late final _output = StreamController<Uint8List>();
  late final _processExit = Completer<PtyExit>();
  late final _done = Completer<PtyExit>();
  final signals = <(PosixSignal, PosixSignalTarget)>[];
  final written = <List<int>>[];
  final sizes = <PtySize>[];
  var closed = false;

  void say(List<int> bytes) => _output.add(Uint8List.fromList(bytes));
  void exit([PtyExit exit = const PtyExitCode(0)]) =>
      _processExit.complete(exit);

  /// flutter_pty2 could not tell how the process ended.
  void exitUnread() => _processExit.completeError(const PtyClosedException());

  void finish() {
    unawaited(_output.close());
    _done.complete(const PtyExitCode(0));
  }

  @override
  int get pid => closed ? throw const PtyClosedException() : 4242;

  @override
  PtyCapabilities get capabilities => throw UnimplementedError();

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  PtyInput get input => _Input(written);

  @override
  Future<PtyExit> get processExit => _processExit.future;

  @override
  Future<PtyExit> get done => _done.future;

  @override
  void resize(PtySize size) => sizes.add(size);

  @override
  void kill() => throw UnimplementedError('the console never kills by pid');

  @override
  void sendSignal(
    PosixSignal signal, {
    PosixSignalTarget target = PosixSignalTarget.foregroundProcessGroup,
  }) => signals.add((signal, target));

  @override
  Future<void> close() async => closed = true;
}

final class _Input implements PtyInput {
  _Input(this._written);
  final List<List<int>> _written;

  @override
  Future<void> write(Uint8List data) async => _written.add(data.toList());

  @override
  PtyWriteResult tryWrite(Uint8List data) {
    _written.add(data.toList());
    return PtyWriteResult.accepted;
  }

  @override
  Future<void> flush() async {}
}
