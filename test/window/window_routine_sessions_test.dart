import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/console/console_view.dart';
import 'package:saqlume/core/ipc/routine_calls.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launch_memory.dart';
import 'package:saqlume/window/window_routine_sessions.dart';

import '../support/claude_screens.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_launch_store.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';
import '../support/window_consoles.dart';

/// A periodic run's session the helper asks for (task 84): started past
/// the dialog and out of sight, the centre left as the owner has it. See
/// «Запуск сессией агента» of
/// `docs/records/2026-12-13-periodic-tasks-design.md`.
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  const project = '/Users/owner/work/mail';

  RoutineLaunchOrder order({
    AgentVendor agent = AgentVendor.claude,
    String folder = project,
    String? login,
    String? model,
  }) => RoutineLaunchOrder(
    project: folder,
    run: 'check-mail-3',
    agent: agent,
    prompt: 'Run check-mail-3 of routine check-mail',
    login: login,
    model: model,
  );

  Future<LaunchController> launches({bool? trusts = true}) async {
    final launches = LaunchController(
      store: FakeLaunchStore(
        const LaunchMemory(
          seeded: true,
          logins: [
            LaunchLogin(directory: '/Users/owner/.claude-work'),
            LaunchLogin.shared,
          ],
        ).encode(),
      ),
      home: '/Users/owner',
      listHome: () async => const [],
      folderExists: (_) => true,
      agents: () async => const [AgentVendor.claude, AgentVendor.codex],
      claudeTrust: (_) async => trusts,
      realFolder: (folder) async => folder,
    );
    addTearDown(launches.dispose);
    await launches.load();
    return launches;
  }

  Finder inCentre(Finder what) => find.descendant(
    of: find.byKey(const Key('window-centre')),
    matching: what,
  );

  testWidgets("Claude Code's starts with its name, login and model, and "
      'the centre stays as it was', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: await launches(),
    );
    final calls = opened.controller.routineCalls!;

    expect(
      await calls.launch(order(login: '~/.claude-work', model: 'opus')),
      isNull,
    );
    await tester.pump();

    final spawn = opened.consoles.world.spawns.single;
    expect(spawn.arguments, [
      '--bg',
      '--name=mail@check-mail·3',
      '--model',
      'opus',
      '--',
      'Run check-mail-3 of routine check-mail',
    ]);
    expect(spawn.workingDirectory, project);
    expect(
      spawn.environment['CLAUDE_SECURESTORAGE_CONFIG_DIR'],
      '/Users/owner/.claude-work',
      reason: "the login the owner keeps, by its folder's text",
    );
    expect(opened.consoles.conductor.shown, isNull);
    expect(opened.controller.centreLaunches, isFalse);
    expect(inCentre(find.byType(ConsoleView)), findsNothing);
    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
    expect(
      opened.launches.memory.launches,
      isEmpty,
      reason: 'the owner chose none of it',
    );
  });

  testWidgets('a folder Claude Code does not trust, and the home, are '
      'refused', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: await launches(trusts: false),
    );
    final calls = opened.controller.routineCalls!;

    expect(await calls.launch(order()), 'folder_not_trusted');
    expect(
      await calls.launch(order(folder: '/Users/owner')),
      'folder_not_trusted',
    );
    expect(await calls.launch(order(folder: 'work/mail')), 'no_folder');
    await tester.pump();
    expect(opened.consoles.world.spawns, isEmpty);
  });

  testWidgets("codex's runs in a terminal of its own, out of sight", (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: await launches(trusts: false),
    );
    final calls = opened.controller.routineCalls!;

    expect(
      await calls.launch(order(agent: AgentVendor.codex, model: 'gpt-6-luna')),
      isNull,
      reason: "Claude Code's trust is not codex's",
    );
    await tester.pump();

    final terminal = opened.consoles.conductor.shellTerminals.single;
    expect(terminal.forCodex, isTrue);
    expect(terminal.launching?.name, 'mail@check-mail·3');
    expect(
      terminal.launching?.prompt,
      'Run check-mail-3 of routine check-mail',
    );
    expect(opened.controller.centreTerminal, isNull);
    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
    final pty = opened.consoles.world.ptys.single;
    pty.say('\x1b]133;A\x07% \x1b]133;B\x07');
    await tester.pump();
    expect(pty.written.last, "\x05\x15codex -m 'gpt-6-luna'\r");
    await opened.consoles.conductor.releaseAll();
  });

  // The run's console was never shown, and is the first the limit lets go:
  // the words go in through one brought up unseen (task 399).
  testWidgets("words for a run's session with no console go through one "
      'brought up unseen', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    const job = '7a1b2c3d';
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'run',
            vendor: 'claude',
            state: 'waitingInput',
            conversationId: 'conv-r',
            jobId: job,
            own: true,
          ),
        ],
        liveSessions: ['claude conv-r'],
      ),
    );
    final conductor = opened.consoles.conductor;
    expect(conductor.consoleShowing(job), isNull);

    bool? said;
    unawaited(
      opened.controller.routineCalls!
          .say(
            const RoutineSayOrder(
              project: project,
              run: 'check-mail-3',
              holder: 'claude conv-r',
              text: 'Saqlume: go on',
            ),
          )
          .then((answer) => said = answer),
    );
    await tester.pump();
    await ttyIn(tester, conductor.consoleShowing(job)!);
    expect(world.spawns.single.arguments, ['attach', job]);
    expect(conductor.shown, isNull, reason: 'unseen');
    expect(said, isNull);

    world.ptys.single.say(claudePrompt);
    for (var turn = 0; turn < 30; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(world.ptys.single.written.join(), contains('Saqlume: go on'));
    expect(said, isTrue);
    expect(conductor.shown, isNull, reason: 'still unseen');
    await hostAsks(tester, 'beforeQuit');
  });

  testWidgets('the window gone, nobody answers', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    expect(opened.controller.routineCalls, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(opened.controller.routineCalls, isNull);
  });

  group('the login of a run of Claude Code', () {
    const work = LaunchLogin(directory: '/Users/owner/.claude-work');
    const memory = LaunchMemory(
      seeded: true,
      logins: [work, LaunchLogin.shared],
    );

    LaunchLogin of(
      String? typed, {
      LaunchMemory memory = memory,
      List<AgentSession> sessions = const [],
    }) => routineLogin(memory, project, typed, sessions, home: '/Users/owner');

    test('is the one its folder names, `~` the home', () {
      expect(of('~/.claude-work'), same(work));
      expect(of('/Users/owner/.claude-work/'), same(work));
      expect(of('~/.claude-new').directory, '/Users/owner/.claude-new');
    });

    test('none typed, is the one the folder was launched with, else the '
        'shared, else the first shown', () {
      expect(of(null), LaunchLogin.shared);
      final launched = memory.launched(project, work, DateTime.utc(2026));
      expect(of(' ', memory: launched), same(work));
      const hidden = LaunchMemory(
        seeded: true,
        logins: [work, LaunchLogin(hidden: true)],
      );
      expect(of(null, memory: hidden), same(work));
    });

    test('shared, chosen as such, is the shared one, whatever a new '
        'session in the folder is offered (review round 1)', () {
      final launched = memory.launched(project, work, DateTime.utc(2026));
      expect(of(routineSharedLogin, memory: launched), LaunchLogin.shared);
    });

    group(
      'none typed, the sessions there under several logins (task 366),',
      () {
        const other = LaunchLogin(directory: '/Users/owner/.claude-home');
        const three = LaunchMemory(
          seeded: true,
          logins: [work, other, LaunchLogin.shared],
        );

        AgentSession session(String slot, {required int minute}) =>
            AgentSession.fromJson({
              ...agentSessionJson(
                id: 'claude-$slot-$minute',
                vendor: 'claude',
                cwd: project,
                accountSlot: slot,
              ),
              'last_hook_event_at': DateTime.utc(
                2026,
                12,
                16,
                10,
                minute,
              ).toIso8601String(),
            });

        final mixed = [session('work', minute: 1), session('home', minute: 2)];

        test('is the one the owner launched with there last', () {
          final launched = three
              .launched(project, other, DateTime.utc(2026))
              .launched(project, work, DateTime.utc(2026, 2));
          expect(of(null, memory: launched, sessions: mixed), same(work));
        });

        test('is that one after a launch of codex there too', () {
          final launched = three
              .launched(project, work, DateTime.utc(2026))
              .launchedCodex(project, DateTime.utc(2026, 2));
          expect(of(null, memory: launched, sessions: mixed), same(work));
        });

        test("without such a launch, is the latest session's", () {
          expect(of(null, memory: three, sessions: mixed), same(other));
          expect(
            of(null, memory: three, sessions: mixed.reversed.toList()),
            same(other),
            reason: 'by its time, not by its place among the rows',
          );
          final elsewhere = three.launched(
            '/Users/owner/work/other',
            work,
            DateTime.utc(2026),
          );
          expect(of(null, memory: elsewhere, sessions: mixed), same(other));
        });

        test('passes over a login hidden or gone from the list', () {
          final hidden = LaunchMemory(
            seeded: true,
            logins: [work, other.hiding(true), LaunchLogin.shared],
            launches: [
              LaunchRecord(
                folder: project,
                at: DateTime.utc(2026),
                login: other.key,
              ),
            ],
          );
          expect(
            of(null, memory: hidden, sessions: mixed),
            same(work),
            reason: 'neither the launch nor the latest session is shown',
          );
          expect(
            of(
              null,
              memory: three,
              sessions: [...mixed, session('gone', minute: 3)],
            ),
            same(other),
          );
        });

        test('is the shared one when nothing else is left', () {
          expect(
            of(
              null,
              memory: three,
              sessions: [
                session('gone', minute: 1),
                session('lost', minute: 2),
              ],
            ),
            LaunchLogin.shared,
          );
        });

        test('a login typed stays the one', () {
          final launched = three.launched(project, work, DateTime.utc(2026));
          expect(
            of(routineSharedLogin, memory: launched, sessions: mixed),
            LaunchLogin.shared,
          );
          expect(
            of('~/.claude-home', memory: launched, sessions: mixed),
            same(other),
          );
        });
      },
    );
  });
}
