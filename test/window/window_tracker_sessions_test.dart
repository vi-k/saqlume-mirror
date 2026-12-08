import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/panel/blocks/agent_sections.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/session_sections.dart';
import 'package:saqlume/panel/compact_panel.dart';
import 'package:saqlume/window/centre.dart';
import 'package:saqlume/window/window_tracker_sessions.dart';

import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';
import '../support/window_consoles.dart';

/// The window's sessions as the tracker sees them: whose console is in the
/// window, for the owner's words to be typed into. See «Доставка» of
/// `docs/records/2026-11-21-tracker-sessions-design.md`.
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  const job = '975e0f1b';
  const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';

  // A console's cursor blinks: settling would wait for ever.
  Future<void> settle(WidgetTester tester) async {
    for (var turn = 0; turn < 5; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets("a lead of Claude Code is its job's console, ready once it is "
      'up and while nothing waits to be typed', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'lead-row',
            vendor: 'claude',
            name: 'lead',
            conversationId: 'Conv-1',
            jobId: job,
          ),
          agentSessionJson(
            id: 'outside',
            vendor: 'claude',
            name: 'outside',
            conversationId: 'conv-2',
            state: 'waiting_permission',
          ),
        ],
      ),
    );
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final conductor = opened.consoles.conductor;
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
    );

    expect(sessions.live('claude conv-1'), isTrue, reason: 'any case');
    expect(sessions.name('claude conv-1'), 'lead');
    expect(sessions.live('claude gone'), isFalse);
    expect(sessions.live('codex conv-1'), isFalse, reason: "Claude's id");
    expect(
      sessions.console('claude conv-2'),
      isNull,
      reason: 'live outside the window: no job of the window',
    );
    expect(sessions.live('claude conv-2'), isTrue);

    final lead = sessions.console('claude conv-1')!;
    expect(lead.ready, isFalse, reason: 'no console yet');
    expect(lead.askingOwner, isFalse);
    lead.open();
    await settle(tester);
    await ttyIn(tester, conductor.shown!);
    expect(conductor.shown?.job, job);
    expect(lead.ready, isFalse, reason: 'no prompt drawn yet');
    world.ptys.last.say('\x1b[?2004h> ');
    await tester.pump();
    expect(lead.ready, isTrue);

    // The owner's words in Claude's prompt: the window types nothing over
    // them, the helper's note tells the holder (task 180).
    final shown = conductor.shown!;
    shown.terminal.onOutput!('x');
    expect(lead.ready, isFalse, reason: "the owner's draft");
    shown.terminal.onOutput!('\x03');
    expect(lead.ready, isTrue, reason: 'cleared');

    var dropped = 0;
    expect(lead.send('Look at it', onDropped: () => dropped++), isTrue);
    expect(lead.ready, isFalse, reason: 'a second text would replace it');
    expect(lead.put('More'), isFalse, reason: 'it would replace it too');
    expect(lead.typing, isTrue);
    // A dialog stands where the prompt was before the paste: the word is
    // given up on at once, and the book is told (task 178).
    world.ptys.last.say('\x1b[?2004l Allow?');
    await tester.pump(const Duration(milliseconds: 300));
    expect(lead.typing, isFalse);
    expect(dropped, 1);
    expect(lead.ready, isFalse, reason: 'no prompt');
    world.ptys.last.say('\x1b[?2004h> ');
    await tester.pump(const Duration(seconds: 11));
    expect(lead.ready, isTrue);
    expect(dropped, 1);

    // A text still waiting when the console is let go of is never pasted,
    // and says so at once: the owner's word went unheard with no word of it
    // before (tool/delivery_model, world console). It is no longer typing:
    // the book tells the helper it did not go (tasks 178 and 180).
    final console = conductor.shown!;
    expect(lead.send('Closing', onDropped: () => dropped++), isTrue);
    // «Не отслеживать»: the console goes, its viewer in its own time.
    expect(await conductor.close(console.tty!), isTrue);
    expect(dropped, 2);
    await tester.pump(const Duration(seconds: 3));
    expect(console.isDisposed, isTrue);
    expect(lead.typing, isFalse);
    expect(dropped, 2, reason: 'once');

    // Ended as the red stop square ends it; a turn going is at work.
    expect(lead.canEnd, isTrue);
    expect(lead.atWork, isTrue, reason: 'its row works');
    lead.end();
    await settle(tester);
    expect(world.unloaded, [job]);
    await hostAsks(tester, 'beforeQuit');
  });

  testWidgets('a holder is live as the helper calls it in the snapshot, its '
      'row or none', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'lead-row',
            vendor: 'claude',
            name: 'lead',
            conversationId: 'conv-1',
            jobId: job,
          ),
          agentSessionJson(
            id: 'gone-row',
            vendor: 'claude',
            name: 'gone',
            conversationId: 'conv-2',
          ),
        ],
        liveSessions: ['claude conv-1', 'codex $thread', 'agy A1'],
      ),
    );
    final sessions = windowTrackerSessions(
      opened.controller,
      opened.consoles.conductor,
      tester.widget<CompactPanel>(find.byType(CompactPanel).first).host,
      const NativeControl(),
    );

    expect(sessions.live('claude CONV-1'), isTrue, reason: 'any case');
    // A codex thread the window shows no row of: an old thread of a window
    // after `/new`, or one a hook named. Live, with no console to type into.
    expect(sessions.live('codex $thread'), isTrue);
    expect(sessions.console('codex $thread'), isNull);
    expect(sessions.name('codex $thread'), isNull);
    expect(sessions.live('agy a1'), isTrue);
    // A row the helper no longer calls live: its word is the last.
    expect(sessions.live('claude conv-2'), isFalse);
    expect(sessions.live('claude gone'), isFalse);
    await hostAsks(tester, 'beforeQuit');
  });

  testWidgets("a codex conversation of the server is resumed by ▶ and typed "
      'into only from its terminal', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'thread-row',
            name: 'codex lead',
            cwd: '~',
            threadId: thread,
            pid: null,
          ),
        ],
      ),
    );
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final conductor = opened.consoles.conductor;
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
    );
    final rows = opened.controller.snapshot!.agentRows;

    expect(sessions.live('codex $thread'), isTrue);
    expect(sessions.name('codex $thread'), 'codex lead');
    final away = sessions.console('codex $thread')!;
    expect(away.ready, isFalse);
    expect(away.send('words'), isFalse);
    expect(away.canEnd, isFalse, reason: "codex's server unloads it");

    away.open();
    await settle(tester);
    final terminal = conductor.shellTerminals.singleWhere(
      (terminal) => codexThreadOn(terminal, rows) == thread,
    );
    expect(opened.controller.centreTerminal, terminal.id);
    final there = sessions.console('codex $thread')!;
    expect(
      there.ready,
      isFalse,
      reason: 'no composer on the screen: a key would choose in a list',
    );
    expect(there.put('words'), isFalse, reason: 'nor is it put there');
    expect(away.put('words'), isFalse);

    // Its terminal, opened for codex by ▶, is closed to end it.
    expect(there.canEnd, isTrue);
    there.end();
    await settle(tester);
    expect(conductor.terminal(terminal.id), isNull);
    await hostAsks(tester, 'beforeQuit');
  });

  // «бери малую: ▶ открывает терминал» (the owner's word of 2026-12-04):
  // Claude Code run in a terminal of the window has no job, and ▶ stood
  // grey over it as over a session outside the window.
  testWidgets("Claude Code in a terminal of the window is opened by ▶ and "
      'typed into never', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(),
    );
    final conductor = opened.consoles.conductor;
    await hostSays(tester, 'newTerminal', {});
    final terminal = conductor.shellTerminals.last;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final tty = terminal.shell.tty!;
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'in-terminal',
            vendor: 'claude',
            name: 'here',
            conversationId: 'conv-1',
            tty: tty,
          ),
          agentSessionJson(
            id: 'elsewhere',
            vendor: 'claude',
            name: 'there',
            conversationId: 'conv-2',
            tty: 'ttys999',
          ),
        ],
      ),
    );
    await settle(tester);
    // The owner looks elsewhere: ▶ brings the terminal back.
    await hostSays(tester, 'newTerminal', {});
    await settle(tester);
    expect(opened.controller.centreTerminal, isNot(terminal.id));
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
    );

    expect(
      sessions.console('claude conv-2'),
      isNull,
      reason: 'a terminal of no window of ours',
    );
    final here = sessions.console('claude conv-1')!;
    expect(here.ready, isFalse, reason: 'nothing is typed into it');
    expect(here.send('words'), isFalse);
    expect(here.put('words'), isFalse);
    expect(here.typing, isFalse);
    expect(
      here.canEnd,
      isFalse,
      reason: "closing the owner's terminal would take their shell",
    );

    here.open();
    await settle(tester);
    expect(opened.controller.centreTerminal, terminal.id);
    await hostAsks(tester, 'beforeQuit');
  });

  // Task 34: the holder's name in the colour of the section its row stands
  // in on the panel. The review of the change found it grey for these two.
  const folder = '~/d/my';
  for (final unloaded in [false, true]) {
    testWidgets(
      unloaded
          ? "an unloaded holder's row is the one the panel keeps in its section"
          : "a resumed thread's row is its window's, which the panel shows",
      (tester) async {
        final shown = unloaded ? 'thread-codex-501-$thread' : 'window-row';
        final opened = await openWindow(
          tester,
          helper,
          snapshot: snapshotJson(
            agents: [
              if (!unloaded) ...[
                agentSessionJson(
                  id: 'thread-row',
                  name: 'same',
                  cwd: folder,
                  pid: null,
                  own: true,
                  threadId: thread,
                ),
                agentSessionJson(
                  id: shown,
                  name: 'same',
                  cwd: folder,
                  pid: 4252,
                  tty: 'ttys004',
                  own: true,
                  threadId: thread,
                ),
              ],
            ],
            unloadedSessions: [
              if (unloaded)
                unloadedThreadJson(
                  name: 'same',
                  threadId: thread,
                  cwd: folder,
                  own: true,
                ),
            ],
            settings: settingsJson(
              agentSections: [
                agentSectionJson('s1', folder: folder, name: 'Red group'),
              ],
              sessionSections: {shown: 's1'},
              sectionColours: [
                sectionColourJson(ownerSectionFold('s1'), 'red'),
              ],
            ),
          ),
        );
        final panels = find.byType(CompactPanel);
        final sessions = windowTrackerSessions(
          opened.controller,
          opened.consoles.conductor,
          tester.widget<CompactPanel>(panels.first).host,
          const NativeControl(),
        );
        final context = tester.element(panels.first);

        expect(opened.controller.agentRows.map((row) => row.id), [shown]);
        expect(
          SessionSectionsScope.teller(context)!.value[shown]?.paint.hue,
          SectionHue.red,
        );
        expect(sessions.rowId('codex $thread'), shown);
        expect(
          sessionNameColour(context, sessions.rowId('codex $thread')),
          sessionNameColour(context, shown),
        );
        expect(sessions.live('codex $thread'), !unloaded);
        await hostAsks(tester, 'beforeQuit');
      },
    );
  }
}
