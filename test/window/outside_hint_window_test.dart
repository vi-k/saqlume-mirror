import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/outside_queue_command.dart';
import 'package:saqlume/app/outside_queues.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/shell_view.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/claude_screens.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// Where the request for a queue of another program goes from its row
/// (task 610): into the prompt the owner sees, never sent, and nowhere while
/// it would spoil what was sent before. A task's Command-▶ goes the same way.
void main() {
  const job = '975e0f1b';
  const key = 'job:$job';
  const project = '/Users/owner/work/app';
  const file = '$project/a.md';
  final hint = find.byKey(const ValueKey('queues-outside-hint'));
  final field = find.byKey(const ValueKey('conversation-prompt-field'));

  /// What the row puts, in each language: the prompt ends where the owner
  /// goes on.
  final request = lookupAppLocalizations(const Locale('en')).outsideHintPrompt;

  late FakeConsoleWorld world;
  late List<String> sounds;
  late FakeHelper helper;

  setUp(() {
    world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
    sounds = [];
    conversationPromptDrafts.clear();
    addTearDown(heldSends.returnAll);
  });

  Future<WindowCase> open(
    WidgetTester tester, {
    bool conversation = false,
    bool session = true,
    bool shown = false,
  }) async {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        // The click of a press is no refusal.
        if (call.arguments == 'SystemSoundType.alert') sounds.add('alert');
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      outside: OutsideQueues(start: (_) => _Never()),
      layout: WindowLayout.initial
          .showing(DashboardSection.overview, job: session ? job : null)
          .shownTab(PanelTab.queues),
      snapshot: {
        ...snapshotJson(
          outsideQueues: [if (shown) outsideQueueJson()],
          agents: [
            agentSessionJson(
              id: 'a',
              vendor: 'claude',
              jobId: job,
              cwd: project,
              project: project,
            ),
          ],
        ),
        'queues': <Object?>[],
      },
    );
    await tester.pump(const Duration(seconds: 1));
    opened.window.openTab(PanelTab.queues);
    if (conversation) {
      opened.window.setHistoryDrawerOf(
        key,
        const HistoryDrawerPlace(full: true),
      );
    }
    if (session) {
      world.ptys.single.say(claudePrompt);
      await tester.pump(const Duration(seconds: 2));
      world.ptys.single.written.clear();
    }
    await tester.pump(const Duration(seconds: 1));
    return opened;
  }

  Future<void> pasted(WidgetTester tester) async {
    for (var turn = 0; turn < 4; turn++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> close(WidgetTester tester, WindowCase opened) async {
    await opened.consoles.conductor.releaseAll();
    await hostAsks(tester, 'beforeQuit');
  }

  String written(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;
  bool typesInField(WidgetTester tester) =>
      tester.widget<TextField>(field).focusNode!.hasFocus;

  test('the request names the tool and leaves room for the program', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final words = lookupAppLocalizations(locale).outsideHintPrompt;
      expect(words, contains('show_queue'));
      expect(words, endsWith(': '));
      expect(words, isNot(contains('\n')));
    }
  });

  testWidgets('into the console, not sent', (tester) async {
    final opened = await open(tester);
    await tester.tap(hint);
    await pasted(tester);
    expect(world.ptys.single.written, ['\x1b[200~$request\x1b[201~']);
    expect(sounds, isEmpty);
    await close(tester, opened);
  });

  testWidgets("into the Conversation's prompt after what is written", (
    tester,
  ) async {
    final opened = await open(tester, conversation: true);
    await tester.enterText(field, 'first this');
    await tester.tap(hint);
    await pasted(tester);
    expect(written(tester), 'first this\n$request');
    expect(typesInField(tester), isTrue);
    expect(world.ptys.single.written, isEmpty);

    // A task's Command-▶ goes there too.
    expect(opened.shownProject.send!('do it\n', send: false), isTrue);
    await pasted(tester);
    expect(written(tester), 'first this\n${request.trimRight()}\ndo it\n');
    expect(world.ptys.single.written, isEmpty);
    await close(tester, opened);
  });

  for (final conversation in [false, true]) {
    testWidgets('a file open over the session gives way to it, '
        '${conversation ? 'on its Conversation' : 'on its console'}', (
      tester,
    ) async {
      final opened = await open(tester, conversation: conversation);
      String? shown() => opened.window.layout.fileTabs[key]?.shown;
      opened.window.openFileTab(key, file);
      await tester.pump();
      expect(shown(), file);
      await tester.tap(hint);
      await pasted(tester);
      expect(shown(), isNull);
      expect(opened.window.historyDrawerOf(key).full, conversation);
      if (conversation) {
        expect(written(tester), request);
        expect(typesInField(tester), isTrue);
      } else {
        expect(world.ptys.single.written, ['\x1b[200~$request\x1b[201~']);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          contains('console'),
        );
      }
      await close(tester, opened);
    });
  }

  testWidgets('refused beside a command in the Conversation, the file over it '
      'left', (tester) async {
    final opened = await open(tester, conversation: true);
    await tester.enterText(field, '/rename');
    opened.window.openFileTab(key, file);
    await tester.pump();
    await tester.tap(hint);
    await pasted(tester);
    expect(opened.window.layout.fileTabs[key]?.shown, file);
    opened.window.showFileTab(key, null);
    await tester.pump();
    expect(written(tester), '/rename');
    expect(world.ptys.single.written, isEmpty);
    expect(sounds, ['alert']);
    await close(tester, opened);
  });

  testWidgets('refused while the console has not sent what it was given', (
    tester,
  ) async {
    final opened = await open(tester);
    expect(opened.shownProject.send!('run it', send: true), isTrue);
    await tester.tap(hint);
    await pasted(tester);
    expect(world.ptys.single.written, ['\x1b[200~run it\x1b[201~', '\r']);
    expect(sounds, ['alert']);

    await tester.tap(hint);
    await pasted(tester);
    expect(world.ptys.single.written.last, '\x1b[200~$request\x1b[201~');
    await close(tester, opened);
  });

  testWidgets('refused while the console keeps a prompt for a question', (
    tester,
  ) async {
    final opened = await open(tester);
    var waits = true;
    var dropped = false;
    opened.consoles.conductor.shown!.typeOnceAnswered(
      'kept',
      onDropped: () => dropped = true,
      holds: () => waits,
    );
    await tester.tap(hint);
    await pasted(tester);
    expect(world.ptys.single.written, isEmpty);
    expect(sounds, ['alert']);
    waits = false;
    await pasted(tester);
    expect(dropped, isFalse);
    expect(world.ptys.single.written, ['\x1b[200~kept\x1b[201~', '\r']);
    await close(tester, opened);
  });

  testWidgets('refused while a prompt of the Conversation is held', (
    tester,
  ) async {
    final opened = await open(tester);
    heldSends.hold(
      'a',
      HeldSend(kind: HeldKind.prompt, text: 'go', go: () {}, back: () {}),
    );
    await tester.tap(hint);
    await pasted(tester);
    expect(world.ptys.single.written, isEmpty);
    expect(sounds, ['alert']);
    heldSends.returnAll();
    await close(tester, opened);
  });

  for (final session in [true, false]) {
    testWidgets('one shown already: another is asked from the card of their '
        'block${session ? '' : ', with a session alone'}', (tester) async {
      final opened = await open(tester, shown: true, session: session);
      expect(hint, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(
        tester.getCenter(
          find.byKey(const ValueKey('block-carry-outsideQueues')).first,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      final more = find.byKey(const Key('outside-ask-more'));
      expect(tester.widget<MenuItemButton>(more).enabled, session);
      if (session) {
        await tester.tap(more);
        await pasted(tester);
        expect(more, findsNothing, reason: 'the card goes with the press');
        expect(world.ptys.single.written, ['\x1b[200~$request\x1b[201~']);
      }
      await close(tester, opened);
    });
  }

  testWidgets('no session: nothing to press', (tester) async {
    final opened = await open(tester, session: false);
    expect(find.textContaining('Open a session'), findsOneWidget);
    await close(tester, opened);
  });

  testWidgets('into the composer of codex, with the keys, and not before the '
      'Return of what was sent', (tester) async {
    final opened = await open(tester, session: false);
    await hostSays(tester, 'newTerminal', {});
    final pty = world.ptys.last;
    await tester.pump();
    final terminal = tester.widget<ShellView>(find.byType(ShellView)).terminal
      ..forCodex = true;
    pty.say('\x1b[?2004h\r\n› ');
    helper.publish({...snapshotJson(), 'queues': <Object?>[]});
    await tester.pump();
    await tester.pump();
    expect(opened.shownProject.send, isNotNull);
    // Its place keeps a tab of its own.
    opened.window.openTab(PanelTab.queues);
    await tester.pump();
    await tester.pump();

    pty.written.clear();
    expect(opened.shownProject.send!('run it', send: true), isTrue);
    expect(terminal.taskWaits, isTrue);
    await tester.tap(hint);
    await pasted(tester);
    expect(pty.written, ['\x1b[200~run it\x1b[201~', '\r']);
    expect(sounds, ['alert']);

    pty.written.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(hint);
    await pasted(tester);
    expect(pty.written, ['\x1b[200~$request\x1b[201~']);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'terminal');
    expect(terminal.ownerTyped, isTrue, reason: 'stays on its terminal');
    await close(tester, opened);
  });

  test('words go to the prompt offered last, and to none once it is gone', () {
    final ways = ChosenWays();
    addTearDown(ways.dispose);
    final put = <String>[];
    WordsPut first(String text) {
      put.add('first $text');
      return WordsPut.taken;
    }

    WordsPut second(String text) {
      put.add('second $text');
      return WordsPut.refused;
    }

    expect(ways.putWords('a', 'x'), WordsPut.noPrompt);
    ways
      ..offerPut('a', first)
      ..offerPut('a', second)
      ..withdrawPut('a', first);
    expect(ways.putWords('a', 'x'), WordsPut.refused);
    ways.withdrawPut('a', second);
    expect(ways.putWords('a', 'x'), WordsPut.noPrompt);
    expect(put, ['second x']);
  });
}

/// A command that answers never.
final class _Never implements OutsideAsking {
  @override
  Future<OutsideSaid> get said => Completer<OutsideSaid>().future;

  @override
  Future<void> get gone async {}

  @override
  Future<void> stop({Duration? within}) async {}
}
