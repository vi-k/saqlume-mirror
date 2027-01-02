import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/console/conversation_prompt.dart'
    show conversationPromptDrafts, promptDraftKey;
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/job_login.dart';
import 'package:saqlume/console/job_removal.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/panel/panel_host.dart';

import '../support/claude_screens.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_consoles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppController controllerFor(FakeHelper helper) {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  /// One window now: a block pressed in a side opens its page in the centre
  /// of the same window, by the controller, with no host in between.
  test('a press in a side opens its page in the centre', () {
    final controller = controllerFor(FakeHelper());

    WindowPanelHost(controller, windowConsoles().conductor).openSection(
      DashboardSection.settings,
      anchor: DashboardAnchor.agentSections,
      folder: '/Users/tester/work',
      session: 'session-1',
    );

    expect(controller.section, DashboardSection.settings);
    expect(controller.anchor, DashboardAnchor.agentSections);
    expect(controller.sectionAsk, (
      folder: '/Users/tester/work',
      session: 'session-1',
    ));
  });

  /// Decision 1 of `2026-10-17-new-session-dialog-plan.md`: «+» on a
  /// side is the window's to answer, with the picker and the dialog it owns.
  test('a new session is asked of the window', () {
    final controller = controllerFor(FakeHelper());
    final starts = <NewSessionStart>[];
    final side = WindowPanelHost(
      controller,
      windowConsoles().conductor,
      const NativeControl(),
      starts.add,
    );

    side.newSession(const NewSessionInFolder('~/work', sectionId: 'sec-1'));

    expect(starts.single, isA<NewSessionInFolder>());
    expect((starts.single as NewSessionInFolder).sectionId, 'sec-1');
    expect(controller.section, DashboardSection.overview);
  });

  /// `docs/backlog.md`, «Терминалы»: «+ терминал» на заголовке
  /// раздела-папки.
  test('a terminal asked in a folder opens there and comes into the centre, '
      'and a folder of another shape opens none', () {
    final controller = controllerFor(FakeHelper());
    final consoles = windowConsoles();
    final side = WindowPanelHost(controller, consoles.conductor);

    side.newTerminalIn('~/work/panel');

    final terminal = consoles.conductor.shellTerminals.single;
    expect(terminal.folder, '${consoles.conductor.home}/work/panel');
    expect(controller.centreTerminal, terminal.id);

    side.newTerminalIn('work');
    expect(consoles.conductor.shellTerminals, [terminal]);
  });

  /// Decision 4 of the step 2 plan: a job with no terminal opens in the
  /// console in the centre, and the console is Flutter's own.
  test('a job opens its console in the centre without the host', () async {
    final host = FakeNativeHost();
    final controller = controllerFor(FakeHelper());
    final consoles = windowConsoles();
    final side = WindowPanelHost(controller, consoles.conductor);

    expect(await side.openConsole('975e0f1b'), isTrue);

    expect(controller.centreJob, '975e0f1b');
    expect(consoles.conductor.shown?.job, '975e0f1b');
    expect(consoles.world.spawns.single.arguments, ['attach', '975e0f1b']);
    expect(host.calls, isEmpty);
  });

  /// `docs/records/2026-10-23-a-session-woken-under-another-login-design.md`,
  /// and the owner's word of 2026-10-28: «на выгруженной сессии пусть кнопка
  /// только меняет акаунт, но не запускает сессию».
  test('an unloaded job moved to a login names it in its file and stays '
      'unloaded', () async {
    final controller = controllerFor(FakeHelper());
    final home = Directory.systemTemp.createTempSync('saqlume-wake-');
    addTearDown(() => home.deleteSync(recursive: true));
    final consoles = windowConsoles(
      world: FakeConsoleWorld()..home = home.path,
    );
    const c2 = LaunchLogin(directory: '/Users/owner/.claude-auth-2');
    final side = WindowPanelHost(
      controller,
      consoles.conductor,
      const NativeControl(),
      (_) {},
      () {},
      NoLinkOpener(),
      () => const [c2],
    );
    final state = File('${home.path}/.claude/jobs/975e0f1b/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '{"providerEnv": {"CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1"}}',
      );

    expect(side.shownLogins, [c2]);
    expect(await side.moveJobUnder('975e0f1b', c2), isA<JobLoginChanged>());

    expect(state.readAsStringSync(), contains('.claude-auth-2'));
    expect(controller.centreJob, isNull);
    expect(consoles.world.spawns, isEmpty);
  });

  /// `docs/records/2026-10-28-a-waiting-session-moved-to-another-login-design.md`:
  /// unloaded first, written after, and its console attached anew — the one
  /// on it had its `claude attach` end with the process.
  test('a waiting job restarted under a login is unloaded, moved and '
      'attached anew', () async {
    final controller = controllerFor(FakeHelper());
    final home = Directory.systemTemp.createTempSync('saqlume-restart-');
    addTearDown(() => home.deleteSync(recursive: true));
    final consoles = windowConsoles(
      world: FakeConsoleWorld()..home = home.path,
    );
    const c2 = LaunchLogin(directory: '/Users/owner/.claude-auth-2');
    final side = WindowPanelHost(controller, consoles.conductor);
    final state = File('${home.path}/.claude/jobs/975e0f1b/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '{"providerEnv": {"CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1"}}',
      );
    await side.openConsole('975e0f1b');
    final before = consoles.conductor.shown;

    expect(await side.restartJobUnder('975e0f1b', c2), isA<JobLoginChanged>());
    await pumpEventQueue();

    expect(consoles.world.unloaded, ['975e0f1b']);
    expect(state.readAsStringSync(), contains('.claude-auth-2'));
    expect(consoles.world.spawns.map((spawn) => spawn.arguments), [
      ['attach', '975e0f1b'],
      ['attach', '975e0f1b'],
    ]);
    expect(consoles.conductor.shown?.job, '975e0f1b');
    expect(consoles.conductor.shown, isNot(same(before)));
    expect(controller.centreJob, '975e0f1b');
  });

  /// `docs/backlog.md`, «Вход»: a second login picked while the first
  /// still restarts the job wrote the file again and attached the console
  /// to the job a second time.
  test('a second login picked while the first is put in place is refused, '
      'and the job is restarted once', () async {
    final controller = controllerFor(FakeHelper());
    final home = Directory.systemTemp.createTempSync('saqlume-twice-');
    addTearDown(() => home.deleteSync(recursive: true));
    final consoles = windowConsoles(
      world: FakeConsoleWorld()..home = home.path,
    );
    const c2 = LaunchLogin(directory: '/Users/owner/.claude-auth-2');
    const c3 = LaunchLogin(directory: '/Users/owner/.claude-auth-3');
    final side = WindowPanelHost(controller, consoles.conductor);
    final state = File('${home.path}/.claude/jobs/975e0f1b/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '{"providerEnv": {"CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1"}}',
      );
    await side.openConsole('975e0f1b');

    final first = side.restartJobUnder('975e0f1b', c2);
    final second = side.restartJobUnder('975e0f1b', c3);
    final moved = side.moveJobUnder('975e0f1b', c3);
    // Nothing else is to bring the job up meanwhile (task 480).
    expect(side.changesLogin('975e0f1b'), isTrue);
    expect(side.changesLogin('0a0b0c0d'), isFalse);

    expect(await second, const JobLoginNotChanged(JobLoginTrouble.changing));
    expect(await moved, const JobLoginNotChanged(JobLoginTrouble.changing));
    expect(await first, isA<JobLoginChanged>());
    expect(side.changesLogin('975e0f1b'), isFalse);
    await pumpEventQueue();

    expect(consoles.world.unloaded, ['975e0f1b']);
    expect(state.readAsStringSync(), contains('.claude-auth-2'));
    expect(consoles.world.spawns.map((spawn) => spawn.arguments), [
      ['attach', '975e0f1b'],
      ['attach', '975e0f1b'],
    ]);

    expect(
      await side.moveJobUnder('975e0f1b', c3),
      isA<JobLoginChanged>(),
      reason: 'once the first is through, the next goes',
    );
    expect(state.readAsStringSync(), contains('.claude-auth-3'));
  });

  /// The owner's word of 2026-10-28: «перед перезапуском сессии надо
  /// проверить, что сессия не стала работающей». Claude Code's file says a
  /// turn goes before the panel's row does.
  test('a job whose file says a turn goes is not unloaded', () async {
    final controller = controllerFor(FakeHelper());
    final home = Directory.systemTemp.createTempSync('saqlume-restart-');
    addTearDown(() => home.deleteSync(recursive: true));
    final consoles = windowConsoles(
      world: FakeConsoleWorld()..home = home.path,
    );
    final side = WindowPanelHost(controller, consoles.conductor);
    const text =
        '{"state": "working", "providerEnv": {"CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1"}}';
    final state = File('${home.path}/.claude/jobs/975e0f1b/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    expect(
      await side.restartJobUnder('975e0f1b', LaunchLogin.shared),
      const JobLoginNotChanged(JobLoginTrouble.atWork),
    );

    expect(consoles.world.unloaded, isEmpty);
    expect(state.readAsStringSync(), text);
    expect(consoles.world.spawns, isEmpty);
  });

  /// Claude Code 2.1.316 left `working` in the file of a job whose turn had
  /// ended: `tempo` idle, nothing in flight (`899affea`, 2026-11-01). The
  /// helper shows that row waiting, and the restart takes it as waiting too.
  test(
    'a job working with its tempo idle and nothing out is restarted',
    () async {
      final controller = controllerFor(FakeHelper());
      final home = Directory.systemTemp.createTempSync('saqlume-restart-');
      addTearDown(() => home.deleteSync(recursive: true));
      final consoles = windowConsoles(
        world: FakeConsoleWorld()..home = home.path,
      );
      final side = WindowPanelHost(controller, consoles.conductor);
      final state = File('${home.path}/.claude/jobs/975e0f1b/state.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '{"state": "working", "tempo": "idle", "inFlight": {"tasks": 0, '
          '"queued": 0, "kinds": [], "drainableMonitors": 0}, "providerEnv": '
          '{"CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1"}}',
        );

      expect(
        await side.restartJobUnder('975e0f1b', LaunchLogin.shared),
        isA<JobLoginChanged>(),
      );

      expect(consoles.world.unloaded, ['975e0f1b']);
      expect(state.readAsStringSync(), isNot(contains('.claude-auth-1')));
    },
  );

  /// A turn going has nothing in flight either: only its tempo tells it
  /// from a turn that ended. Work left out after the turn goes on too.
  for (final (tempo, out) in [
    (
      'active',
      '{"tasks": 0, "queued": 0, "kinds": [], "drainableMonitors": 0}',
    ),
    ('idle', '{"tasks": 1, "queued": 0, "kinds": ["local_agent"]}'),
    ('idle', '{"tasks": 0, "queued": 0, "kinds": [], "drainableMonitors": 1}'),
    ('idle', '{"tasks": 0, "queued": 0}'),
  ]) {
    test('a job working with its tempo $tempo and $out is not unloaded', () async {
      final controller = controllerFor(FakeHelper());
      final home = Directory.systemTemp.createTempSync('saqlume-restart-');
      addTearDown(() => home.deleteSync(recursive: true));
      final consoles = windowConsoles(
        world: FakeConsoleWorld()..home = home.path,
      );
      final side = WindowPanelHost(controller, consoles.conductor);
      final text =
          '{"state": "working", "tempo": "$tempo", "inFlight": $out, '
          '"providerEnv": {"CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1"}}';
      final state = File('${home.path}/.claude/jobs/975e0f1b/state.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);

      expect(
        await side.restartJobUnder('975e0f1b', LaunchLogin.shared),
        const JobLoginNotChanged(JobLoginTrouble.atWork),
      );

      expect(consoles.world.unloaded, isEmpty);
      expect(state.readAsStringSync(), text);
    });
  }

  test('a waiting job Claude Code did not unload is left as it was', () async {
    final controller = controllerFor(FakeHelper());
    final home = Directory.systemTemp.createTempSync('saqlume-restart-');
    addTearDown(() => home.deleteSync(recursive: true));
    final consoles = windowConsoles(
      world: FakeConsoleWorld()
        ..home = home.path
        ..unloads['975e0f1b'] = const JobNotUnloaded('no such job'),
    );
    final side = WindowPanelHost(controller, consoles.conductor);
    const text =
        '{"providerEnv": {"CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1"}}';
    final state = File('${home.path}/.claude/jobs/975e0f1b/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    expect(
      await side.restartJobUnder('975e0f1b', LaunchLogin.shared),
      const JobLoginNotChanged(JobLoginTrouble.notUnloaded),
    );

    expect(state.readAsStringSync(), text);
    expect(consoles.world.spawns, isEmpty);
    expect(controller.centreJob, isNull);
  });

  test('a job left where it was opens no console', () async {
    final controller = controllerFor(FakeHelper());
    final home = Directory.systemTemp.createTempSync('saqlume-wake-');
    addTearDown(() => home.deleteSync(recursive: true));
    final consoles = windowConsoles(
      world: FakeConsoleWorld()..home = home.path,
    );
    final side = WindowPanelHost(controller, consoles.conductor);

    expect(
      await side.moveJobUnder('975e0f1b', LaunchLogin.shared),
      const JobLoginNotChanged(JobLoginTrouble.gone),
    );

    expect(controller.centreJob, isNull);
    expect(consoles.world.spawns, isEmpty);
  });

  /// Review focus 3.
  test('a job name of the wrong shape opens nothing', () async {
    final controller = controllerFor(FakeHelper());
    final consoles = windowConsoles();
    final side = WindowPanelHost(controller, consoles.conductor);

    expect(await side.openConsole('975e0f1b; rm -rf ~'), isFalse);

    expect(controller.centreJob, isNull);
    expect(consoles.conductor.consoles, isEmpty);
    expect(consoles.world.spawns, isEmpty);
  });

  /// A console's terminal comes into the centre by Dart alone; any other
  /// terminal is the host's to raise.
  test('a press on a console\'s terminal shows it, any other goes to the '
      'host', () async {
    final host = FakeNativeHost()..reply('activateTerminal', 'activated');
    final controller = controllerFor(FakeHelper());
    final consoles = windowConsoles();
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('975e0f1b');
    final tty = await ttyOf(consoles.conductor.shown!);
    // What the window does when the centre shows a page.
    controller.openSection(DashboardSection.settings);
    consoles.conductor.hide();

    expect(await side.activateTerminal(tty), isTrue);
    expect(controller.centreJob, '975e0f1b');
    expect(consoles.conductor.shown?.tty, tty);
    expect(host.calls, isEmpty);

    expect(await side.activateTerminal('ttys041'), isTrue);
    expect(host.calls.single.method, 'activateTerminal');
    expect(host.calls.single.arguments, {'tty': 'ttys041'});
  });

  /// The card's `/rename`: the console on the job types it once Claude
  /// Code's prompt is up, and sends nothing — no Enter.
  test('a job opened with text types it in its console', () async {
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);

    expect(await side.openConsole('975e0f1b', typing: '/rename ooo'), isTrue);
    await ttyOf(consoles.conductor.shown!);
    final pty = world.ptys.single;
    pty.say(claudePrompt);
    await settleConsole(() => pty.written.isNotEmpty, 'the typing');

    expect(pty.written, ['\x1b[200~/rename ooo\x1b[201~']);
    expect(controller.centreJob, '975e0f1b');
  });

  /// The review of task 642, finding 1: what the owner unloads or closes does
  /// not go on by itself after its error.
  test('a job unloaded and a codex terminal closed wait no more', () async {
    final helper = FakeHelper()..reply('end_session_wait', {});
    final controller = controllerFor(helper);
    await controller.start();
    final consoles = windowConsoles(world: FakeConsoleWorld());
    final side = WindowPanelHost(controller, consoles.conductor);
    side.newTerminalIn('~/work');
    final terminal = consoles.conductor.shellTerminals.single;
    unawaited(terminal.shell.start(columns: 80, rows: 24));
    await settleConsole(() => terminal.shell.tty != null, 'its tty');
    const resuming = {'episode': 'e1', 'why': 'limit'};
    helper.publish(
      snapshotJson(
        agents: [
          {
            ...agentSessionJson(
              vendor: 'claude',
              jobId: '975e0f1b',
              conversationId: 'conv-1',
            ),
            'resuming': resuming,
          },
          {
            ...agentSessionJson(
              id: 'process-codex-502-61-1',
              vendor: 'codex',
              tty: terminal.shell.tty,
              threadId: 'thread-1',
            ),
            'resuming': resuming,
          },
        ],
      ),
    );
    await pumpEventQueue();

    await side.unloadJob('975e0f1b');
    side.closeTerminal(terminal.id);
    await pumpEventQueue();

    expect(
      [
        for (final request in helper.requests)
          if (request.type == 'end_session_wait') request.payload,
      ],
      [
        {'vendor': 'claude', 'session_id': 'conv-1'},
        {'vendor': 'codex', 'session_id': 'thread-1'},
      ],
    );
  });

  /// The card's `/rename` pressed on a session still coming up, which never
  /// came: the command is back in its Conversation's prompt (task 572). Of a
  /// session up it goes or not as before.
  test('a rename given to a session that never came up is back in the '
      'prompt of its Conversation', () async {
    final helper = FakeHelper();
    final controller = controllerFor(helper);
    await controller.start();
    helper.publish(
      snapshotJson(unloadedSessions: [unloadedSessionJson(jobId: '975e0f1b')]),
    );
    await pumpEventQueue();
    final row = controller.agentRows.single;
    final key = promptDraftKey(row);
    addTearDown(() => conversationPromptDrafts.put(key, null));
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);

    await side.openConsole('975e0f1b', typing: '/rename ooo');
    final console = consoles.conductor.shown!;
    await ttyOf(console);
    expect(console.takeBack(), isTrue);
    expect(conversationPromptDrafts[key]?.text, '/rename ooo');

    conversationPromptDrafts.put(key, null);
    await side.openConsole('975e0f1b', typing: '/rename ooo');
    world.ptys.single.leave(code: 1);
    await settleConsole(
      () => conversationPromptDrafts[key] != null,
      'the words back',
    );
    expect(conversationPromptDrafts[key]?.text, '/rename ooo');
    expect(world.ptys.single.written, isEmpty);
  });

  /// Put in while a prompt pressed before it counts down, it would stand in
  /// the line that one is typed into (the review of task 572, round 1,
  /// finding 3).
  test('a rename waits for a prompt pressed before it, held still', () async {
    final helper = FakeHelper();
    final controller = controllerFor(helper);
    await controller.start();
    helper.publish(
      snapshotJson(unloadedSessions: [unloadedSessionJson(jobId: '975e0f1b')]),
    );
    await pumpEventQueue();
    addTearDown(heldSends.forget);
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    heldSends.hold(
      controller.agentRows.single.id,
      HeldSend(kind: HeldKind.prompt, go: () {}, back: () {}),
    );
    await side.openConsole('975e0f1b', typing: '/rename ooo');
    await ttyOf(consoles.conductor.shown!);
    final pty = world.ptys.single..say(claudePrompt);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(pty.written, isEmpty);
    heldSends.undoAll(controller.agentRows.single.id);
    await settleConsole(() => pty.written.isNotEmpty, 'the typing');
    expect(pty.written, ['\x1b[200~/rename ooo\x1b[201~']);
  });

  /// Standing in the line, it would have the prompt pressed after it
  /// refused (the review of task 572, round 2, finding 4).
  test('a rename waits for a prompt pressed after it, held still', () async {
    final helper = FakeHelper();
    final controller = controllerFor(helper);
    await controller.start();
    helper.publish(
      snapshotJson(unloadedSessions: [unloadedSessionJson(jobId: '975e0f1b')]),
    );
    await pumpEventQueue();
    addTearDown(heldSends.forget);
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('975e0f1b', typing: '/rename ooo');
    final row = controller.agentRows.single.id;
    heldSends.hold(
      row,
      HeldSend(kind: HeldKind.prompt, go: () {}, back: () {}),
    );
    await ttyOf(consoles.conductor.shown!);
    final pty = world.ptys.single..say(claudePrompt);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(pty.written, isEmpty);
    heldSends.undoAll(row);
    await settleConsole(() => pty.written.isNotEmpty, 'the typing');
    expect(pty.written, ['\x1b[200~/rename ooo\x1b[201~']);
  });

  /// The holder's notice, typed and sent while the owner watches the job in
  /// the console: the row names the console's terminal by then, and the
  /// press goes by it. Live 2026-11-06 16:16: nothing reached the session.
  test('a console reached by its terminal types and sends the text', () async {
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('975e0f1b');
    final tty = await ttyOf(consoles.conductor.shown!);
    final pty = world.ptys.single;
    pty.say(claudePrompt);

    expect(
      await side.activateTerminal(
        tty,
        job: '975e0f1b',
        typing: 'the owner needs the phone back',
        send: true,
      ),
      isTrue,
    );
    await settleConsole(() => pty.written.isNotEmpty, 'the typing');
    pty.say('the owner needs the phone back');
    await settleConsole(() => pty.written.length > 1, 'the Enter');

    expect(pty.written, [
      '\x1b[200~the owner needs the phone back\x1b[201~',
      '\r',
    ]);
    expect(controller.centreJob, '975e0f1b');
  });

  /// The same for a row whose terminal went to another job's console: the
  /// row's own job opens, and the text goes there.
  test('a row whose terminal went to another job types into its own', () async {
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('bbbbbbbb');
    final tty = await ttyOf(consoles.conductor.shown!);

    expect(
      await side.activateTerminal(
        tty,
        job: 'aaaaaaaa',
        typing: 'the owner needs the phone back',
      ),
      isTrue,
    );
    await ttyOf(consoles.conductor.shown!);
    final own = world.ptys.last;
    own.say(claudePrompt);
    await settleConsole(() => own.written.isNotEmpty, 'the typing');

    expect(controller.centreJob, 'aaaaaaaa');
    expect(own.written, ['\x1b[200~the owner needs the phone back\x1b[201~']);
  });

  /// While the helper is down the row of a console whose viewer left still
  /// names its terminal, and the next console took it: the press opens the
  /// row's own conversation, not the one now on that terminal.
  test('a press on a row whose terminal went to another job opens the row\'s '
      'own job', () async {
    final host = FakeNativeHost()..reply('activateTerminal', 'activated');
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('aaaaaaaa');
    final first = consoles.conductor.shown!;
    final tty = await ttyOf(first);
    world.ptys.single.leave();
    await pumpEventQueue();
    // The freed terminal goes to the next pty made.
    world.ttys[4243] = tty;
    await side.openConsole('bbbbbbbb');
    final second = consoles.conductor.shown!;
    expect(await ttyOf(second), tty);
    expect(second.job, 'bbbbbbbb');

    expect(await side.activateTerminal(tty, job: 'aaaaaaaa'), isTrue);

    expect(controller.centreJob, 'aaaaaaaa');
    expect(consoles.conductor.shown?.showing, 'aaaaaaaa');
    expect(consoles.conductor.shown, isNot(same(second)));
    expect(host.calls, isEmpty);

    // A row with no job keeps the terminal's route.
    await side.openConsole('bbbbbbbb');
    expect(await side.activateTerminal(tty), isTrue);
    expect(controller.centreJob, 'bbbbbbbb');
    // And a row of the job the console shows is shown as before.
    await side.openConsole('aaaaaaaa');
    expect(await side.activateTerminal(tty, job: 'bbbbbbbb'), isTrue);
    expect(controller.centreJob, 'bbbbbbbb');
  });

  /// «Не отслеживать» on the session in the console in the centre: the
  /// console goes, and the centre shows the overview.
  test('stopping to watch the console in the centre closes it', () async {
    final host = FakeNativeHost();
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    controller.openSection(DashboardSection.settings);
    await side.openConsole('975e0f1b');
    final tty = await ttyOf(consoles.conductor.shown!);

    expect(await side.closeConsole('ttys041'), isFalse);
    expect(controller.centreJob, '975e0f1b');

    expect(await side.closeConsole(tty), isTrue);
    expect(consoles.conductor.consoles, isEmpty);
    expect(controller.centreJob, isNull);
    expect(controller.section, DashboardSection.overview);
    expect(world.ptys.single.written, ['\x1a']);
    expect(host.calls, isEmpty);
  });

  /// «Не отслеживать» on the session in the console in the centre, told its
  /// project: the centre shows the project's page, not the overview (task
  /// 299). A console out of sight leaves the centre as it was.
  test(
    'stopping to watch the console in the centre shows its project',
    () async {
      final controller = controllerFor(FakeHelper());
      final world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
      final consoles = windowConsoles(world: world);
      final side = WindowPanelHost(controller, consoles.conductor);
      controller.openSection(DashboardSection.settings);
      await side.openConsole('975e0f1b');
      final tty = await ttyOf(consoles.conductor.shown!);

      expect(await side.closeConsole(tty, project: '~/dev/kj'), isTrue);
      expect(consoles.conductor.consoles, isEmpty);
      expect(controller.centreJob, isNull);
      expect(controller.centreProject, '~/dev/kj');
      expect(controller.section, DashboardSection.settings);

      await side.openConsole('ab12cd34');
      final hidden = await ttyOf(consoles.conductor.shown!);
      controller.openSection(DashboardSection.overview);
      consoles.conductor.hide();
      expect(await side.closeConsole(hidden, project: '~/dev/other'), isFalse);
      expect(controller.centreProject, isNull);
      expect(controller.section, DashboardSection.overview);
    },
  );

  /// «Не отслеживать» asks first what the console's bottom terminal runs:
  /// closing the console ends it.
  test('what a console\'s bottom terminal runs is asked by its tty', () async {
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('975e0f1b');
    final console = consoles.conductor.shown!;
    final tty = await ttyOf(console);
    expect(await side.busyCommandsOn(tty), isEmpty, reason: 'no bottom one');

    final bottom = consoles.conductor.bottomOf(console);
    await bottom.start(folder: '/Users/owner', columns: 80, rows: 24);
    world.children[world.ptys.last.pid] = ['flutter'];

    expect(await side.busyCommandsOn(tty), ['flutter']);
    expect(await side.busyCommandsOn('ttys041'), isEmpty);
    expect(await side.busyCommandsShowing('975e0f1b'), ['flutter']);
    expect(await side.busyCommandsShowing('ab12cd34'), isEmpty);
    await bottom.release(quitting: true);
  });

  test('a hidden console closes and the page stays', () async {
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('975e0f1b');
    final tty = await ttyOf(consoles.conductor.shown!);
    controller.openSection(DashboardSection.settings);
    consoles.conductor.hide();

    expect(await side.closeConsole(tty), isFalse);

    expect(consoles.conductor.consoles, isEmpty);
    expect(controller.section, DashboardSection.settings);
  });

  /// «Удалить»: the console of a job that is gone can only say so, and the
  /// centre does not stay on it.
  test('deleting the job in the centre shows the overview', () async {
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('975e0f1b');

    expect(await side.removeJob('975e0f1b'), isA<JobRemoved>());

    expect(world.removed, ['975e0f1b']);
    expect(controller.centreJob, isNull);
    expect(controller.section, DashboardSection.overview);
  });

  /// «Удалить» on the job in the centre, told its project: the centre shows
  /// the project's page, not the overview (task 342), as «Не отслеживать»
  /// does (task 299). The section under it stays.
  test('deleting the job in the centre shows its project', () async {
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld();
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    controller.openSection(DashboardSection.settings);
    await side.openConsole('975e0f1b');

    final removal = side.removeJob('975e0f1b', project: '~/dev/kj');
    expect(side.removingIn('975e0f1b'), '~/dev/kj');
    expect(await removal, isA<JobRemoved>());

    expect(side.removingIn('975e0f1b'), isNull);
    expect(controller.centreJob, isNull);
    expect(controller.centreProject, '~/dev/kj');
    expect(controller.section, DashboardSection.settings);
  });

  test('a job deleted out of sight, or not deleted, leaves the centre as it '
      'is', () async {
    final controller = controllerFor(FakeHelper());
    final world = FakeConsoleWorld()
      ..removals = {'975e0f1b': const JobNotRemoved('kept 975e0f1b')};
    final consoles = windowConsoles(world: world);
    final side = WindowPanelHost(controller, consoles.conductor);
    await side.openConsole('975e0f1b');

    expect(await side.removeJob('975e0f1b'), isA<JobNotRemoved>());
    expect(await side.removeJob('c0ffee00'), isA<JobRemoved>());

    expect(world.removed, ['975e0f1b', 'c0ffee00']);
    expect(controller.centreJob, '975e0f1b');
    expect(consoles.conductor.shown?.job, '975e0f1b');
  });
}
