import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/bottom_terminal.dart';
import 'package:saqlume/console/codex_draft.dart';
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/console_pty.dart';
import 'package:saqlume/console/console_session.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/job_removal.dart';
import 'package:saqlume/console/owner_sends.dart';
import 'package:saqlume/console/saqlume_run_bin.dart';
import 'package:saqlume/console/shell_terminal.dart';
import 'package:saqlume/console/terminal_screen.dart';
import 'package:saqlume/core/model/agent_session.dart';

import '../support/claude_screens.dart';
import '../support/codex_editor.dart';
import '../support/fake_console_pty.dart';
import '../support/linux_helper_elsewhere.dart';

final _start = DateTime.utc(2026, 10, 17, 9);

ConsoleConductor _conductor(
  FakeAsync async,
  FakeConsoleWorld world, {
  int limit = 10,
  ValueNotifier<int>? keptOpen,
  bool Function(ConsoleSession console)? holds,
}) => ConsoleConductor(
  runtime: world.runtime(clock: () => _start.add(async.elapsed)),
  keptOpen: keptOpen ?? ValueNotifier(limit),
  holds: holds,
);

/// [job] opened and its viewer started.
ConsoleSession _open(FakeAsync async, ConsoleConductor conductor, String job) {
  final console = conductor.open(job);
  async.flushMicrotasks();
  return console;
}

/// The row of a background job, on the terminal of the viewer that shows it.
AgentSession _jobRow(String job, {String? tty}) => AgentSession(
  id: 'job-$job',
  vendor: AgentVendor.claude,
  state: AgentSessionState.working,
  stateName: 'working',
  cwdBasename: 'saqlume',
  tty: tty,
  jobId: job,
);

/// The row of a viewer in its list of conversations.
AgentSession _listRow(String tty) => ViewerSession(
  id: 'viewer-$tty',
  vendor: AgentVendor.claude,
  name: 'claude attach',
  pid: 4242,
  startedAt: _start,
  tty: tty,
  cwd: '~',
  cwdBasename: '~',
  inConversation: false,
).asRow;

/// What the host's mirror is told.
Matcher _mirror(Object ttys, String? shown) =>
    isA<({List<String> ttys, String? shown})>()
        .having((mirror) => mirror.ttys, 'ttys', ttys)
        .having((mirror) => mirror.shown, 'shown', shown);

String _job(int n) => n.toRadixString(16).padLeft(8, '0');

const _panel = LaunchRequest(
  folder: '/Users/owner/work/panel',
  storage: '/Users/owner/.claude-auth-1',
);

/// [conductor] launching in the panel folder, its `claude --bg` started.
ConsoleSession _launch(FakeAsync async, ConsoleConductor conductor) {
  final console = conductor.launch(_panel);
  async.flushMicrotasks();
  return console;
}

void main() {
  test('a conversation starts in a console of its own and the centre shows '
      'it', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);

      final console = _open(async, conductor, 'aaaaaaaa');

      expect(world.spawns.single.arguments, ['attach', 'aaaaaaaa']);
      expect(conductor.shown, same(console));
      expect(conductor.consoles, [console]);
      expect(conductor.terminals, _mirror(['ttys010'], 'ttys010'));
      expect(conductor.consoleOf('ttys010'), same(console));
      expect(conductor.consoleShowing('aaaaaaaa'), same(console));
      expect(world.journal, [
        'console aaaaaaaa: shown',
        'console aaaaaaaa: opened',
      ]);
    });
  });

  test('another conversation opens beside the one there, which lives on '
      'hidden', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final first = _open(async, conductor, 'aaaaaaaa');

      final second = _open(async, conductor, 'bbbbbbbb');
      final third = _open(async, conductor, 'cccccccc');
      async.elapse(const Duration(seconds: 3));

      expect(conductor.consoles, [first, second, third]);
      expect(conductor.shown, same(third));
      expect(world.ptys.map((pty) => pty.written), everyElement(isEmpty));
      expect(
        conductor.terminals,
        _mirror(['ttys010', 'ttys011', 'ttys012'], 'ttys012'),
      );

      expect(conductor.open('aaaaaaaa'), same(first));
      expect(world.spawns, hasLength(3), reason: 'shown again, not restarted');
      expect(
        world.journal.where(
          (line) => line.endsWith('shown') || line.endsWith('hidden'),
        ),
        [
          'console aaaaaaaa: shown',
          'console aaaaaaaa: hidden',
          'console bbbbbbbb: shown',
          'console bbbbbbbb: hidden',
          'console cccccccc: shown',
          'console cccccccc: hidden',
          'console aaaaaaaa: shown',
        ],
      );
    });
  });

  test('the conversation there is only shown while its viewer settles', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final console = _open(async, conductor, 'aaaaaaaa');
      conductor.hide();
      async.elapse(const Duration(seconds: 5));

      expect(conductor.open('aaaaaaaa'), same(console));

      expect(world.spawns, hasLength(1));
      expect(world.ptys.single.written, isEmpty);
      expect(conductor.shown, same(console));
    });
  });

  test('a console still on its job after settling is shown, not started '
      'again', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final console = _open(async, conductor, 'aaaaaaaa');
      async.elapse(const Duration(seconds: 30));

      expect(conductor.open('aaaaaaaa'), same(console));

      expect(world.spawns, hasLength(1));
      expect(world.ptys.single.written, isEmpty);
    });
  });

  test('a fresh viewer is not taken for one moved away while it settles', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final first = _open(async, conductor, 'aaaaaaaa');
      _open(async, conductor, 'bbbbbbbb');
      world.ptys.first.say(claudePrompt);
      async.elapse(const Duration(seconds: 5));

      // The helper finds the viewer before what it shows: its list row.
      conductor.follow([_listRow('ttys010')]);
      expect(first.showing, 'aaaaaaaa');
      expect(conductor.open('aaaaaaaa'), same(first));
      expect(world.spawns, hasLength(2));
      expect(world.ptys.first.written, isEmpty);

      async.elapse(const Duration(seconds: 5));
      conductor.follow([_listRow('ttys010')]);
      expect(first.showing, isNull, reason: 'after settling it is `←`');
      final again = conductor.open('aaaaaaaa');
      async.flushMicrotasks();

      expect(again, isNot(same(first)));
      expect(world.spawns, hasLength(3));
      expect(world.ptys.first.written, ['\x1a']);
      expect(conductor.consoles.first, same(again), reason: 'in its place');
      expect(conductor.shown, same(again));
    });
  });

  test('a console started again settles afresh', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      _open(async, conductor, 'aaaaaaaa');
      world.ptys.single.say(claudePrompt);
      async.elapse(const Duration(seconds: 10));
      conductor.follow([_listRow('ttys010')]);
      final again = _open(async, conductor, 'aaaaaaaa');
      async.elapse(const Duration(milliseconds: 9500));

      conductor.follow([_listRow('ttys011')]);

      expect(again.showing, 'aaaaaaaa');
      expect(conductor.open('aaaaaaaa'), same(again));
      expect(world.spawns, hasLength(2));
      expect(world.ptys.last.written, isEmpty);
    });
  });

  test('what a console shows follows the helper and stays when it is gone', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld()
        ..folders = {
          'aaaaaaaa': '/Users/owner/work/panel',
          'bbbbbbbb': '/Users/owner/work/banner',
        };
      final conductor = _conductor(async, world);
      final console = _open(async, conductor, 'aaaaaaaa');
      async.elapse(const Duration(seconds: 2));

      conductor.follow([
        _jobRow('aaaaaaaa'),
        _jobRow('bbbbbbbb', tty: 'ttys010'),
      ]);
      async.flushMicrotasks();
      expect(
        (console.showing, console.folder),
        ('bbbbbbbb', '/Users/owner/work/banner'),
      );
      expect(conductor.consoleShowing('bbbbbbbb'), same(console));

      // The helper is gone: no snapshot, then one with no row on the tty.
      conductor.follow(null);
      conductor.follow([_jobRow('bbbbbbbb')]);
      async.elapse(const Duration(seconds: 30));
      conductor.follow(const []);
      async.flushMicrotasks();

      expect(
        (console.showing, console.folder),
        ('bbbbbbbb', '/Users/owner/work/banner'),
      );
      expect(conductor.open('bbbbbbbb'), same(console));
      expect(world.spawns, hasLength(1));

      // Back, and the viewer went to its list.
      world.ptys.single.say(claudePrompt);
      async.flushMicrotasks();
      conductor.follow([_listRow('ttys010'), _jobRow('bbbbbbbb')]);
      async.flushMicrotasks();
      expect(
        (console.showing, console.folder),
        (null, '/Users/owner/work/panel'),
      );
    });
  });

  test('the process each terminal was opened with is told while it runs', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
      world.ttys[4243] = 'ttys010';
      final conductor = _conductor(async, world, limit: 1);
      _open(async, conductor, 'aaaaaaaa');
      expect(conductor.ttyLeaders, {'ttys010': 4242});

      conductor.hide();
      _open(async, conductor, 'bbbbbbbb');
      expect(conductor.ttyLeaders, {'ttys010': 4243}, reason: 'let go');

      final terminal = conductor.openTerminal('/Users/owner');
      terminal.shell.start(columns: 80, rows: 24);
      async.elapse(const Duration(seconds: 3));
      expect(conductor.ttyLeaders, {'ttys010': 4243, 'ttys012': 4244});

      world.ptys.last.leave();
      async.elapse(const Duration(seconds: 3));
      expect(conductor.ttyLeaders, {'ttys010': 4243});
    });
  });

  test('a row whose job has the wrong shape tells a console nothing', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final console = _open(async, conductor, 'aaaaaaaa');

      conductor.follow([_jobRow('bbbbbbbb; rm -rf ~', tty: 'ttys010')]);

      expect(console.showing, 'aaaaaaaa');
    });
  });

  test('a console started with no view takes its size from the font and the '
      'centre', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      const centre = Size(797, 457);
      conductor
        ..reportCentre(centre)
        ..hide();

      _open(async, conductor, 'aaaaaaaa');
      conductor
        ..reportCentre(Size.zero)
        ..hide();
      _open(async, conductor, 'bbbbbbbb');

      final grid = consoleGrid(centre);
      expect(world.spawns.map((spawn) => (spawn.columns, spawn.rows)), [
        (grid.columns, grid.rows),
        (grid.columns, grid.rows),
      ]);
      expect((grid.columns, grid.rows), isNot((80, 24)));
    });
  });

  test('a console started with no view takes the grid of the chosen font', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      const centre = Size(797, 457);
      final style = consoleTextStyle.copyWith(fontSize: 26);
      conductor
        ..reportCentre(centre, style: style)
        ..hide();

      _open(async, conductor, 'aaaaaaaa');

      final grid = consoleGrid(centre, style: style);
      expect(world.spawns.single.columns, grid.columns);
      expect(world.spawns.single.rows, grid.rows);
      expect(grid.columns, isNot(consoleGrid(centre).columns));
    });
  });

  group('the limit', () {
    test('past it the console shown longest ago goes the usual way', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final consoles = [
          for (var n = 0; n < 10; n++) _open(async, conductor, _job(n)),
        ];
        conductor.show(consoles[0]);

        final eleventh = _open(async, conductor, _job(10));

        expect(conductor.consoles, [
          consoles[0],
          ...consoles.skip(2),
          eleventh,
        ]);
        final gone = world.ptys[1];
        expect(gone.written, ['\x1a']);
        async.elapse(const Duration(milliseconds: 1001));
        expect(gone.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(seconds: 1));
        expect(gone.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
        expect(world.journal.last, 'console ttys011: released by kill');
        expect(world.ptys.where((pty) => pty.written.isNotEmpty), [gone]);
      });
    });

    test('a held console is never let go', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(
          async,
          world,
          limit: 3,
          holds: (console) => console.job == _job(0),
        );
        for (var n = 0; n < 3; n++) {
          _open(async, conductor, _job(n));
        }

        _open(async, conductor, _job(3));

        expect(conductor.consoles.map((console) => console.job), [
          _job(0),
          _job(2),
          _job(3),
        ]);
        expect(world.ptys[0].written, isEmpty);
        expect(world.ptys[1].written, ['\x1a']);
      });
    });

    // Task 572: closed, it would lose what the owner sent it.
    test('a console with words waiting for its session to come up is not '
        'let go to make room, till they went', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world, limit: 2);
        final first = _open(async, conductor, _job(0));
        final back = <String>[];
        first.type('one', send: true, onDropped: () => back.add('one'));
        _open(async, conductor, _job(1));
        _open(async, conductor, _job(2));
        expect(conductor.consoles.map((console) => console.job), [
          _job(0),
          _job(1),
          _job(2),
        ], reason: 'over the limit rather than lose it');

        world.ptys[0].say(claudePrompt);
        async.elapse(const Duration(seconds: 3));
        expect(first.holdsWaking, isFalse);
        expect(back, isEmpty);
        _open(async, conductor, _job(3));
        expect(conductor.consoles.map((console) => console.job), [
          _job(2),
          _job(3),
        ]);
      });
    });

    test('fewer consoles kept open let the oldest go at once', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final keptOpen = ValueNotifier(5);
        final conductor = _conductor(async, world, keptOpen: keptOpen);
        for (var n = 0; n < 5; n++) {
          _open(async, conductor, _job(n));
        }
        conductor.open(_job(0));
        var told = 0;
        conductor.addListener(() => told++);

        keptOpen.value = 3;
        expect(conductor.consoles.map((console) => console.job), [
          _job(0),
          _job(3),
          _job(4),
        ]);
        expect(told, 1);
        expect(
          world.journal,
          contains('console ${_job(1)}: over the 3 kept open'),
        );

        keptOpen.value = 4;
        expect(told, 1);
        _open(async, conductor, _job(5));
        expect(conductor.consoles, hasLength(4));
        conductor.dispose();
        expect(() => keptOpen.value = 3, returnsNormally);
      });
    });

    test('fewer consoles kept open let go of none that is held, shown, or '
        'starting', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final keptOpen = ValueNotifier(10);
        final conductor = _conductor(
          async,
          world,
          keptOpen: keptOpen,
          holds: (console) => console.job == _job(0),
        );
        _open(async, conductor, _job(0));
        final asks = _open(async, conductor, _job(1));
        world.ptys[1].say(claudePrompt);
        async.elapse(const Duration(seconds: 3));
        world.ptys[1].say(claudeLimitMenu);
        async.elapse(const Duration(seconds: 2));
        final back = <String>[];
        asks.typeOnceAnswered('one', onDropped: () => back.add('one'));
        expect(asks.holdsWaking, isFalse);
        final wakes = _open(async, conductor, _job(2));
        wakes.type('two', send: true, onDropped: () => back.add('two'));
        _open(async, conductor, _job(3));
        _open(async, conductor, _job(4));

        keptOpen.value = 1;
        expect(conductor.consoles.map((console) => console.job), [
          _job(0),
          _job(1),
          _job(2),
          _job(4),
        ]);
        async.elapse(const Duration(seconds: 3));
        expect(back, isEmpty);
      });
    });

    test('fewer consoles kept open let go of none whose Conversation has a '
        'prompt that has not gone', () {
      fakeAsync((async) {
        addTearDown(heldSends.forget);
        final world = FakeConsoleWorld();
        final keptOpen = ValueNotifier(10);
        final conductor = _conductor(async, world, keptOpen: keptOpen);
        for (var n = 0; n < 3; n++) {
          _open(async, conductor, _job(n));
        }
        conductor.follow([for (var n = 0; n < 3; n++) _jobRow(_job(n))]);
        var gone = 0;
        heldSends.hold(
          'job-${_job(0)}',
          HeldSend(kind: HeldKind.prompt, go: () => gone++, back: () {}),
        );

        keptOpen.value = 1;
        expect(conductor.consoles.map((console) => console.job), [
          _job(0),
          _job(2),
        ]);
        async.elapse(const Duration(seconds: 5));
        expect(gone, 1);
        _open(async, conductor, _job(3));
        expect(conductor.consoles.map((console) => console.job), [
          _job(2),
          _job(3),
        ]);
      });
    });

    test('the eleventh opens over the limit when every other is held', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world, holds: (_) => true);

        for (var n = 0; n < 11; n++) {
          _open(async, conductor, _job(n));
        }

        expect(conductor.consoles, hasLength(11));
        expect(conductor.shown?.job, _job(10));
        expect(world.ptys.map((pty) => pty.written), everyElement(isEmpty));
      });
    });

    test('a closed console in the centre does not count toward the limit', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(
          async,
          world,
          limit: 2,
          holds: (console) => console.job == 'bbbbbbbb',
        );
        final first = _open(async, conductor, 'aaaaaaaa');
        final closed = _open(async, conductor, 'bbbbbbbb');
        world.ptys.last.leave();
        async.flushMicrotasks();
        expect(conductor.shown, same(closed));

        final next = _open(async, conductor, 'cccccccc');
        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, [first, closed, next]);
        for (final pty in world.ptys) {
          expect(pty.written, isEmpty);
          expect(pty.signals, isEmpty);
        }
      });
    });

    test('a job of the wrong shape lets no console go', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world, limit: 2);
        _open(async, conductor, 'aaaaaaaa');
        _open(async, conductor, 'bbbbbbbb');

        _open(async, conductor, 'bbbbbbbb; rm -rf ~');
        async.elapse(const Duration(seconds: 3));

        expect(world.ptys, hasLength(2));
        for (final pty in world.ptys) {
          expect(pty.written, isEmpty);
        }
        expect(conductor.consoles, hasLength(3));
      });
    });

    test('the steps of a viewer let go touch no other console', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
        final conductor = _conductor(async, world, limit: 2);
        _open(async, conductor, 'aaaaaaaa');
        _open(async, conductor, 'bbbbbbbb');

        _open(async, conductor, 'cccccccc');
        async.elapse(const Duration(seconds: 3));

        expect(world.ptys[0].written, ['\x1a']);
        expect(world.ptys[0].signals, isEmpty);
        for (final pty in world.ptys.skip(1)) {
          expect(pty.written, isEmpty);
          expect(pty.signals, isEmpty);
        }
      });
    });
  });

  test('a console let go is disposed once its viewer has been let go', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final console = _open(async, conductor, 'aaaaaaaa');
      final pty = world.ptys.single;

      unawaited(conductor.close('ttys010'));
      async.elapse(const Duration(milliseconds: 1999));

      expect(pty.signals, [ConsoleSignal.hangUp]);
      expect(pty.isRead, isTrue, reason: 'still on its way out');
      expect(() => console.addListener(() {}), returnsNormally);

      async.elapse(const Duration(milliseconds: 2));

      expect(pty.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
      expect(pty.isRead, isFalse);
      expect(() => console.addListener(() {}), throwsStateError);
    });
  });

  test('not watching a session lets its console go and says whether it was '
      'shown', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      bool? closed;
      unawaited(conductor.close('ttys010').then((was) => closed = was));
      async.flushMicrotasks();
      expect(closed, isFalse, reason: 'nothing runs in it yet');
      final first = _open(async, conductor, 'aaaaaaaa');
      final second = _open(async, conductor, 'bbbbbbbb');

      unawaited(conductor.close('ttys099').then((was) => closed = was));
      async.flushMicrotasks();
      expect(closed, isFalse);
      unawaited(conductor.close('ttys010').then((was) => closed = was));
      async.flushMicrotasks();
      expect(closed, isFalse, reason: 'hidden');
      expect(conductor.consoles, [second]);
      expect(world.ptys[0].written, ['\x1a']);
      expect(world.journal, contains('console ttys010: closed'));

      unawaited(conductor.close('ttys010').then((was) => closed = was));
      async.flushMicrotasks();
      expect(closed, isFalse, reason: 'on its way out already');
      expect(world.ptys[0].written, ['\x1a']);

      unawaited(conductor.close('ttys011').then((was) => closed = was));
      async.flushMicrotasks();
      expect(closed, isTrue);
      expect(conductor.shown, isNull);
      expect(conductor.terminals, _mirror(isEmpty, null));
      expect(first.isLeaving && second.isLeaving, isTrue);
    });
  });

  test('a page in the centre lets no console go', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final console = _open(async, conductor, 'aaaaaaaa');

      conductor.hide();
      async.elapse(const Duration(seconds: 3));

      expect(conductor.shown, isNull);
      expect(conductor.consoles, [console]);
      expect(conductor.terminals, _mirror(['ttys010'], null));
      expect(world.ptys.single.written, isEmpty);
      expect(world.journal.last, 'console aaaaaaaa: hidden');
    });
  });

  /// The owner's word of 2026-10-22, 22:50: «и в claude (переделываем),
  /// и в codex закрываем терминал. убираем выделение ряда и показываем
  /// Обзор».
  test('a shown viewer that leaves by itself goes at once, and the centre '
      'hears of it once', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      _open(async, conductor, 'aaaaaaaa');
      expect(conductor.takeShownLeft(), isFalse);

      world.ptys.single.leave();
      async.flushMicrotasks();

      expect(conductor.consoles, isEmpty);
      expect(conductor.shown, isNull);
      expect(conductor.terminals, _mirror(isEmpty, null));
      expect(conductor.takeShownLeft(), isTrue);
      expect(conductor.takeShownLeft(), isFalse);
      expect(world.journal, contains('console aaaaaaaa: ended'));
      expect(world.ptys.first.written, isEmpty);
      expect(world.ptys.first.signals, isEmpty);
    });
  });

  test('a held viewer that leaves by itself keeps its place until the '
      'centre shows another', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      var held = true;
      final conductor = _conductor(async, world, holds: (_) => held);
      final closed = _open(async, conductor, 'aaaaaaaa');

      world.ptys.single.leave();
      async.flushMicrotasks();

      expect(closed.state, isA<ConsoleClosed>());
      expect(conductor.shown, same(closed));
      expect(conductor.consoles, [closed]);
      expect(conductor.takeShownLeft(), isFalse);

      held = false;
      final next = _open(async, conductor, 'bbbbbbbb');

      expect(conductor.consoles, [next]);
    });
  });

  /// A wake Claude Code refused, for a folder not trusted, exits with 1:
  /// the console stays shown with claude's words, and the centre does not
  /// go to «Overview». See
  /// `docs/records/2026-11-30-a-failed-wake-keeps-its-words-design.md`.
  test('a viewer that failed stays shown until it is closed', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final failed = _open(async, conductor, 'aaaaaaaa');

      world.ptys.single.leave(code: 1);
      async.flushMicrotasks();

      expect(failed.state, isA<ConsoleAttachFailed>());
      expect(conductor.shown, same(failed));
      expect(conductor.consoles, [failed]);
      expect(conductor.takeShownLeft(), isFalse);

      conductor.dismiss(failed);
      async.flushMicrotasks();

      expect(conductor.consoles, isEmpty);
      expect(conductor.shown, isNull);
      expect(conductor.takeShownLeft(), isTrue);
      expect(world.journal, contains('console aaaaaaaa: dismissed'));
    });
  });

  test('a failed viewer pressed again attaches anew in its place', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final failed = _open(async, conductor, 'aaaaaaaa');
      world.ptys.single.leave(code: 1);
      async.flushMicrotasks();

      final again = _open(async, conductor, 'aaaaaaaa');

      expect(again, isNot(same(failed)));
      expect(conductor.consoles, [again]);
      expect(conductor.shown, same(again));
      expect(world.ptys, hasLength(2));
      expect(again.state, isA<ConsoleLive>());
    });
  });

  /// A sleeping holder of a tracker item brought back for the notes it is
  /// owed (task 277): as a press on its row does, but unseen.
  group('a wake', () {
    test('starts a console on the job at the centre\'s grid and leaves the '
        'centre as it was', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        const centre = Size(797, 457);
        final shown = _open(async, conductor, 'aaaaaaaa');
        conductor.reportCentre(centre);
        var told = 0;
        conductor.addListener(() => told++);

        final woken = conductor.wake('bbbbbbbb');
        async.flushMicrotasks();

        expect(conductor.shown, same(shown));
        expect(conductor.consoles, [shown, woken]);
        expect(conductor.consoleShowing('bbbbbbbb'), same(woken));
        expect(woken.state, isA<ConsoleLive>());
        final grid = consoleGrid(centre);
        expect(world.spawns.last.arguments, ['attach', 'bbbbbbbb']);
        expect(
          (world.spawns.last.columns, world.spawns.last.rows),
          (grid.columns, grid.rows),
        );
        expect(told, greaterThan(0), reason: 'the rows hear of it');
        expect(world.journal, contains('console bbbbbbbb: woken unseen'));
        expect(world.journal, isNot(contains('console bbbbbbbb: shown')));
      });
    });

    test('of a job a console shows takes that console, and shows nothing', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final hidden = _open(async, conductor, 'aaaaaaaa');
        final shown = _open(async, conductor, 'bbbbbbbb');

        expect(conductor.wake('aaaaaaaa'), same(hidden));
        async.flushMicrotasks();

        expect(conductor.shown, same(shown));
        expect(world.ptys, hasLength(2));
      });
    });

    test('of a job whose viewer failed attaches anew in its place, the '
        'centre on it as before', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final failed = _open(async, conductor, 'aaaaaaaa');
        world.ptys.single.leave(code: 1);
        async.flushMicrotasks();

        final again = conductor.wake('aaaaaaaa');
        async.flushMicrotasks();

        expect(again, isNot(same(failed)));
        expect(conductor.consoles, [again]);
        expect(conductor.shown, same(again), reason: 'it showed the job');
        expect(again.state, isA<ConsoleLive>());
      });
    });

    test('holds its console against the limit until it is let go', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world, limit: 3);
        _open(async, conductor, _job(0));
        _open(async, conductor, _job(1));
        final woken = conductor.wake(_job(2));
        async.flushMicrotasks();

        _open(async, conductor, _job(3));
        expect(conductor.consoles.map((console) => console.job), [
          _job(1),
          _job(2),
          _job(3),
        ], reason: 'the one shown longest ago went, not the woken one');

        conductor.letWakeGo(woken);
        _open(async, conductor, _job(4));
        expect(conductor.consoles.map((console) => console.job), [
          _job(1),
          _job(3),
          _job(4),
        ], reason: 'never shown, it goes first once let go');
      });
    });

    test('of a codex thread opens a terminal for codex, starts its shell '
        'unseen and resumes the thread at its prompt', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        addTearDown(world.cleanUp);
        final conductor = _conductor(async, world);
        const centre = Size(797, 457);
        conductor.reportCentre(centre);
        const thread = '01a164ad-82ff-7c60-b8ab-944bee4e580a';
        final folder = Directory.systemTemp.resolveSymbolicLinksSync();

        final terminal = conductor.wakeTerminal(folder, thread)!;
        async.flushMicrotasks();

        expect(conductor.shellTerminals, [terminal]);
        expect(terminal.forCodex, isTrue);
        expect(terminal.resuming, thread);
        expect(terminal.resumed, thread);
        expect(terminal.shell.state, isA<BottomLive>());
        final spawn = world.spawns.single;
        expect(spawn.workingDirectory, folder);
        final grid = consoleGrid(centre);
        expect((spawn.columns, spawn.rows), (grid.columns, grid.rows));

        world.ptys.single.say('\x1b]133;A\x07% \x1b]133;B\x07');
        async.flushMicrotasks();
        expect(
          world.ptys.single.written.last,
          '\x05\x15codex resume $thread\r',
        );

        expect(
          conductor.wakeTerminal(folder, thread),
          same(terminal),
          reason: 'the terminal resuming it already',
        );
        expect(conductor.wakeTerminal(folder, 'not-a-thread'), isNull);
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });
  });

  group("a periodic run's session (task 84)", () {
    test('of Claude Code launches out of sight, with its model', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        addTearDown(world.cleanUp);
        final conductor = _conductor(async, world);
        final shown = _open(async, conductor, 'aaaaaaaa');

        final console = conductor.launch(
          const LaunchRequest(
            folder: '/Users/owner/work/panel',
            storage: '',
            name: 'panel#7·3',
            prompt: 'Run 7-3',
            model: 'opus',
          ),
          shown: false,
        );
        async.flushMicrotasks();

        expect(conductor.shown, same(shown), reason: 'the centre as it was');
        expect(conductor.consoles, contains(console));
        expect(world.spawns.last.arguments, [
          '--bg',
          '--name=panel#7·3',
          '--model',
          'opus',
          '--',
          'Run 7-3',
        ]);
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('of codex runs in a terminal whose shell starts unseen', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        addTearDown(world.cleanUp);
        final conductor = _conductor(async, world);
        conductor.reportCentre(const Size(797, 457));
        final folder = Directory.systemTemp.resolveSymbolicLinksSync();

        final terminal = conductor.openUnseen(folder, "codex -m 'gpt-6'");
        async.flushMicrotasks();

        expect(conductor.shellTerminals, [terminal]);
        expect(conductor.shown, isNull);
        expect(terminal.shell.state, isA<BottomLive>());
        expect(world.spawns.single.workingDirectory, folder);
        world.ptys.single.say('\x1b]133;A\x07% \x1b]133;B\x07');
        async.flushMicrotasks();
        expect(world.ptys.single.written.last, "\x05\x15codex -m 'gpt-6'\r");
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    // The review of task 624: on a new installation codex is started once
    // the helper has put its server into codex's settings.
    test('of codex waits for what it is told to, and starts nothing in a '
        'terminal closed by then', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        addTearDown(world.cleanUp);
        final conductor = _conductor(async, world);
        conductor.reportCentre(const Size(797, 457));
        final folder = Directory.systemTemp.resolveSymbolicLinksSync();
        final ready = Completer<void>();
        final kept = conductor.openUnseen(folder, 'codex', after: ready.future);
        final closed = conductor.openUnseen(
          folder,
          'codex',
          after: ready.future,
        );
        async.flushMicrotasks();
        expect(conductor.shellTerminals, [kept, closed]);
        expect(world.spawns, isEmpty);

        conductor.closeTerminal(closed.id);
        ready.complete();
        async.flushMicrotasks();

        expect(world.spawns, hasLength(1));
        world.ptys.single.say('\x1b]133;A\x07% \x1b]133;B\x07');
        async.flushMicrotasks();
        expect(world.ptys.single.written.last, '\x05\x15codex\r');
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });
  });

  test('a failed viewer goes once the centre shows another', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      _open(async, conductor, 'aaaaaaaa');
      world.ptys.single.leave(code: 1);
      async.flushMicrotasks();

      final next = _open(async, conductor, 'bbbbbbbb');

      expect(conductor.consoles, [next]);
      expect(conductor.takeShownLeft(), isFalse);
    });
  });

  test('a hidden viewer that leaves by itself goes at once', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      _open(async, conductor, 'aaaaaaaa');
      final shown = _open(async, conductor, 'bbbbbbbb');

      world.ptys.first.leave();
      async.flushMicrotasks();

      expect(conductor.consoles, [shown]);
    });
  });

  test('a closed console pressed again starts anew in its place', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld();
      final conductor = _conductor(async, world);
      final closed = _open(async, conductor, 'aaaaaaaa');
      world.ptys.single.leave();
      async.flushMicrotasks();

      final again = _open(async, conductor, 'aaaaaaaa');

      expect(again, isNot(same(closed)));
      expect(again.state, isA<ConsoleLive>());
      expect(conductor.consoles, [again]);
      expect(conductor.shown, same(again));
    });
  });

  test('a console that cannot start shows why in its place and starts again '
      'on retry', () {
    fakeAsync((async) {
      final world = FakeConsoleWorld(claude: null);
      final conductor = _conductor(async, world);
      final failed = _open(async, conductor, 'aaaaaaaa');
      expect(failed.state, isA<ConsoleFailed>());
      expect(conductor.shown, same(failed));
      expect(conductor.terminals, _mirror(isEmpty, null));

      world.claude = '/opt/homebrew/bin/claude';
      final again = conductor.reconnect(failed);
      async.flushMicrotasks();

      expect(again.state, isA<ConsoleLive>());
      expect(conductor.consoles, [again]);
      expect(conductor.shown, same(again));
      expect(world.spawns.single.executable, '/opt/homebrew/bin/claude');
    });
  });

  test(
    'quitting lets every console go at once and signals no one who left',
    () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        // Stays through Ctrl+Z.
        _open(async, conductor, 'aaaaaaaa');
        // Leaves on it.
        world.leavesOnWrite = {'\x1a'};
        _open(async, conductor, 'bbbbbbbb');
        world.leavesOnWrite = {};
        // On its way out already.
        _open(async, conductor, 'cccccccc');
        // Never started.
        world.spawnThrows = true;
        _open(async, conductor, 'dddddddd');
        world.spawnThrows = false;
        // Its viewer left by itself; its placeholder is in the centre.
        _open(async, conductor, 'eeeeeeee');
        final [stays, leaves, leaving, closed] = world.ptys;
        closed.leave();
        unawaited(conductor.close('ttys012'));
        async.elapse(const Duration(milliseconds: 500));
        var done = false;

        unawaited(conductor.releaseAll().then((_) => done = true));
        async.flushMicrotasks();

        expect(stays.written, ['\x1a']);
        expect(leaves.written, [
          '\x1a',
        ], reason: 'at once, not after the first');
        expect(leaving.written, ['\x1a'], reason: 'its own, once');
        expect(closed.written, isEmpty);
        async.elapse(const Duration(milliseconds: 999));
        expect(done, isFalse);
        async.elapse(const Duration(milliseconds: 2));
        expect(done, isTrue);
        expect(stays.signals, [ConsoleSignal.hangUp]);
        expect(leaving.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(seconds: 5));
        expect(stays.signals, [
          ConsoleSignal.hangUp,
        ], reason: 'no kill at quit');
        expect(leaving.signals, [ConsoleSignal.hangUp]);
        // A signal for a viewer that left fails in the fake; these say none
        // was even asked for.
        expect(leaves.signals, isEmpty);
        expect(closed.signals, isEmpty);
        expect(world.ptys, hasLength(4));
      });
    },
  );

  test('«Удалить» goes to Claude Code with the job, and the journal says '
      'what came of it', () async {
    final world = FakeConsoleWorld()
      ..removals = {
        '975e0f1b': const JobRemoved(),
        'c0ffee00': const JobNotRemoved('kept c0ffee00'),
        'deadbeef': const JobRemovalFailed(JobRemovalTrouble.noClaude),
      };
    final conductor = ConsoleConductor(runtime: world.runtime());
    addTearDown(conductor.dispose);

    expect(await conductor.remove('975e0f1b'), isA<JobRemoved>());
    expect(
      await conductor.remove('c0ffee00'),
      isA<JobNotRemoved>().having((it) => it.said, 'said', 'kept c0ffee00'),
    );
    expect(await conductor.remove('deadbeef'), isA<JobRemovalFailed>());

    expect(world.removed, ['975e0f1b', 'c0ffee00', 'deadbeef']);
    expect(world.journal, [
      'job 975e0f1b: rm → removed',
      'job c0ffee00: rm → not removed: kept c0ffee00',
      'job deadbeef: rm → noClaude',
    ]);
  });

  test('«Удалить» on a codex thread goes to codex, and the journal keeps '
      'what codex said when it refused', () async {
    const refused = '01a18214-8256-7f40-80b7-1eaae32505db';
    const gone = '01a16e8d-712e-7cd0-a8ed-4d4b4b5ce791';
    final world = FakeConsoleWorld()
      ..threadRemovals = {
        // Its words as the dialog shows them, on two lines: the journal
        // keeps them on the one line of the note.
        refused: const JobNotRemoved(
          'Error: failed to delete rollout file `/r.jsonl`:\n'
          '  No such file or directory (os error 2)\n',
        ),
      };
    final conductor = ConsoleConductor(runtime: world.runtime());
    addTearDown(conductor.dispose);

    expect(await conductor.removeThread(gone), isA<JobRemoved>());
    expect(await conductor.removeThread(refused), isA<JobNotRemoved>());

    expect(world.removedThreads, [gone, refused]);
    expect(world.journal, [
      'thread $gone: delete → deleted',
      'thread $refused: delete → not deleted: Error: failed to delete '
          'rollout file `/r.jsonl`: No such file or directory (os error 2)',
    ]);
  });

  test(
    'a long answer is cut in the journal, an empty one adds nothing',
    () async {
      const long = '01a18214-8256-7f40-80b7-1eaae32505db';
      const silent = '01a16e8d-712e-7cd0-a8ed-4d4b4b5ce791';
      final world = FakeConsoleWorld()
        ..threadRemovals = {
          long: JobNotRemoved('x' * 2000),
          silent: const JobNotRemoved(''),
        };
      final conductor = ConsoleConductor(runtime: world.runtime());
      addTearDown(conductor.dispose);

      await conductor.removeThread(long);
      await conductor.removeThread(silent);

      expect(world.journal, [
        'thread $long: delete → not deleted: ${'x' * 500}…',
        'thread $silent: delete → not deleted',
      ]);
    },
  );

  test('«Выгрузить» goes to Claude Code with the job, and the journal says '
      'what came of it', () async {
    final world = FakeConsoleWorld()
      ..unloads = {
        'c0ffee00': const JobNotUnloaded("couldn't stop c0ffee00"),
        'deadbeef': const JobUnloadFailed(JobRemovalTrouble.noAnswer),
      };
    final conductor = ConsoleConductor(runtime: world.runtime());
    addTearDown(conductor.dispose);

    expect(await conductor.unload('975e0f1b'), isA<JobUnloaded>());
    expect(await conductor.unload('c0ffee00'), isA<JobNotUnloaded>());
    expect(await conductor.unload('deadbeef'), isA<JobUnloadFailed>());

    expect(world.unloaded, ['975e0f1b', 'c0ffee00', 'deadbeef']);
    expect(world.removed, isEmpty);
    expect(world.journal, [
      'job 975e0f1b: stop → unloaded',
      "job c0ffee00: stop → not unloaded: couldn't stop c0ffee00",
      'job deadbeef: stop → noAnswer',
    ]);
  });

  group('launches', () {
    test('a launch is shown and takes its room within the limit', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world, limit: 2);
        _open(async, conductor, 'aaaaaaaa');
        final second = _open(async, conductor, 'bbbbbbbb');

        final launch = _launch(async, conductor);

        expect(world.spawns.last.arguments, ['--bg']);
        expect(conductor.shown, same(launch));
        expect(conductor.consoles, [second, launch]);
        expect(world.ptys.first.written, [
          '\x1a',
        ], reason: 'the one shown longest ago');
        expect(conductor.terminals, _mirror(['ttys011'], null));
        expect(
          world.journal,
          containsAllInOrder(['console launch panel: shown']),
        );
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('a launch wears the theme of the brightness it starts in', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..brightness = Brightness.dark
          ..claudeTheme = (brightness) async =>
              'custom:saqlume-${brightness.name}';
        final conductor = _conductor(async, world);

        _launch(async, conductor);
        world.brightness = Brightness.light;
        _launch(async, conductor);

        expect(world.spawns.map((spawn) => spawn.arguments), [
          ['--bg', '--settings', '{"theme":"custom:saqlume-dark"}'],
          ['--bg', '--settings', '{"theme":"custom:saqlume-light"}'],
        ]);
        async.elapse(const Duration(seconds: 3));
      });
    });

    /// Asked at every launch: the helper lays its `saqlume-run` out as it
    /// starts, and that may come after the window (decision of task 149).
    test("a launch names the helper's saqlume-run once it is there", () {
      final home = Directory.systemTemp.createTempSync('saqlume-run-bin');
      addTearDown(() => home.deleteSync(recursive: true));
      fakeAsync((async) {
        final world = FakeConsoleWorld()..home = home.path;
        final conductor = _conductor(async, world);

        _launch(async, conductor);
        final bin = File(saqlumeRunBinPath(home.path))
          ..createSync(recursive: true)
          ..writeAsStringSync('#!/bin/sh\n');
        Process.runSync('/bin/chmod', ['755', bin.path]);
        _launch(async, conductor);

        expect(world.spawns.map((spawn) => spawn.arguments), [
          ['--bg'],
          [
            '--bg',
            '--settings',
            jsonEncode({
              'env': {'SAQLUME_RUN_BIN': bin.path},
            }),
          ],
        ]);
        expect(
          world.spawns.last.environment.containsKey('SAQLUME_RUN_BIN'),
          isFalse,
        );
        async.elapse(const Duration(seconds: 3));
      });
    });

    /// Task 456: the first launch may come before the first word of where
    /// the helper is installed.
    test("a launch waits to name the installed helper's saqlume-run", () {
      final home = Directory.systemTemp.createTempSync('saqlume-run-bin');
      addTearDown(() => home.deleteSync(recursive: true));
      fakeAsync((async) {
        final helper = LinuxHelperElsewhere(home.path);
        final world = FakeConsoleWorld()..home = home.path;
        final conductor = _conductor(async, world);
        unawaited(helper.host.helperStatus());

        _launch(async, conductor);
        expect(world.spawns, isEmpty);
        helper.answer();
        async.flushMicrotasks();

        expect(world.spawns.single.arguments, [
          '--bg',
          '--settings',
          jsonEncode({
            'env': {'SAQLUME_RUN_BIN': helper.runBin},
          }),
        ]);
        async.elapse(const Duration(seconds: 3));
      });
    });

    /// Task 624: the first session of a new installation has the server only
    /// when it stands in Claude Code's list before the session starts.
    test("a launch waits for saqlume's server in Claude Code's list", () {
      fakeAsync((async) {
        final added = Completer<void>();
        final world = FakeConsoleWorld()..claudeServer = () => added.future;
        final conductor = _conductor(async, world);

        _launch(async, conductor);
        expect(world.spawns, isEmpty);
        added.complete();
        async.flushMicrotasks();

        expect(world.spawns.single.arguments, ['--bg']);
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('a launch whose theme could not be put in place wears none', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()..claudeTheme = (_) async => null;
        final conductor = _conductor(async, world);

        _launch(async, conductor);

        expect(world.spawns.single.arguments, ['--bg']);
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('a launch that learns its job is what a press on its row shows', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final launch = _launch(async, conductor);

        world.ptys.single
          ..say('backgrounded · ab12cd34')
          ..leave();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 30));

        expect(conductor.consoleShowing('ab12cd34'), same(launch));
        expect(conductor.consoleOf('ttys011'), same(launch));
        expect(conductor.open('ab12cd34'), same(launch));
        expect(world.spawns.map((spawn) => spawn.arguments), [
          ['--bg'],
          ['attach', 'ab12cd34'],
        ]);
        expect(conductor.terminals, _mirror(['ttys011'], 'ttys011'));

        // A viewer now: a page over it lets it live, as any.
        conductor.hide();
        async.elapse(const Duration(seconds: 3));
        expect(conductor.consoles, [launch]);
        expect(world.ptys.last.written, isEmpty);
      });
    });

    test('«Ещё раз» after a failed launch launches again in its place', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final viewer = _open(async, conductor, 'aaaaaaaa');
        final failed = _launch(async, conductor);
        world.ptys.last.leave(code: 1);
        async.flushMicrotasks();
        expect(failed.state, isA<ConsoleLaunchFailed>());

        final again = conductor.reconnect(failed);
        async.flushMicrotasks();

        expect(again, isNot(same(failed)));
        expect((again.launch, again.isLaunching), (_panel, true));
        expect(again.state, isA<ConsoleLive>());
        expect(world.spawns.map((spawn) => spawn.arguments), [
          ['attach', 'aaaaaaaa'],
          ['--bg'],
          ['--bg'],
        ]);
        expect(world.spawns.last.workingDirectory, '/Users/owner/work/panel');
        expect(conductor.consoles, [viewer, again]);
        expect(conductor.shown, same(again));
      });
    });

    /// Decision 7 of the dialog's plan: the launch again is the same one,
    /// its name and all.
    test('«Ещё раз» launches again under the same name', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        const named = LaunchRequest(
          folder: '/Users/owner/work/panel',
          storage: '/Users/owner/.claude-auth-1',
          name: 'panel-2',
        );
        final failed = conductor.launch(named);
        async.flushMicrotasks();
        world.ptys.last.leave(code: 1);
        async.flushMicrotasks();
        expect(failed.state, isA<ConsoleLaunchFailed>());

        final again = conductor.reconnect(failed);
        async.flushMicrotasks();

        expect(again.launch, named);
        expect(world.spawns.map((spawn) => spawn.arguments), [
          ['--bg', '--name=panel-2'],
          ['--bg', '--name=panel-2'],
        ]);
      });
    });

    test('a failed launch goes once the centre shows another, and takes no '
        'room', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world, limit: 2);
        final first = _open(async, conductor, 'aaaaaaaa');
        final failed = _launch(async, conductor);
        world.ptys.last.leave(code: 1);
        async.flushMicrotasks();
        expect(conductor.shown, same(failed));

        final next = _open(async, conductor, 'bbbbbbbb');
        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, [first, next]);
        expect(world.ptys.first.written, isEmpty, reason: 'no room was made');
        expect(world.ptys[1].signals, isEmpty);
      });
    });

    /// Task 278: a launch let go out of sight left its job foreign, and the
    /// section asked for unplaced: `claude --bg` had started it already.
    test('a launch the centre left lives on hidden until it has its job', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final viewer = _open(async, conductor, 'aaaaaaaa');
        // Each asks claude's trust question, under kitty's flags.
        void asksTrust() {
          world.ptys.last.say('\x1b[>5uTrust this folder?');
          async.flushMicrotasks();
        }

        // The row of another conversation.
        final first = _launch(async, conductor);
        asksTrust();
        conductor.open('aaaaaaaa');
        // A page, ⌘N among them.
        final second = _launch(async, conductor);
        asksTrust();
        conductor.hide();
        // Another launch.
        final third = _launch(async, conductor);
        asksTrust();
        final last = _launch(async, conductor);
        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, [viewer, first, second, third, last]);
        expect(conductor.shown, same(last));
        for (final launch in world.ptys) {
          expect(launch.signals, isEmpty);
          expect(launch.written, isEmpty);
        }
        expect(world.journal.where((line) => line.endsWith('let go')), isEmpty);

        // The owner trusts the folder in the first: it backgrounds its job,
        // and its viewer opens out of sight.
        world.ptys[1]
          ..say('backgrounded · ab12cd34')
          ..leave();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 30));

        expect(conductor.consoleShowing('ab12cd34'), same(first));
        expect(first.isLaunching, isFalse);
        expect(world.spawns.last.arguments, ['attach', 'ab12cd34']);
        expect(conductor.shown, same(last));
      });
    });

    test('a launch that fails out of sight goes, and is signalled nothing', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final viewer = _open(async, conductor, 'aaaaaaaa');
        _launch(async, conductor);
        conductor.open('aaaaaaaa');

        world.ptys.last.leave(code: 1);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, [viewer]);
        expect(world.ptys.last.signals, isEmpty);
      });
    });

    test('a launch out of sight is not let go to make room', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world, limit: 2);
        final launch = _launch(async, conductor);
        conductor.hide();

        _open(async, conductor, 'aaaaaaaa');
        _open(async, conductor, 'bbbbbbbb');
        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, contains(launch));
        expect(world.ptys.first.signals, isEmpty);
        expect(world.ptys.first.written, isEmpty);
      });
    });

    test('a launch the centre left after it exited still takes its job', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final launch = _launch(async, conductor);
        // Out, and its output still open: the end of the launch is a
        // second off.
        world.ptys.single
          ..say('backgrounded · ab12cd34')
          ..leave(endsOutput: false);
        async.flushMicrotasks();

        conductor.hide();
        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, [launch]);
        expect(conductor.consoleShowing('ab12cd34'), same(launch));
        expect(world.ptys.first.signals, isEmpty);
        expect(world.ptys.first.written, isEmpty);
        expect(world.spawns.last.arguments, ['attach', 'ab12cd34']);
      });
    });

    /// Task 289: «Закрыть» under a launch that goes on ends it, and a job it
    /// had started all the same is handed to the window, for it to be marked
    /// Saqlume's and placed as a launch's job is.
    test('a launch closed goes, and hands over the job it said once', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final viewer = _open(async, conductor, 'aaaaaaaa');
        const request = LaunchRequest(
          folder: '/Users/owner/work/panel',
          storage: '',
        );
        final launch = conductor.launch(request);
        async.flushMicrotasks();
        final pty = world.ptys.last;
        conductor.open('aaaaaaaa');

        conductor.closeLaunch(launch);
        expect(conductor.consoles, contains(launch), reason: 'it reads on');
        expect(conductor.takeClosedLaunches(), isEmpty);
        pty
          ..say('backgrounded · ab12cd34')
          ..leave(signal: 1);
        async.flushMicrotasks();

        expect(conductor.consoles, [viewer]);
        expect(conductor.takeClosedLaunches(), [(request, 'ab12cd34')]);
        expect(conductor.takeClosedLaunches(), isEmpty, reason: 'once');
        expect(world.spawns, hasLength(2), reason: 'no viewer on it');
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('a launch closed with no job hands over nothing', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()..leavesOnSignal = {ConsoleSignal.kill};
        final conductor = _conductor(async, world);
        final launch = _launch(async, conductor);
        conductor.hide();

        conductor.closeLaunch(launch);
        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, isEmpty);
        expect(conductor.takeClosedLaunches(), isEmpty);
        expect(world.ptys.single.signals, [
          ConsoleSignal.hangUp,
          ConsoleSignal.kill,
        ]);
      });
    });

    test('quitting lets a launch go with the rest', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        _open(async, conductor, 'aaaaaaaa');
        _launch(async, conductor);
        final [viewer, launch] = world.ptys;
        var done = false;

        unawaited(conductor.releaseAll().then((_) => done = true));
        async.flushMicrotasks();

        expect(launch.signals, [ConsoleSignal.hangUp], reason: 'at once');
        expect(launch.written, isEmpty);
        expect(viewer.written, ['\x1a']);
        async.elapse(const Duration(milliseconds: 999));
        expect(done, isFalse);
        async.elapse(const Duration(milliseconds: 2));
        expect(done, isTrue);
        async.elapse(const Duration(seconds: 5));
        expect(launch.signals, [
          ConsoleSignal.hangUp,
        ], reason: 'no kill at quit');
        expect(viewer.signals, [ConsoleSignal.hangUp]);
      });
    });
  });

  group('the list of conversations', () {
    /// `←` is the owner leaving the conversation: the console closes, as
    /// codex's terminal does. The owner's word of 2026-10-22, 22:50.
    test('a shown viewer gone to the list closes without Ctrl+Z, and the '
        'centre hears of it', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..viewerPoll = const Duration(seconds: 1)
          ..leavesOnSignal = {ConsoleSignal.hangUp};
        final conductor = _conductor(async, world);
        final before = _open(async, conductor, 'aaaaaaaa');
        final left = _open(async, conductor, 'bbbbbbbb');
        final after = _open(async, conductor, 'cccccccc');
        conductor.show(left);

        world.viewerWords[world.ptys[1].pid] = 'agents';
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();

        expect(conductor.consoles, [before, after]);
        expect(conductor.shown, isNull);
        expect(conductor.takeShownLeft(), isTrue);
        expect(world.ptys[1].written, isEmpty);
        expect(world.ptys[1].signals, [ConsoleSignal.hangUp]);
        expect(world.spawns, hasLength(3), reason: 'no viewer after it');
        expect(world.journal, contains('console bbbbbbbb: left for the list'));
      });
    });

    test('a hidden viewer gone to the list closes without touching the '
        'centre', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..viewerPoll = const Duration(seconds: 1)
          ..leavesOnSignal = {ConsoleSignal.hangUp};
        final conductor = _conductor(async, world);
        _open(async, conductor, 'aaaaaaaa');
        final shown = _open(async, conductor, 'bbbbbbbb');

        world.viewerWords[world.ptys.first.pid] = 'agents';
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();

        expect(conductor.consoles, [shown]);
        expect(conductor.shown, same(shown));
        expect(conductor.takeShownLeft(), isFalse);
      });
    });

    /// Closing it would end the command its shell runs.
    test('a console held by its bottom terminal comes back from the list '
        'with it', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..viewerPoll = const Duration(seconds: 1)
          ..leavesOnSignal = {ConsoleSignal.hangUp};
        addTearDown(world.cleanUp);
        final conductor = _conductor(async, world, holds: (_) => true);
        final console = _open(async, conductor, _job(0));
        final bottom = conductor.bottomOf(console);
        unawaited(
          bottom.start(
            folder: '/Users/owner/work/panel',
            columns: 80,
            rows: 10,
          ),
        );
        async.flushMicrotasks();

        world.viewerWords[world.ptys.first.pid] = 'agents';
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();

        final back = conductor.consoles.single;
        expect(back, isNot(same(console)));
        expect(back.job, _job(0));
        expect(conductor.shown, same(back));
        expect(conductor.bottomOf(back), same(bottom));
        expect(bottom.state, isA<BottomLive>());
        expect(
          world.journal,
          contains('console ${_job(0)}: back from the list'),
        );
      });
    });

    test('a viewer on its job, or one the host says nothing of, is asked '
        'every second and left alone', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..viewerPoll = const Duration(seconds: 1);
        final conductor = _conductor(async, world);
        final asked = _open(async, conductor, 'aaaaaaaa');
        final silent = _open(async, conductor, 'bbbbbbbb');
        world.viewerWords[world.ptys[1].pid] = null;

        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, [asked, silent]);
        expect(
          world.askedViewers.where((pid) => pid == world.ptys.first.pid),
          hasLength(3),
        );
        expect(world.ptys.every((pty) => pty.signals.isEmpty), isTrue);
      });
    });

    test('a viewer that has left is asked no more', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..viewerPoll = const Duration(seconds: 1);
        final conductor = _conductor(async, world);
        _open(async, conductor, 'aaaaaaaa');
        async.elapse(const Duration(seconds: 1));
        world.ptys.single.leave();
        async.flushMicrotasks();
        world.askedViewers.clear();

        async.elapse(const Duration(seconds: 3));

        expect(world.askedViewers, isEmpty);
      });
    });

    test("a launch's `claude --bg` is not asked", () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()
          ..viewerPoll = const Duration(seconds: 1);
        final conductor = _conductor(async, world);
        _launch(async, conductor);

        async.elapse(const Duration(seconds: 3));

        expect(world.askedViewers, isEmpty);
      });
    });
  });

  group('bottom terminals', () {
    /// [console]'s bottom terminal started, and its shell's pty.
    FakeConsolePty bottomStarted(
      FakeAsync async,
      FakeConsoleWorld world,
      ConsoleConductor conductor,
      ConsoleSession console,
    ) {
      addTearDown(world.cleanUp);
      final bottom = conductor.bottomOf(console);
      unawaited(
        bottom.start(folder: '/Users/owner/work/panel', columns: 80, rows: 10),
      );
      async.flushMicrotasks();
      expect(bottom.state, isA<BottomLive>());
      return world.ptys.last;
    }

    test('a console with a busy bottom terminal is never let go', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = ConsoleConductor(
          runtime: world.runtime(clock: () => _start.add(async.elapsed)),
        );
        final oldest = _open(async, conductor, _job(0));
        final shell = bottomStarted(async, world, conductor, oldest);
        world.children[shell.pid] = ['flutter'];
        async.elapse(const Duration(seconds: 2));
        for (var n = 1; n < 10; n++) {
          _open(async, conductor, _job(n));
        }

        _open(async, conductor, _job(10));

        final jobs = conductor.consoles.map((console) => console.job);
        expect(jobs, contains(_job(0)));
        expect(jobs, isNot(contains(_job(1))));
        expect(jobs, hasLength(10));
        expect(shell.signals, isEmpty);
      });
    });

    test('the bottom terminal goes with its console', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final console = _open(async, conductor, _job(0));
        final shell = bottomStarted(async, world, conductor, console);

        unawaited(conductor.close(console.tty!));
        async.flushMicrotasks();

        expect(shell.signals, [ConsoleSignal.hangUp]);
        expect(conductor.existingBottomOf(console), isNull);
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('reconnecting keeps the bottom terminal', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final console = _open(async, conductor, _job(0));
        final shell = bottomStarted(async, world, conductor, console);
        final bottom = conductor.bottomOf(console);

        final fresh = conductor.reconnect(console);
        async.elapse(const Duration(seconds: 3));

        expect(conductor.bottomOf(fresh), same(bottom));
        expect(conductor.existingBottomOf(console), isNull);
        expect(shell.signals, isEmpty);
        expect(bottom.state, isA<BottomLive>());
      });
    });

    test('a closed console out of sight stays while its shell runs a '
        'command, and its row brings both back', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final console = _open(async, conductor, _job(0));
        final viewer = world.ptys.last;
        final shell = bottomStarted(async, world, conductor, console);
        final bottom = conductor.bottomOf(console);
        world.children[shell.pid] = ['flutter'];
        async.elapse(const Duration(seconds: 2));
        _open(async, conductor, _job(1));

        viewer.leave();
        async.elapse(const Duration(seconds: 3));

        expect(shell.signals, isEmpty);
        expect(conductor.consoles, contains(console));
        final back = conductor.open(_job(0));
        async.flushMicrotasks();
        expect(conductor.existingBottomOf(back), same(bottom));
        expect(shell.signals, isEmpty);
        unawaited(bottom.release(quitting: true));
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('releaseAll hangs up the bottom terminals too', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final first = _open(async, conductor, _job(0));
        final firstShell = bottomStarted(async, world, conductor, first);
        final second = _open(async, conductor, _job(1));
        final secondShell = bottomStarted(async, world, conductor, second);

        unawaited(conductor.releaseAll());
        async.flushMicrotasks();

        expect(firstShell.signals, [ConsoleSignal.hangUp]);
        expect(secondShell.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(seconds: 5));
        expect(firstShell.signals, [ConsoleSignal.hangUp], reason: 'no kill');
      });
    });

    /// The owner's word of 2026-10-28: «я хочу после рестарта видеть то,
    /// что было в консоли» — of the bottom terminal, as a window's keeps.
    /// The line under it says the last run only of a screen kept before the
    /// app started: a bottom terminal closed and opened again in the same run
    /// reads back a screen of this run.
    for (final thisRun in [false, true]) {
      test('what it printed is kept with its job and read back above the '
          'next shell${thisRun ? ' of the same run' : ' of the next run'}', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final conductor = _conductor(async, world);
          final console = _open(async, conductor, _job(0));
          final shell = bottomStarted(async, world, conductor, console);
          final kept = File('${world.shellRoot}/jobs/${_job(0)}/screen.ans');

          shell.say(
            '\x1b]133;A\x07% \x1b]133;B\x07ls\r\n\x1b]133;C\x07hello\r\n'
            '\x1b]133;D;0\x07\x1b]133;A\x07% \x1b]133;B\x07',
          );
          async.flushMicrotasks();
          expect(kept.existsSync(), isFalse, reason: 'not at once');
          async.elapse(const Duration(seconds: 2));
          expect(kept.readAsStringSync(), contains('hello'));

          // Quit while a command prints: its prompt's line stays.
          shell.say('make\r\n\x1b]133;C\x07more\r\n');
          async.flushMicrotasks();
          unawaited(conductor.releaseAll());
          async.flushMicrotasks();
          expect(kept.readAsStringSync(), contains('more'));
          async.elapse(const Duration(seconds: 3));

          // The file's moment is the disk's, not the fake clock's.
          final keptAt = kept.lastModifiedSync();
          world.shellsStartedAt = thisRun
              ? keptAt.subtract(const Duration(minutes: 1))
              : keptAt.add(const Duration(milliseconds: 1));
          final next = _conductor(async, world);
          final again = next.bottomOf(_open(async, next, _job(0)));
          DateTime? said;
          unawaited(
            again.start(
              folder: '/Users/owner/work/panel',
              columns: 80,
              rows: 10,
              restored: (at, {required thisRun}) {
                said = at;
                return thisRun ? 'kept now' : 'kept before';
              },
            ),
          );
          async.flushMicrotasks();
          final lines = [
            for (var y = 0; y < 5; y++)
              again.terminal.buffer.lines[y].getText().trimRight(),
          ];
          expect(lines, [
            '% ls',
            'hello',
            '% make',
            'more',
            thisRun ? 'kept now' : 'kept before',
          ]);
          expect(said, keptAt);
          unawaited(next.releaseAll());
          async.elapse(const Duration(seconds: 3));
        });
      });
    }

    test('busyBottoms asks anew and names only the busy', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final busy = _open(async, conductor, _job(0));
        final busyShell = bottomStarted(async, world, conductor, busy);
        final idle = _open(async, conductor, _job(1));
        final idleShell = bottomStarted(async, world, conductor, idle);
        _open(async, conductor, _job(2));
        world.children[busyShell.pid] = ['flutter'];

        List<({ConsoleSession console, List<String> programs})>? found;
        unawaited(conductor.busyBottoms().then((busy) => found = busy));
        async.flushMicrotasks();

        expect(found, hasLength(1));
        expect(found!.single.console, same(busy));
        expect(found!.single.programs, ['flutter']);
        expect(world.askedChildren, [busyShell.pid, idleShell.pid]);
      });
    });

    test('busyBottoms within a time answers without a shell that does not', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final busy = _open(async, conductor, _job(0));
        final busyShell = bottomStarted(async, world, conductor, busy);
        final silent = _open(async, conductor, _job(1));
        final silentShell = bottomStarted(async, world, conductor, silent);
        world
          ..children[busyShell.pid] = ['flutter']
          ..children[silentShell.pid] = ['npm']
          ..silentChildren = {silentShell.pid};

        List<({ConsoleSession console, List<String> programs})>? found;
        unawaited(
          conductor
              .busyBottoms(within: const Duration(seconds: 1))
              .then((busy) => found = busy),
        );
        async.elapse(const Duration(milliseconds: 999));
        expect(found, isNull, reason: 'the silent one has its second');

        async.elapse(const Duration(milliseconds: 1));
        expect(found, hasLength(1));
        expect(found!.single.console, same(busy));
      });
    });
  });

  /// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
  group('terminals with no agent', () {
    /// [terminal]'s shell started as its view starts it, and its pty.
    FakeConsolePty started(
      FakeAsync async,
      FakeConsoleWorld world,
      ShellTerminal terminal,
    ) {
      addTearDown(world.cleanUp);
      unawaited(
        terminal.shell.start(folder: terminal.startsIn, columns: 80, rows: 24),
      );
      async.flushMicrotasks();
      expect(terminal.shell.state, isA<BottomLive>());
      return world.ptys.last;
    }

    test('one opens as a row named by its folder, its shell not yet '
        'started', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);

        final panel = conductor.openTerminal('/Users/owner/work/panel');
        final home = conductor.openTerminal('/Users/owner');
        final again = conductor.openTerminal('/Users/owner/work/panel');

        expect(conductor.shellTerminals, [panel, home, again]);
        expect(world.spawns, isEmpty);
        expect(conductor.shellTerminalNames, {
          panel.id: '~/work/panel',
          home.id: '~',
          again.id: '~/work/panel 2',
        });
        expect(conductor.shellTerminalFolders, {
          panel.id: '~/work/panel',
          home.id: '~',
          again.id: '~/work/panel',
        });
        expect(conductor.terminal(home.id), same(home));
        expect(conductor.consoles, isEmpty);
      });
    });

    test('its shell starts in its folder with a history of its own', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        // One on the disk: a folder gone starts the shell at home.
        final folder = Directory.systemTemp.resolveSymbolicLinksSync();
        final terminal = conductor.openTerminal(folder);

        started(async, world, terminal);

        final spawn = world.spawns.single;
        expect(spawn.workingDirectory, folder);
        expect(
          spawn.environment['SAQLUME_HISTFILE'],
          '${world.shellRoot}/terminals/${terminal.id}/.zsh_history',
        );
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('its name follows the folder its shell stands in', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner/work/panel');
        final shell = started(async, world, terminal);
        var told = 0;
        conductor.addListener(() => told++);

        world.shellFolders[shell.pid] = '/Users/owner/work/tez';
        async.elapse(const Duration(seconds: 2));

        expect(terminal.folder, '/Users/owner/work/tez');
        expect(conductor.shellTerminalNames, {terminal.id: '~/work/tez'});
        expect(told, greaterThan(0));

        // A folder the host could not name keeps the last one it did.
        world.shellFolders.remove(shell.pid);
        async.elapse(const Duration(seconds: 2));
        expect(terminal.folder, '/Users/owner/work/tez');
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    // Task 282: codex takes a path for a picture only alone in its paste,
    // one to a paste.
    test(
      "pictures go into codex's composer a paste each, before the words",
      () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final conductor = _conductor(async, world);
          final terminal = conductor.openTerminal('/Users/owner');
          final shell = started(async, world, terminal);
          shell.say('\x1b[?2004h\r\n› ');
          async.flushMicrotasks();
          shell.written.clear();

          expect(
            terminal.sendTask('look', images: ['/p/a.png', '/p/my shot.png']),
            isTrue,
          );
          expect(terminal.taskImages, 2);
          expect(shell.written, [
            '\x1b[200~/p/a.png\x1b[201~',
            '\x1b[200~/p/my\\ shot.png\x1b[201~',
            '\x1b[200~look\x1b[201~',
          ]);
          async.elapse(const Duration(milliseconds: 600));
          expect(shell.written.last, '\r');

          shell.written.clear();
          expect(terminal.sendTask('', images: ['/p/a.png']), isTrue);
          async.elapse(const Duration(milliseconds: 600));
          expect(shell.written, ['\x1b[200~/p/a.png\x1b[201~', '\r']);
          unawaited(conductor.releaseAll());
          async.elapse(const Duration(seconds: 3));
        });
      },
    );

    // The review of task 277, finding 1: a task pasted into codex's
    // composer went only once its Return was pressed; the terminal gone,
    // and it never goes.
    test("the owner's Return with words in codex's composer is told, one of "
        'an empty composer or a list is not', () {
      fakeAsync((async) {
        final said = <String>[];
        ownerSends.addListener(said.add);
        addTearDown(() => ownerSends.removeListener(said.add));
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        void enter() => terminal.shell.terminal.onOutput!('\r');

        shell
          ..say('\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07')
          ..say('\x1b[?2004h\r\n› ');
        async.elapse(const Duration(seconds: 2));
        enter();
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.flushMicrotasks();
        enter();
        expect(said, isEmpty);

        shell.say('\x1b[2J\x1b[H› one more thing');
        async.elapse(const Duration(seconds: 1));
        enter();
        expect(said, [sentKeyOfTerminal('ttys010')]);
        conductor.dispose();
      });
    });

    test("a task pasted into codex's composer tells its sender whether its "
        'Return was pressed', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final told = <String>[];
        bool send(String text) => terminal.sendTask(
          text,
          onSent: () => told.add('$text sent'),
          onDropped: () => told.add('$text dropped'),
        );
        int returns() => shell.written.where((each) => each == '\r').length;

        shell.say('\x1b[?2004h\r\n› ');
        async.flushMicrotasks();
        expect(send('one'), isTrue);
        expect(terminal.taskWaits, isTrue);
        expect(told, isEmpty, reason: 'not before its Return');
        async.elapse(const Duration(milliseconds: 600));
        expect(told, ['one sent']);
        expect(returns(), 1);

        // A list of codex's over the composer before the Return, an
        // approval say: the Return waits for it to go (the second review
        // of task 277, finding 4), and goes if codex's draft is the words
        // pasted, whole (the third, finding 1).
        String? draft;
        codexHandsItsDraft(world, terminal, shell, () => draft);
        expect(send('two'), isTrue);
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 5));
        expect(told, ['one sent'], reason: 'neither yet');
        expect(terminal.taskWaits, isTrue);
        expect(returns(), 1, reason: 'no Return into the list');
        draft = 'two';
        shell.say('\x1b[2J\x1b[H› two');
        async.elapse(const Duration(milliseconds: 500));
        expect(
          shell.written.indexOf(codexEditorKey),
          inInclusiveRange(0, shell.written.lastIndexOf('\r')),
          reason: 'its draft asked before the Return',
        );
        expect(told, ['one sent', 'two sent']);
        expect(returns(), 2);

        // Back with other words than these, which begin as they do: not
        // sent, and the words given up on.
        expect(send('Saqlume: a word on task 5'), isTrue);
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 1));
        draft = 'Saqlume: a word on task 6';
        shell.say('\x1b[2J\x1b[H› Saqlume: a word on task 6');
        async.elapse(const Duration(milliseconds: 500));
        expect(told.last, 'Saqlume: a word on task 5 dropped');
        expect(returns(), 2);

        // Back with the words and more of the owner's after them: not
        // these words alone, not sent.
        expect(send('mine'), isTrue);
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 1));
        draft = 'mine and the owner\'s';
        shell.say("\x1b[2J\x1b[H› mine and the owner's");
        async.elapse(const Duration(milliseconds: 500));
        expect(told.last, 'mine dropped');
        expect(returns(), 2);

        // A codex that does not hand its draft over: no telling, not sent.
        expect(send('again'), isTrue);
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 1));
        draft = null;
        shell.say('\x1b[2J\x1b[H› again');
        async.elapse(const Duration(seconds: 2));
        expect(told.last, 'again dropped');
        expect(returns(), 2);

        // The composer back empty: the words went or were wiped, and no
        // Return sends what is not there.
        expect(send('three'), isTrue);
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 1));
        shell.say('\x1b[2J\x1b[H› ');
        async.elapse(const Duration(milliseconds: 300));
        expect(told.last, 'three dropped');
        expect(returns(), 2);

        // A list that does not go in ninety seconds: given up on.
        expect(send('four'), isTrue);
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 89));
        expect(told.last, 'three dropped');
        async.elapse(const Duration(seconds: 2));
        expect(told.last, 'four dropped');
        expect(returns(), 2);

        // The terminal closed before the Return: dropped at once, and no
        // Return after.
        shell.say('\x1b[2J\x1b[H› ');
        async.flushMicrotasks();
        expect(send('five'), isTrue);
        conductor.closeTerminal(terminal.id);
        expect(told.last, 'five dropped');
        async.elapse(const Duration(milliseconds: 600));
        expect(told, [
          'one sent',
          'two sent',
          'Saqlume: a word on task 5 dropped',
          'mine dropped',
          'again dropped',
          'three dropped',
          'four dropped',
          'five dropped',
        ]);
        expect(returns(), 2);
        async.elapse(const Duration(seconds: 3));
      });
    });

    // Task 474: a letter typed in the half second before the Return went to
    // codex with the window's words.
    test("what the owner types before a task's Return goes after it", () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final told = <String>[];
        bool send(String text) => terminal.sendTask(
          text,
          onSent: () => told.add('$text sent'),
          onDropped: () => told.add('$text dropped'),
        );
        void key(String data) => terminal.shell.terminal.onOutput!(data);
        String pasted(String text) => '\x1b[200~$text\x1b[201~';

        shell.say('\x1b[?2004h\r\n› ');
        async.flushMicrotasks();
        shell.written.clear();
        expect(send('one'), isTrue);
        async.elapse(const Duration(milliseconds: 300));
        key('a');
        // An answer of the terminal's own waits for nothing.
        key('\x1b[4;3R');
        key('b');
        key('\r');
        // A second task joins the first, before the owner's keys.
        expect(send('two'), isTrue);
        expect(shell.written, [pasted('one'), '\x1b[4;3R', pasted('two')]);
        async.elapse(const Duration(milliseconds: 600));
        expect(shell.written.skip(3), ['\r', 'a', 'b', '\r']);
        expect(told, ['one sent', 'two sent']);
        key('c');
        expect(shell.written.last, 'c', reason: 'nothing waits any more');

        // A list over the composer takes its keys at once; those pressed
        // before it wait for the composer and the Return.
        String? draft;
        codexHandsItsDraft(world, terminal, shell, () => draft);
        shell.say('\x1b[2J\x1b[H› ');
        async.flushMicrotasks();
        shell.written.clear();
        expect(send('three'), isTrue);
        key('d');
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 1));
        key('2');
        expect(shell.written, [pasted('three'), '2']);
        draft = 'three';
        shell.say('\x1b[2J\x1b[H› three');
        async.elapse(const Duration(milliseconds: 500));
        expect(shell.written.skip(2), [codexEditorKey, '\r', 'd']);
        expect(told.last, 'three sent');

        // Given up on under the list, the keys go nowhere there: one would
        // choose. They wait for the composer, all but the Return, which
        // would send the words given up on (the first review of task 474).
        shell.say('\x1b[2J\x1b[H› ');
        async.flushMicrotasks();
        shell.written.clear();
        expect(send('four'), isTrue);
        key('1');
        key('\r');
        key('e');
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 92));
        expect(told.last, 'four dropped');
        expect(shell.written, [pasted('four')]);
        key('2');
        expect(shell.written, [pasted('four'), '2']);
        shell.say('\x1b[2J\x1b[H› four');
        async.flushMicrotasks();
        expect(shell.written.skip(2), ['1', 'e']);
        key('f');
        expect(shell.written.last, 'f', reason: 'nothing waits any more');

        // The composer back, its draft not the words: given up on, and the
        // owner's Return among the keys sends no draft of both.
        draft = null;
        shell.say('\x1b[2J\x1b[H› ');
        async.flushMicrotasks();
        shell.written.clear();
        expect(send('six'), isTrue);
        key('g');
        key('\r');
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 1));
        shell.say('\x1b[2J\x1b[H› six');
        async.elapse(const Duration(seconds: 2));
        expect(told.last, 'six dropped');
        expect(shell.written, [pasted('six'), codexEditorKey, 'g']);

        // Codex left under the list: what was typed for it runs nowhere.
        shell.say(
          '\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07'
          '\x1b[2J\x1b[H› ',
        );
        async.flushMicrotasks();
        shell.written.clear();
        expect(send('seven'), isTrue);
        key('h');
        shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
        async.elapse(const Duration(seconds: 92));
        shell.say('\x1b[2J\x1b[H\x1b]133;D;0\x07\x1b]133;A\x07% ');
        async.elapse(const Duration(seconds: 1));
        shell.say('\x1b[2J\x1b[H› ');
        async.elapse(const Duration(seconds: 1));
        expect(shell.written, [pasted('seven')]);

        // The owner's own Return sends the words at once.
        shell.say('\x1b[2J\x1b[H› ');
        async.flushMicrotasks();
        shell.written.clear();
        expect(send('five'), isTrue);
        key('\r');
        expect(shell.written, [pasted('five'), '\r']);
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    // The review of task 518, findings 1 and 2: the answers to a question of
    // codex's went with a prompt sent within the half second, and by
    // themselves once their turn had ended.
    test('a task that stands alone takes no other with it, and is wiped off '
        'the composer once it stands no more', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final told = <String>[];
        var stands = true;
        bool send(String text, {bool alone = false}) => terminal.sendTask(
          text,
          stands: alone ? () => stands : null,
          onSent: () => told.add('$text sent'),
          onDropped: () => told.add('$text dropped'),
        );
        String pasted(String text) => '\x1b[200~$text\x1b[201~';
        void composer(String words) {
          shell.say(
            '\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07'
            '\x1b[?2004h\x1b[2J\x1b[H› $words',
          );
          async.flushMicrotasks();
          shell.written.clear();
        }

        composer('');
        expect(send('answer', alone: true), isTrue);
        expect(send('prompt'), isFalse);
        terminal.afterTask((open) {
          expect(open, isTrue);
          expect(send('prompt'), isTrue);
        });
        terminal.shell.terminal.onOutput!('k');
        async.elapse(const Duration(milliseconds: 600));
        expect(shell.written, [pasted('answer'), '\r', pasted('prompt')]);
        async.elapse(const Duration(milliseconds: 600));
        expect(shell.written.skip(3), ['\r', 'k'], reason: 'the key last');
        expect(told, ['answer sent', 'prompt sent']);

        // Not beside one that waits either.
        composer('');
        expect(send('one'), isTrue);
        expect(send('answer', alone: true), isFalse);
        async.elapse(const Duration(milliseconds: 600));

        // The question goes before the Return: wiped, not sent.
        composer('');
        expect(send('late', alone: true), isTrue);
        shell.say('\x1b[2J\x1b[H› late');
        stands = false;
        async.elapse(const Duration(milliseconds: 600));
        expect(shell.written, [pasted('late'), '\x03']);
        expect(told.last, 'late dropped');

        // Nothing of it on the composer: Ctrl+C there would cut the turn.
        composer('');
        expect(send('gone', alone: true), isTrue);
        async.elapse(const Duration(milliseconds: 600));
        expect(shell.written, [pasted('gone')]);

        // The terminal closed: what waited for it is told so.
        stands = true;
        composer('');
        expect(send('answer', alone: true), isTrue);
        bool? open;
        terminal.afterTask((is_) => open = is_);
        conductor.closeTerminal(terminal.id);
        expect(open, isFalse);
        async.elapse(const Duration(seconds: 3));
      });
    });

    // Task 367: a session's suggestion `! <command>` puts codex's composer
    // into its shell mode, marked `!` for `›`, and its Return runs it.
    test("a command pasted into codex's composer is run by its Return, its "
        'line in shell mode', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final told = <String>[];
        bool send(String text) => terminal.sendTask(
          text,
          onSent: () => told.add('$text sent'),
          onDropped: () => told.add('$text dropped'),
        );
        int returns() => shell.written.where((each) => each == '\r').length;
        // Codex 0.178.0 redraws its composer so as the paste goes in.
        void shellMode(String words) => shell.say('\r\x1b[2K!  $words');

        shell.say('\x1b[?2004h\r\n› ');
        async.flushMicrotasks();
        expect(send('! echo done && pwd'), isTrue);
        shellMode('echo done && pwd');
        async.elapse(const Duration(milliseconds: 600));
        expect(told, ['! echo done && pwd sent']);
        expect(returns(), 1);

        // Words not a command, in a line the owner put into shell mode:
        // no Return runs them.
        shell.say('\r\n› ');
        async.flushMicrotasks();
        expect(send('look'), isTrue);
        shellMode('ls look');
        async.elapse(const Duration(seconds: 91));
        expect(told.last, 'look dropped');
        expect(returns(), 1);

        // A command whose words the line does not read: the owner's in it
        // before them, say. Not run.
        shell.say('\r\n› ');
        async.flushMicrotasks();
        expect(send('! date'), isTrue);
        shellMode('rm -rf build date');
        async.elapse(const Duration(seconds: 91));
        expect(told.last, '! date dropped');
        expect(returns(), 1);
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    test("a task waiting for codex's Return as the app quits is dropped", () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        var sent = 0;
        var dropped = 0;
        shell.say('\x1b[?2004h\r\n› ');
        async.flushMicrotasks();
        expect(
          terminal.sendTask(
            'one',
            onSent: () => sent++,
            onDropped: () => dropped++,
          ),
          isTrue,
        );
        unawaited(conductor.releaseAll());
        expect(dropped, 1, reason: 'at once, before the app goes');
        async.elapse(const Duration(seconds: 3));
        expect(sent, 0);
        expect(dropped, 1);
      });
    });

    /// The owner's word of 2026-10-22: «перезапуск окна потерял всё
    /// содержимое терминала».
    test('what it printed is kept a moment after and as the app quits, '
        'and read back above its next shell', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final kept = File(
          '${world.shellRoot}/terminals/${terminal.id}/screen.ans',
        );

        shell.say('\x1b]133;A\x07% \x1b]133;B\x07');
        expect(terminal.shell.keepsOutput, isFalse, reason: 'nothing run');
        shell.say(
          'ls\r\n\x1b]133;C\x07hello \x1b[31mred\x1b[0m\r\n'
          '\x1b]133;D;0\x07\x1b]133;A\x07% \x1b]133;B\x07',
        );
        async.flushMicrotasks();
        expect(terminal.shell.keepsOutput, isTrue);
        expect(kept.existsSync(), isFalse, reason: 'not at once');

        async.elapse(const Duration(seconds: 2));
        expect(kept.readAsStringSync(), contains('hello'));

        // Quit while a command prints: its prompt's line stays.
        shell.say('make\r\n\x1b]133;C\x07more\r\n');
        async.flushMicrotasks();
        unawaited(conductor.releaseAll());
        async.flushMicrotasks();
        final screen = kept.readAsStringSync();
        expect(screen, contains('% ls\r\n'));
        expect(screen, contains('hello \x1b[0;31mred\x1b[0m'));
        expect(screen, contains('more'));
        async.elapse(const Duration(seconds: 3));

        // The next run: kept before its shell starts, read back when it does.
        final next = _conductor(async, world)
          ..restoreTerminals([
            (id: terminal.id, folder: '/Users/owner', routine: null),
          ]);
        final again = next.shellTerminals.single;
        expect(again.shell.keepsOutput, isTrue);
        unawaited(
          again.shell.start(
            folder: again.startsIn,
            columns: 80,
            rows: 24,
            restored: (_, {required thisRun}) => 'kept before',
          ),
        );
        async.flushMicrotasks();
        final lines = [
          for (var y = 0; y < again.shell.terminal.buffer.height; y++)
            again.shell.terminal.buffer.lines[y].getText().trimRight(),
        ];
        expect(lines.take(5), [
          '% ls',
          'hello red',
          '% make',
          'more',
          'kept before',
        ]);
        unawaited(next.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    /// The owner's word of 2026-10-22: «можем подсказки не сохранять, чтобы
    /// не накапливались?».
    test('its hints are not kept, nor the line of the screen read back while '
        'nothing came after it', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        addTearDown(world.cleanUp);
        const hints = (
          none: 'hint none',
          empty: 'hint empty',
          kept: 'hint kept',
        );
        final first = _conductor(async, world);
        final terminal = first.openTerminal('/Users/owner');
        final kept = File(
          '${world.shellRoot}/terminals/${terminal.id}/screen.ans',
        )..createSync(recursive: true);
        kept.writeAsStringSync('hello\r\n');

        unawaited(
          terminal.shell.start(
            folder: terminal.startsIn,
            columns: 80,
            rows: 24,
            hints: hints,
            restored: (_, {required thisRun}) => 'kept before',
          ),
        );
        async.flushMicrotasks();
        final shell = world.ptys.last;
        String line(int y) =>
            terminal.shell.terminal.buffer.lines[y].getText().trimRight();
        expect(
          [line(0), line(1), line(2)],
          ['hello', 'kept before', 'hint none'],
        );

        shell.say('\x1b]133;A\x07% \x1b]133;B\x07');
        async.elapse(const Duration(seconds: 2));
        expect(kept.readAsStringSync(), 'hello\r\n', reason: 'nothing ran');

        shell.say(
          'pwd\r\n\x1b]133;C\x07/Users/owner\r\n'
          '\x1b]133;D;0\x07\x1b]133;A\x07% \x1b]133;B\x07',
        );
        async.elapse(const Duration(seconds: 2));
        final screen = kept.readAsStringSync();
        expect(screen, contains('kept before'), reason: 'a command came after');
        expect(screen, contains('% pwd'));
        expect(screen, isNot(contains('hint')));
        unawaited(first.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    /// `docs/records/2026-10-31-screen-cache-report.md`: the text of its
    /// scrollback's lines is worked out once, and a resize puts lines of it
    /// back where the cursor reaches them.
    test('a line of its scrollback written over on a taller screen is kept '
        'as it is now', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final kept = File(
          '${world.shellRoot}/terminals/${terminal.id}/screen.ans',
        );

        shell.say('\x1b]133;A\x07% \x1b]133;B\x07');
        shell.say('seq\r\n\x1b]133;C\x07');
        for (var i = 0; i < 40; i++) {
          shell.say('line $i\r\n');
        }
        async.elapse(const Duration(seconds: 2));
        expect(kept.readAsStringSync(), contains('line 9\r\n'));

        // Ten lines of the scrollback come back on a taller screen; the
        // program writes over the first of them and the screen goes back.
        final screen = terminal.shell.terminal;
        screen.resize(80, 34);
        shell.say('\x1b[33A\rwritten over\x1b[K\x1b[33B');
        async.flushMicrotasks();
        screen.resize(80, 24);
        shell.say('line 40\r\n');
        async.elapse(const Duration(seconds: 2));

        final text = kept.readAsStringSync();
        expect(text, contains('written over'));
        expect(text, terminalScreen(screen));
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    /// The owner's word of 2026-11-01: with the app's data going to the
    /// Trash, the terminals close first, and nothing of them is kept.
    test('let go before the data goes, it keeps no screen', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final kept = File(
          '${world.shellRoot}/terminals/${terminal.id}/screen.ans',
        );
        shell.say('\x1b]133;A\x07% \x1b]133;B\x07');
        shell.say('make\r\n\x1b]133;C\x07more\r\n');
        async.flushMicrotasks();

        var done = false;
        unawaited(conductor.letGoBeforeDataGoes().then((_) => done = true));
        async.flushMicrotasks();
        expect(shell.signals, [ConsoleSignal.hangUp]);
        expect(done, isFalse, reason: 'waits for the shell to end');
        async.elapse(const Duration(seconds: 10));

        expect(done, isTrue);
        expect(kept.existsSync(), isFalse);
      });
    });

    test('closed by the owner, it writes nothing more', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final kept = File(
          '${world.shellRoot}/terminals/${terminal.id}/screen.ans',
        );

        shell.say('hello\r\n');
        async.flushMicrotasks();
        conductor.closeTerminal(terminal.id);
        async.elapse(const Duration(seconds: 3));

        expect(kept.existsSync(), isFalse);
      });
    });

    /// A loop of the shell's own has no child for the kernel to name: the
    /// shell's marks say it runs, and its line names it.
    test('a command of the shell\'s own is named while it runs', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);
        final token = world.spawns.single.environment['SAQLUME_TOKEN']!;
        List<String>? busy;
        void ask() {
          busy = null;
          unawaited(terminal.shell.readBusy().then((names) => busy = names));
          async.flushMicrotasks();
        }

        shell.say('\x1b]133;A\x07% \x1b]133;B\x07');
        shell.say('\x1b]7701;$token;while true; do :; done\x07');
        ask();
        expect(busy, isEmpty, reason: 'at its prompt');

        shell.say('\r\n\x1b]133;C\x07');
        ask();
        expect(busy, ['while']);

        world.children[shell.pid] = ['sleep'];
        ask();
        expect(busy, ['sleep'], reason: 'the kernel\'s names first');

        world.children.remove(shell.pid);
        shell.say('\x1b]133;D;130\x07\x1b]133;A\x07% \x1b]133;B\x07');
        ask();
        expect(busy, isEmpty);
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('exit in its shell closes it', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);

        shell.leave();
        async.elapse(const Duration(seconds: 3));

        expect(conductor.shellTerminals, isEmpty);
        expect(conductor.terminal(terminal.id), isNull);
        expect(world.journal, contains('terminal ${terminal.id}: closed'));
      });
    });

    test('one whose shell failed to start stays, to start again', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()..spawnThrows = true;
        addTearDown(world.cleanUp);
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');

        unawaited(terminal.shell.start(columns: 80, rows: 24));
        async.flushMicrotasks();

        expect(terminal.shell.state, isA<BottomFailed>());
        expect(conductor.shellTerminals, [terminal]);
      });
    });

    test('closing it takes its row at once and hangs up its shell', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);

        conductor.closeTerminal(terminal.id);
        async.flushMicrotasks();

        expect(conductor.shellTerminals, isEmpty);
        expect(shell.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(seconds: 3));
        conductor.closeTerminal(terminal.id);
        expect(shell.signals, [ConsoleSignal.hangUp, ConsoleSignal.kill]);
      });
    });

    test('the ones remembered come back as rows, each once', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);

        conductor.restoreTerminals([
          (id: 't0000000a', folder: '/Users/owner/work/panel', routine: null),
          (id: '../../etc', folder: '/Users/owner', routine: null),
          (id: 't0000000a', folder: '/Users/owner', routine: null),
          (id: 't0000000b', folder: '/Users/owner', routine: null),
        ]);

        expect(
          [for (final terminal in conductor.shellTerminals) terminal.id],
          ['t0000000a', 't0000000b'],
        );
        expect(
          conductor.shellTerminals.first.startsIn,
          '/Users/owner/work/panel',
        );
        expect(world.spawns, isEmpty);
      });
    });

    test('they take no room within the limit of consoles', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world, limit: 2);
        final terminal = conductor.openTerminal('/Users/owner');
        final shell = started(async, world, terminal);

        _open(async, conductor, _job(0));
        _open(async, conductor, _job(1));
        _open(async, conductor, _job(2));
        async.elapse(const Duration(seconds: 3));

        expect(conductor.consoles, hasLength(2));
        expect(conductor.shellTerminals, [terminal]);
        expect(shell.signals, isEmpty);
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    test('busyTerminals names only those whose shells run something', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final busy = conductor.openTerminal('/Users/owner');
        final busyShell = started(async, world, busy);
        final idle = conductor.openTerminal('/Users/owner');
        started(async, world, idle);
        conductor.openTerminal('/Users/owner');
        world.children[busyShell.pid] = ['flutter'];

        List<({ShellTerminal terminal, List<String> programs, bool bottom})>?
        found;
        unawaited(conductor.busyTerminals().then((busy) => found = busy));
        async.flushMicrotasks();

        expect(found, hasLength(1));
        expect(found!.single.terminal, same(busy));
        expect(found!.single.programs, ['flutter']);
        expect(found!.single.bottom, isFalse);
        unawaited(conductor.releaseAll());
        async.elapse(const Duration(seconds: 3));
      });
    });

    test("a terminal's bottom terminal is its own, named with it when busy, "
        'and goes with it', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld();
        final conductor = _conductor(async, world);
        final terminal = conductor.openTerminal('/Users/owner');
        started(async, world, terminal);
        expect(conductor.existingTerminalBottomOf(terminal), isNull);

        final bottom = conductor.terminalBottomOf(terminal);
        expect(conductor.terminalBottomOf(terminal), same(bottom));
        expect(conductor.existingTerminalBottomOf(terminal), same(bottom));
        unawaited(bottom.start(folder: '/Users/owner', columns: 80, rows: 24));
        async.flushMicrotasks();
        final bottomShell = world.ptys.last;
        expect(
          world.spawns.last.environment['SAQLUME_HISTFILE'],
          endsWith('/terminals/${terminal.id}/bottom/.zsh_history'),
        );
        world.children[bottomShell.pid] = ['npm'];

        List<({ShellTerminal terminal, List<String> programs, bool bottom})>?
        found;
        unawaited(conductor.busyTerminals().then((busy) => found = busy));
        async.flushMicrotasks();
        expect(found, hasLength(1));
        expect(found!.single.terminal, same(terminal));
        expect(found!.single.programs, ['npm']);
        expect(found!.single.bottom, isTrue);

        conductor.closeTerminal(terminal.id);
        async.flushMicrotasks();
        expect(bottomShell.signals, [ConsoleSignal.hangUp]);
        expect(conductor.existingTerminalBottomOf(terminal), isNull);
        async.elapse(const Duration(seconds: 5));
      });
    });

    /// The owner's word of 2026-10-30, «делай первый»: codex gone, its
    /// terminal's shell at its prompt goes too, and one running a command
    /// stays in sight until the command ends.
    group('codex gone from a terminal', () {
      ({ShellTerminal terminal, BottomTerminal bottom, FakeConsolePty shell})
      withBottom(FakeAsync async, FakeConsoleWorld world, ConsoleConductor c) {
        final terminal = c.openTerminal('/Users/owner');
        started(async, world, terminal);
        final bottom = c.terminalBottomOf(terminal);
        unawaited(bottom.start(folder: '/Users/owner', columns: 80, rows: 24));
        async.flushMicrotasks();
        return (terminal: terminal, bottom: bottom, shell: world.ptys.last);
      }

      test('a bottom shell at its prompt goes with it', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final conductor = _conductor(async, world);
          final (:terminal, :bottom, :shell) = withBottom(
            async,
            world,
            conductor,
          );

          conductor.codexIn({});
          async.flushMicrotasks();
          expect(shell.signals, isEmpty, reason: 'codex was never seen');

          conductor.codexIn({terminal});
          conductor.codexIn({});
          async.flushMicrotasks();
          expect(shell.signals, [ConsoleSignal.hangUp]);
          expect(conductor.existingTerminalBottomOf(terminal), isNull);
          expect(conductor.bottomOutlivesCodex(terminal), isFalse);
          expect(conductor.terminalBottomOf(terminal), isNot(same(bottom)));
          async.elapse(const Duration(seconds: 5));
        });
      });

      test('one running a command stays until it ends', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final conductor = _conductor(async, world);
          final (:terminal, :bottom, :shell) = withBottom(
            async,
            world,
            conductor,
          );
          world.children[shell.pid] = ['npm'];
          unawaited(bottom.readBusy());
          async.flushMicrotasks();

          conductor.codexIn({terminal});
          conductor.codexIn({});
          async.flushMicrotasks();
          expect(shell.signals, isEmpty);
          expect(conductor.bottomOutlivesCodex(terminal), isTrue);

          world.children[shell.pid] = [];
          unawaited(bottom.readBusy());
          async.flushMicrotasks();
          expect(shell.signals, [ConsoleSignal.hangUp]);
          expect(conductor.bottomOutlivesCodex(terminal), isFalse);
          async.elapse(const Duration(seconds: 5));
        });
      });

      test('codex back before the command ends keeps the shell', () {
        fakeAsync((async) {
          final world = FakeConsoleWorld();
          final conductor = _conductor(async, world);
          final (:terminal, :bottom, :shell) = withBottom(
            async,
            world,
            conductor,
          );
          world.children[shell.pid] = ['npm'];
          unawaited(bottom.readBusy());
          async.flushMicrotasks();

          conductor.codexIn({terminal});
          conductor.codexIn({});
          conductor.codexIn({terminal});
          world.children[shell.pid] = [];
          unawaited(bottom.readBusy());
          async.flushMicrotasks();
          expect(shell.signals, isEmpty);
          expect(conductor.existingTerminalBottomOf(terminal), same(bottom));
          expect(conductor.bottomOutlivesCodex(terminal), isFalse);
          unawaited(conductor.releaseAll());
          async.elapse(const Duration(seconds: 5));
        });
      });
    });

    test('releaseAll hangs up the terminals too, and one on its way out', () {
      fakeAsync((async) {
        final world = FakeConsoleWorld()..leavesOnSignal = {};
        final conductor = _conductor(async, world);
        final first = conductor.openTerminal('/Users/owner');
        final firstShell = started(async, world, first);
        final second = conductor.openTerminal('/Users/owner');
        final secondShell = started(async, world, second);
        conductor.closeTerminal(second.id);
        async.flushMicrotasks();

        unawaited(conductor.releaseAll());
        async.flushMicrotasks();

        expect(firstShell.signals, [ConsoleSignal.hangUp]);
        expect(secondShell.signals, [ConsoleSignal.hangUp]);
        async.elapse(const Duration(seconds: 5));
        expect(firstShell.signals, [ConsoleSignal.hangUp], reason: 'no kill');
      });
    });
  });
}
