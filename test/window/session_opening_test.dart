import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/console/console_session.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/core/model/conversation.dart' show HistoryFilter;
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launch_memory.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/claude_screens.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_launch_store.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';
import '../support/window_consoles.dart';

/// What a session the owner never turned opens on: `sessions.open_on`,
/// requirements 11 to 17 of task 565.
void main() {
  late FakeHelper helper;
  late FakeNativeHost host;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    conversationPromptDrafts.clear();
    addTearDown(conversationPromptDrafts.clear);
    helper = FakeHelper();
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  WindowValues opensOn(String word) =>
      WindowValues.fromJson({'sessions.open_on': word})!;
  WindowLayout layoutOn(String word, {String? job}) => WindowLayout.initial
      .withValues(opensOn(word))
      .showing(DashboardSection.overview, job: job);

  final over = find.byKey(const ValueKey('history-over'));
  final field = find.byKey(const ValueKey('conversation-prompt-field'));
  bool prompted(WidgetTester tester) =>
      tester.widget<TextField>(field).focusNode?.hasPrimaryFocus ?? false;

  Iterable<Object?> notes() => [
    for (final call in host.calls)
      if (call.method == 'consoleNote')
        if ('${call.arguments}' case final said
            when said.contains('Conversation') || said.contains('stays on'))
          said,
  ];

  Map<String, Object?> claude(String job, {String? name}) => agentSessionJson(
    id: job,
    name: name ?? job,
    vendor: 'claude',
    jobId: job,
    conversationId: '$job-0000-4000-8000-000000000001',
  );

  group('a new session', () {
    const job = 'ab12cd34';

    /// Launches it, till Claude Code said its job and its viewer runs.
    Future<(WindowCase, FakeConsoleWorld)> launch(
      WidgetTester tester, {
      String on = 'conversation',
    }) async {
      final world = FakeConsoleWorld();
      final launches = caseLaunches(
        store: FakeLaunchStore(
          const LaunchMemory(
            seeded: true,
            logins: [LaunchLogin.shared],
          ).encode(),
        ),
      );
      await launches.load();
      final opened = await openWindow(
        tester,
        helper,
        layout: layoutOn(on),
        snapshot: snapshotJson(),
        world: world,
        launches: launches,
        chooseFolder: ({required hidden, startingAt}) async =>
            '/Users/owner/work/panel',
      );
      await hostSays(tester, 'newSession', {});
      await tester.tap(find.text(words.newSessionStart));
      await tester.pumpAndSettle();
      // The answer to its question of trust, before the job.
      opened.consoles.conductor.shown!.terminal.onOutput!('\r');
      world.ptys.single
        ..say('backgrounded · $job')
        ..leave();
      await tester.pumpAndSettle();
      await ttyIn(tester, opened.consoles.conductor.shown!);
      return (opened, world);
    }

    Future<void> comesUp(WidgetTester tester, FakeConsoleWorld world) async {
      world.ptys.last.say(claudePrompt);
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [claude(job)]));
      await tester.pumpAndSettle();
    }

    testWidgets('stands on its console till it is up, then on its '
        'Conversation with the keys in its prompt', (tester) async {
      final (opened, world) = await launch(tester);
      expect(over, findsNothing);
      // Known, and asking something of its own still.
      helper.publish(snapshotJson(agents: [claude(job)]));
      await tester.pumpAndSettle();
      expect(over, findsNothing);
      // A click and the wheel are no words to it.
      opened.consoles.conductor.shown!.terminal
        ..onOutput!('\x1b[<0;3;4M')
        ..onOutput!('\x1b[<64;3;4M');

      await comesUp(tester, world);
      expect(over, findsOneWidget);
      expect(prompted(tester), isTrue);
      expect(
        opened.window.layout.sessionPanes,
        isEmpty,
        reason: 'the owner turned nothing',
      );
      expect(notes().single, contains('opens on its Conversation'));
    });

    testWidgets('stays on its console where the owner typed, and opens on '
        'its Conversation as they come back', (tester) async {
      final (opened, world) = await launch(tester);
      opened.consoles.conductor.shown!.terminal.onOutput!('п');
      await comesUp(tester, world);
      expect(over, findsNothing);
      helper.publish(snapshotJson(agents: [claude(job)]));
      await tester.pumpAndSettle();
      expect(over, findsNothing);
      expect(notes().single, contains('stays on its console'));

      opened.controller.openSection(DashboardSection.alerts);
      await tester.pumpAndSettle();
      opened.controller.showConsole(job);
      opened.consoles.conductor.open(job);
      await tester.pumpAndSettle();
      expect(over, findsOneWidget);
    });

    /// The review of task 610: a request put in while it came up was left
    /// in the console under the Conversation.
    testWidgets('stays on its console with words put there for the owner to '
        'finish', (tester) async {
      final (opened, world) = await launch(tester);
      helper.publish(snapshotJson(agents: [claude(job)]));
      await tester.pumpAndSettle();
      expect(opened.shownProject.send!('to finish: ', send: false), isTrue);
      await comesUp(tester, world);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(world.ptys.last.written.join(), contains('to finish: '));
      expect(over, findsNothing);
      expect(notes().single, contains('stays on its console'));
    });

    testWidgets('takes no keys from where the owner types elsewhere', (
      tester,
    ) async {
      final (opened, world) = await launch(tester);
      await hostSays(tester, 'toggleBottomTerminal', {});
      final viewer = world.ptys[world.ptys.length - 2];
      final keys = FocusManager.instance.primaryFocus;
      expect(
        find.descendant(
          of: find.byKey(const Key('bottom-terminal')),
          matching: find.byElementPredicate(
            (element) => element == keys!.context,
          ),
        ),
        findsOneWidget,
      );

      viewer.say(claudePrompt);
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [claude(job)]));
      await tester.pumpAndSettle();
      expect(over, findsOneWidget);
      expect(FocusManager.instance.primaryFocus, keys);
      await opened.consoles.conductor
          .existingBottomOf(opened.consoles.conductor.consoles.single)!
          .release(quitting: true);
    });

    testWidgets('stays on its console by the setting of the console', (
      tester,
    ) async {
      final (_, world) = await launch(tester, on: 'console');
      await comesUp(tester, world);
      expect(over, findsNothing);
      expect(notes(), isEmpty);
    });
  });

  group('sessions at work', () {
    const first = 'aaaaaaaa';
    const second = 'bbbbbbbb';

    Future<WindowCase> open(
      WidgetTester tester, {
      required String on,
      FakeConsoleWorld? world,
    }) => openWindow(
      tester,
      helper,
      layout: layoutOn(on, job: first),
      snapshot: snapshotJson(agents: [claude(first), claude(second)]),
      world: world ?? FakeConsoleWorld(),
    );

    Future<void> go(WidgetTester tester, WindowCase opened, String job) async {
      opened.controller.showConsole(job);
      opened.consoles.conductor.open(job);
      await tester.pumpAndSettle();
    }

    testWidgets('the one in front of the owner stays as it is while the '
        'setting changes, and follows it as they come back; one they turned '
        'never does', (tester) async {
      final opened = await open(tester, on: 'console');
      expect(over, findsNothing);
      opened.window.takeSettings(
        (layout) => layout.withValues(opensOn('conversation')),
      );
      await tester.pumpAndSettle();
      expect(over, findsNothing);

      await go(tester, opened, second);
      expect(over, findsOneWidget);
      expect(prompted(tester), isTrue);
      await tester.tap(find.byKey(const ValueKey('file-tab-console')));
      await tester.pumpAndSettle();
      expect(over, findsNothing);

      await go(tester, opened, first);
      expect(over, findsOneWidget);
      await go(tester, opened, second);
      expect(over, findsNothing, reason: 'the owner went back to its console');
      expect(
        WindowLayout.decode(opened.memory.writes.last)!
            .historyDrawerOf('job:$second')
            .full,
        isFalse,
        reason: 'over a restart too',
      );
    });

    testWidgets('a press that leads to the Conversation is kept, shown there '
        'already or not', (tester) async {
      final opened = await open(tester, on: 'conversation');
      expect(over, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      opened.window.takeSettings(
        (layout) => layout.withValues(opensOn('console')),
      );
      await go(tester, opened, second);
      expect(over, findsNothing);
      await go(tester, opened, first);
      expect(over, findsOneWidget);
    });

    testWidgets('a filter chosen on the Conversation held while the setting '
        'changed is no word on the tab', (tester) async {
      final opened = await open(tester, on: 'conversation');
      opened.window.takeSettings(
        (layout) => layout.withValues(opensOn('console')),
      );
      await tester.pumpAndSettle();
      expect(over, findsOneWidget);
      const key = 'job:$first';
      final held = opened.window.historyDrawerOf(key);
      opened.window.setHistoryDrawerOf(
        key,
        held.copyWith(filter: HistoryFilter.prompts),
      );
      await tester.pumpAndSettle();
      expect(over, findsOneWidget);
      expect(opened.window.hasTurned(key), isFalse);

      await go(tester, opened, second);
      await go(tester, opened, first);
      expect(over, findsNothing);
      expect(opened.window.historyDrawerOf(key).filter, HistoryFilter.prompts);
    });

    for (final byKeys in [false, true]) {
      testWidgets(
        byKeys
            ? 'Control-Tab back to one never turned follows the setting'
            : 'one never turned that comes back as another ends follows the '
                  'setting',
        (tester) async {
          final world = FakeConsoleWorld();
          final opened = await open(tester, on: 'console', world: world);
          await go(tester, opened, second);
          opened.window.takeSettings(
            (layout) => layout.withValues(opensOn('conversation')),
          );
          await tester.pumpAndSettle();
          expect(over, findsNothing);

          if (byKeys) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          } else {
            world.ptys.last.leave();
          }
          await tester.pumpAndSettle();
          expect(opened.controller.centreJob, first);
          expect(over, findsOneWidget);
          expect(opened.window.hasTurned('job:$first'), isFalse);
        },
      );
    }

    testWidgets('the Conversation says its console did not open, and tries '
        'again', (tester) async {
      final world = FakeConsoleWorld();
      final opened = await open(tester, on: 'conversation', world: world);
      final said = find.byKey(const ValueKey('conversation-console-over'));
      expect(said, findsNothing);
      await ttyIn(tester, opened.consoles.conductor.shown!);
      world.ptys.last.leave(code: 1);
      await tester.pumpAndSettle();
      expect(
        opened.consoles.conductor.shown!.state,
        isA<ConsoleAttachFailed>(),
      );
      expect(over, findsOneWidget);
      expect(
        tester.widget<Text>(said).data,
        "Couldn't open the conversation (code 1)",
      );

      final before = world.spawns.length;
      await tester.tap(
        find.byKey(const ValueKey('conversation-console-again')),
      );
      await tester.pumpAndSettle();
      await ttyIn(tester, opened.consoles.conductor.shown!);
      expect(world.spawns.length, before + 1);
      expect(said, findsNothing);

      world.ptys.last.leave(code: 1);
      await tester.pumpAndSettle();
      await tester.tap(said);
      await tester.pumpAndSettle();
      expect(over, findsNothing, reason: 'its console, with why');
    });
  });

  group('codex', () {
    const thread = '01a164ad-82ff-7c60-b8ab-944bee4e5801';

    for (final (own, first) in [
      (true, 'conversation'),
      (true, 'console'),
      (false, 'conversation'),
    ]) {
      testWidgets(
        own
            ? 'started by the owner in a terminal stays there, its '
                  'conversation named or not, the setting being of the '
                  '$first then'
            : 'the window started goes on to its Conversation, and stays '
                  'there as its conversation is named',
        (tester) async {
          final world = FakeConsoleWorld();
          addTearDown(world.cleanUp);
          helper.reply('set_session_own', {});
          final opened = await openWindow(
            tester,
            helper,
            layout: layoutOn(first),
            snapshot: snapshotJson(),
            world: world,
          );
          await hostSays(tester, 'newTerminal', {});
          final terminal = opened.consoles.conductor.shellTerminals.last;
          for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
            await tester.pump(const Duration(seconds: 1));
          }
          terminal.forCodex = !own;
          Future<void> row({String? named}) async {
            helper.publish(
              snapshotJson(
                agents: [
                  agentSessionJson(
                    id: 'process-codex-502-61-1',
                    vendor: 'codex',
                    tty: terminal.shell.tty,
                    threadId: named,
                  ),
                ],
              ),
            );
            await tester.pump(const Duration(seconds: 1));
          }

          await row();
          expect(over, own ? findsNothing : findsOneWidget);
          if (first == 'console') {
            opened.window.takeSettings(
              (layout) => layout.withValues(opensOn('conversation')),
            );
            opened.controller.openSection(DashboardSection.alerts);
            await tester.pump(const Duration(seconds: 1));
            opened.controller.showTerminal(terminal.id);
            await tester.pump(const Duration(seconds: 1));
            expect(over, findsNothing);
          }
          await row(named: thread);
          expect(over, own ? findsNothing : findsOneWidget);
          expect(
            opened.window.layout.sessionPanes['thread:$thread']?.historyFull,
            own ? isFalse : isNull,
          );
          await opened.consoles.conductor.releaseAll();
        },
      );
    }
  });
}
