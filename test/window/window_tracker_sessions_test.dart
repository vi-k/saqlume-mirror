import 'dart:async';

import 'package:flutter/foundation.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show FilledButton, TextButton;
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/console/conversation_prompt.dart'
    show conversationPromptDrafts;
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/job_removal.dart';
import 'package:saqlume/console/prompt_drafts.dart' show PromptDraft;
import 'package:saqlume/console/session_end_card.dart';
import 'package:saqlume/core/ipc/protocol_codec.dart' show RequestEnvelope;
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/panel/blocks/agent_sections.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/session_sections.dart';
import 'package:saqlume/panel/compact_panel.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/centre.dart';
import 'package:saqlume/window/window_layout.dart' show HistoryDrawerPlace;
import 'package:saqlume/window/window_tracker_sessions.dart';

import '../support/claude_screens.dart';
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
    final conversations = <String>[];
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
      showConversation: conversations.add,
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
    // On its Conversation (task 157).
    expect(conversations, ['job:$job']);
    expect(lead.ready, isFalse, reason: 'no prompt drawn yet');
    // Words decided on meanwhile wait for its prompt, no note of them
    // written (task 572); a lead at rest rests all the same.
    expect(lead.asksInstead, isTrue);
    world.ptys.last.say(claudePrompt);
    await tester.pump();
    expect(lead.ready, isTrue);
    expect(lead.asksInstead, isFalse);
    expect(lead.compacting, isFalse);

    // A question of Claude Code's where the prompt was is one from its
    // first frame, not after the console's second: words decided in that
    // second wait for it, not a note (codex review of task 411, round 1,
    // finding 5).
    world.ptys.last.say(claudeLimitMenu);
    await tester.pump();
    expect(lead.asksInstead, isTrue);
    expect(lead.ready, isFalse);
    world.ptys.last.say(claudePrompt);
    await tester.pump();
    expect(lead.asksInstead, isFalse, reason: 'gone within its second');
    // One that stood counts a moment after it went: a compaction chosen in
    // it shows on the row only on the helper's next sweep (round 2,
    // finding 1).
    world.ptys.last.say(claudeLimitMenu);
    await tester.pump(const Duration(seconds: 2));
    world.ptys.last.say(claudePrompt);
    await tester.pump();
    expect(lead.asksInstead, isTrue);
    await tester.pump(const Duration(seconds: 8));
    expect(lead.asksInstead, isFalse);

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
    world.ptys.last.say(claudePrompt);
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

  // Codex review of task 411, round 3, finding 3: words for a session
  // whose console the window does not show waited for its compaction, the
  // helper's note held back meanwhile, though nothing is typed there.
  testWidgets('a holder of Claude Code compacts for the tracker only while '
      'its console is shown', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        agents: [
          {
            ...agentSessionJson(
              id: 'lead-row',
              vendor: 'claude',
              name: 'lead',
              conversationId: 'conv-1',
              jobId: job,
            ),
            'compacting_since': '2026-12-18T10:00:00.000Z',
          },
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

    final lead = sessions.console('claude conv-1')!;
    expect(lead.compacting, isFalse, reason: 'no console shown');
    lead.open();
    await settle(tester);
    await ttyIn(tester, conductor.shown!);
    expect(lead.compacting, isTrue);
    await hostAsks(tester, 'beforeQuit');
  });

  // Task 468: a session with a job or subagents under a turn that is over
  // hears that its phone came; the tracker still takes it for one at work,
  // whose end would cut the job.
  testWidgets('a session rests when its turn is over, whatever goes under it, '
      'with nothing asked, compacted or drafted', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    Map<String, Object?> session(
      String state, {
      String? asked,
      String? packs,
    }) => snapshotJson(
      agents: [
        {
          ...agentSessionJson(
            id: 'waiter',
            vendor: 'claude',
            state: state,
            conversationId: 'conv-1',
            jobId: job,
          ),
          'asked_mid_turn_since': ?asked,
          'compacting_since': ?packs,
        },
      ],
    );
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: session('waitingInput'),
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
    Future<(bool, bool)> marks(Map<String, Object?> snapshot) async {
      helper.publish(snapshot);
      await tester.pump();
      final input = sessions.console('claude conv-1')!;
      return (input.resting, input.atWork);
    }

    const moment = '2026-12-18T10:00:00.000Z';
    expect(await marks(session('waitingInput')), (true, false));
    expect(await marks(session('idleInferred')), (true, false));
    expect(await marks(session('backgroundJob')), (true, true));
    expect(await marks(session('runningSubagents')), (true, true));
    for (final state in [
      'working',
      'waitingPermission',
      'activeInferred',
      'possiblyStuck',
      'of a later helper',
    ]) {
      expect(await marks(session(state)), (false, true), reason: state);
    }
    expect(await marks(session('backgroundJob', asked: moment)), (
      false,
      true,
    ), reason: 'a question the turn ended with');
    expect(await marks(session('waitingInput', packs: moment)), (
      false,
      false,
    ), reason: 'its console need not be shown');

    // What its console shows counts too: a question of Claude Code's, the
    // moment after it, the owner's draft.
    await marks(session('backgroundJob'));
    final input = sessions.console('claude conv-1')!..open();
    await settle(tester);
    await ttyIn(tester, conductor.shown!);
    world.ptys.last.say(claudePrompt);
    await tester.pump();
    expect(input.resting, isTrue);
    world.ptys.last.say(claudeLimitMenu);
    await tester.pump(const Duration(seconds: 2));
    expect(input.resting, isFalse, reason: 'a question stands');
    world.ptys.last.say(claudePrompt);
    await tester.pump();
    expect(input.resting, isFalse, reason: 'a compaction may follow it');
    await tester.pump(const Duration(seconds: 8));
    expect(input.resting, isTrue);
    conductor.shown!.terminal.onOutput!('x');
    expect(input.resting, isFalse, reason: "the owner's draft");
    await hostAsks(tester, 'beforeQuit');
  });

  /// A lead that wrapped up, deleted as the tracker deletes it, with its
  /// console in the centre: what stood there before it comes back, as for
  /// «Удалить» on its row (task 637).
  testWidgets('a lead deleted in the centre leaves what was before it', (
    tester,
  ) async {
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
            conversationId: 'conv-1',
            jobId: job,
            cwd: '~/dev/kj/.claude/worktrees/x',
            project: '~/dev/kj',
          ),
        ],
      ),
    );
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final sessions = windowTrackerSessions(
      opened.controller,
      opened.consoles.conductor,
      host,
      const NativeControl(),
    );
    final lead = sessions.console('claude conv-1')!;
    lead.open();
    await settle(tester);
    expect(opened.controller.centreJob, job);

    unawaited(lead.remove());
    await settle(tester);
    expect(world.removed, [job]);
    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.centreProject, isNull);
    expect(opened.controller.section, DashboardSection.overview);
    await hostAsks(tester, 'beforeQuit');
  });

  // Task 583: «предлагаю автоматически сессию не закрывать, но показывать
  // пикер, в котором можно выбрать: завершить или нет» (the owner,
  // 2026-12-27). When it asks is in `session_ender_test.dart`, the card in
  // `session_end_card_test.dart`; here the window asks of its own centre,
  // consoles and rows, and carries the answer out.
  group('a session whose work is over', () {
    const summary = {
      'at': '2026-08-24T08:11:00.000Z',
      'ready_to_end_at': '2026-08-24T08:11:00.000Z',
      'ending': {
        'project': '/dev/kj',
        'kind': 'task',
        'number': 7,
        'title': 'Icons',
        'outcome': 'done',
        'at': '2026-08-24T08:10:00.000Z',
      },
    };
    Map<String, Object?> finishing({String state = 'waitingInput'}) =>
        snapshotJson(
          agents: [
            {
              ...agentSessionJson(
                id: 'done-row',
                vendor: 'claude',
                state: state,
                name: 'done',
                conversationId: 'conv-1',
                jobId: job,
                cwd: '~/dev/kj',
                project: '~/dev/kj',
                own: true,
              ),
              'last_hook_event_at': '2026-08-24T08:12:00.000Z',
              'conversation': {'key': 'claude:conv-1', 'length': 1},
              'summary': summary,
            },
          ],
        );
    final card = find.byType(SessionEndCard);
    final end = find.byKey(const Key('session-end-yes'));
    final keep = find.byKey(const Key('session-end-keep'));

    List<RequestEnvelope> kept() => [
      for (final request in helper.requests)
        if (request.type == 'keep_session') request,
    ];

    void openIt(WidgetTester tester, WindowCase opened) =>
        windowTrackerSessions(
          opened.controller,
          opened.consoles.conductor,
          tester.widget<CompactPanel>(find.byType(CompactPanel).first).host,
          const NativeControl(),
        ).console('claude conv-1')!.open();

    /// The window on the Conversation of the session [finishing] tells of.
    Future<WindowCase> inIt(WidgetTester tester, FakeConsoleWorld world) async {
      addTearDown(world.cleanUp);
      helper
        ..reply('describe_conversation', {
          'length': 1,
          'entries': [
            {
              'kind': 'answer',
              'text': 'done',
              'at': '2026-08-24T08:12:00.000Z',
            },
          ],
        })
        ..reply('keep_session', {'changed': true});
      final opened = await openWindow(
        tester,
        helper,
        world: world,
        snapshot: finishing(),
      );
      openIt(tester, opened);
      opened.window.setHistoryDrawerOf(
        'job:$job',
        const HistoryDrawerPlace(full: true),
      );
      await settle(tester);
      return opened;
    }

    testWidgets('is asked about in its Conversation, and neither seen nor '
        'left goes by itself', (tester) async {
      final world = FakeConsoleWorld();
      final opened = await inIt(tester, world);
      expect(find.byKey(const Key('row-finished-done-row')), findsOneWidget);
      expect(card, findsOneWidget);
      expect(find.text('Finished #7'), findsOneWidget);

      opened.controller.showProject('~/dev/kj');
      await settle(tester);
      helper.publish(finishing());
      await settle(tester);
      expect(world.removed, isEmpty);
      expect(kept(), isEmpty);

      openIt(tester, opened);
      await settle(tester);
      expect(card, findsOneWidget);
      await hostAsks(tester, 'beforeQuit');
    });

    testWidgets('«End it» deletes it as the bin does, asking nothing more, '
        'once', (tester) async {
      final world = FakeConsoleWorld();
      final gate = Completer<void>();
      world.removalGate = gate.future;
      final opened = await inIt(tester, world);
      final ask = tester.widget<SessionEndCard>(card).ask;
      await tester.tap(end);
      ask.onEnd(null);
      await settle(tester);
      expect(find.byType(FilledButton), findsNothing);
      expect(world.removed, [job]);

      gate.complete();
      await settle(tester);
      expect(opened.controller.centreJob, isNull);
      expect(opened.controller.centreProject, isNull);
      expect(opened.controller.section, DashboardSection.overview);
      await hostAsks(tester, 'beforeQuit');
    });

    testWidgets('one Claude Code did not delete says why, and is asked about '
        'still', (tester) async {
      final world = FakeConsoleWorld()
        ..removals = {job: const JobNotRemoved('worktree has work')};
      final opened = await inIt(tester, world);
      await tester.tap(end);
      await settle(tester);
      expect(world.removed, [job]);
      expect(find.textContaining('worktree has work'), findsOneWidget);
      await tester.tap(find.byType(TextButton).last);
      await settle(tester);

      openIt(tester, opened);
      await settle(tester);
      expect(card, findsOneWidget);
      expect(tester.widget<SessionEndCard>(card).ask.busy, isFalse);
      expect(kept(), isEmpty);
      await hostAsks(tester, 'beforeQuit');
    });

    testWidgets('a turn begun before the press is not cut off', (tester) async {
      final world = FakeConsoleWorld();
      await inIt(tester, world);
      final ask = tester.widget<SessionEndCard>(card).ask;
      helper.publish(finishing(state: 'working'));
      await settle(tester);
      expect(card, findsNothing);
      ask.onEnd(null);
      await settle(tester);
      expect(world.removed, isEmpty);
      await hostAsks(tester, 'beforeQuit');
    });

    testWidgets('«Keep it» is told to the helper, and the question goes', (
      tester,
    ) async {
      final world = FakeConsoleWorld();
      final opened = await inIt(tester, world);
      await tester.tap(keep);
      await settle(tester);
      expect(card, findsNothing);
      expect(find.byKey(const Key('row-finished-done-row')), findsNothing);
      expect(kept().single.payload, {'vendor': 'claude', 'session': 'conv-1'});
      expect(opened.controller.centreJob, job);
      expect(world.removed, isEmpty);
      await hostAsks(tester, 'beforeQuit');
    });

    testWidgets('a helper older than the window brings the question back and '
        'says what to do', (tester) async {
      final world = FakeConsoleWorld();
      await inIt(tester, world);
      helper.refuse('keep_session', code: 'unknown_request', message: 'What?');
      await tester.tap(keep);
      await settle(tester);
      expect(card, findsOneWidget);
      expect(find.byKey(const Key('session-end-problem')), findsOneWidget);
      expect(
        find.text(
          'The helper is older than the app and did not save your choice. '
          'Register it again in Settings → Helper service.',
        ),
        findsOneWidget,
      );
      await hostAsks(tester, 'beforeQuit');
    });

    testWidgets("with the owner's words left in its console it is asked "
        'about, and not ended', (tester) async {
      final world = FakeConsoleWorld();
      final opened = await inIt(tester, world);
      void conversation({required bool shown}) => opened.window
          .setHistoryDrawerOf('job:$job', HistoryDrawerPlace(full: shown));
      conversation(shown: false);
      await settle(tester);
      await ttyIn(tester, opened.consoles.conductor.shown!);
      world.ptys.last.say(claudePrompt);
      await tester.pump();
      opened.consoles.conductor.shown!.terminal.onOutput!('x');
      conversation(shown: true);
      await settle(tester);
      expect(card, findsOneWidget);
      expect(tester.widget<SessionEndCard>(card).ask.drafted, isTrue);
      await tester.tap(end);
      await settle(tester);
      expect(world.removed, isEmpty);
      await hostAsks(tester, 'beforeQuit');
    });

    // The review of task 572, round 1, finding 9: the words wait for the
    // session to come up, out of the sends held and in no prompt yet.
    testWidgets('a message sent while it comes up keeps it', (tester) async {
      final world = FakeConsoleWorld();
      final opened = await inIt(tester, world);
      opened.consoles.conductor.shown!.type('one more thing', send: true);
      await settle(tester);
      expect(card, findsNothing);
      expect(kept(), hasLength(1));
      expect(world.removed, isEmpty);
      await hostAsks(tester, 'beforeQuit');
    });

    testWidgets('unloaded, it is asked about and deleted the same', (
      tester,
    ) async {
      final world = FakeConsoleWorld();
      final opened = await inIt(tester, world);
      helper.publish(
        snapshotJson(
          unloadedSessions: [
            {
              ...unloadedSessionJson(
                jobId: job,
                conversationId: 'conv-1',
                name: 'done',
                cwd: '~/dev/kj',
                own: true,
                conversation: {'key': 'claude:conv-1', 'length': 1},
              ),
              'ending': summary['ending'],
              'ready_to_end_at': summary['ready_to_end_at'],
            },
          ],
        ),
      );
      await settle(tester);
      opened.controller.showConsole(job);
      await settle(tester);
      expect(card, findsOneWidget);
      await tester.tap(end);
      await settle(tester);
      expect(world.removed, [job]);
      await hostAsks(tester, 'beforeQuit');
    });
  });

  // Task 179: the holder's process `/clear`ed, and another process
  // `/resume`d its old conversation. The tracker still names the old id
  // with the holder's process: its console is the row of that process,
  // whatever conversation it shows now. A process the window has no row of
  // is by the holder's id.
  testWidgets("a holder of a process is that process's console, not another "
      "row's of the same conversation", (tester) async {
    const resumedJob = '5a6b7c8d';
    const started = '2026-08-24T08:00:00.123Z';
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'cleared',
            vendor: 'claude',
            name: 'cleared',
            conversationId: 'conv-b',
            jobId: job,
            pid: 4242,
            startedAt: started,
          ),
          agentSessionJson(
            id: 'resumed',
            vendor: 'claude',
            name: 'resumed',
            conversationId: 'conv-a',
            jobId: resumedJob,
            pid: 5353,
            startedAt: '2026-08-24T09:00:00.000Z',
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
    final held = TrackerProcess(
      pid: 4242,
      startTime: DateTime.parse(started).microsecondsSinceEpoch + 456,
    );

    sessions.consoleOf('claude conv-a', held)!.open();
    await settle(tester);
    expect(conductor.shown?.job, job, reason: "the holder's process");

    // A process with no row is gone: the holder is the session under its
    // id, as the helper's `heldBy` reads it — a background session Claude
    // Code started again in a new process (offer 2 of epic 186).
    const gone = TrackerProcess(pid: 77, startTime: 1);
    sessions.consoleOf('claude conv-a', gone)!.open();
    await settle(tester);
    expect(conductor.shown?.job, resumedJob, reason: 'a gone process');
    expect(sessions.liveOf('claude conv-a', gone), isTrue);
    expect(sessions.rowIdOf('claude conv-a', gone), 'resumed');
    expect(sessions.liveOf('claude conv-a', held), isTrue);
    // Nobody under the id: none.
    expect(sessions.consoleOf('claude conv-z', gone), isNull);
    expect(sessions.liveOf('claude conv-z', gone), isFalse);
    sessions.consoleOf('claude conv-a', held)!.open();
    await settle(tester);
    expect(conductor.shown?.job, job, reason: "the holder's process again");
    expect(sessions.consoleOf('claude conv-a', null)?.canEnd, isTrue);
    sessions.consoleOf('claude conv-a', null)!.open();
    await settle(tester);
    expect(conductor.shown?.job, resumedJob, reason: 'no process: by the id');
    await hostAsks(tester, 'beforeQuit');
  });

  // A periodic run's session is not removed over words of the owner's
  // that stand in its History's own field (the first review of task 391).
  testWidgets("a holder's words of the owner count those in its History's "
      'field', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'run',
            vendor: 'claude',
            name: 'run',
            conversationId: 'conv-r',
            jobId: job,
          ),
        ],
      ),
    );
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final sessions = windowTrackerSessions(
      opened.controller,
      opened.consoles.conductor,
      host,
      const NativeControl(),
    );
    addTearDown(() => conversationPromptDrafts.put('conv-r', null));
    final input = sessions.consoleOf('claude conv-r', null)!;
    expect(input.ownerWords, isFalse);

    conversationPromptDrafts.put('conv-r', PromptDraft.atEnd('wait'));
    expect(input.ownerWords, isTrue);
    conversationPromptDrafts.put('conv-r', PromptDraft.atEnd('  '));
    expect(input.ownerWords, isFalse, reason: 'blank is no words');

    // An answer to the session's own question is held as a message is, and
    // is none (task 530).
    addTearDown(heldSends.forget);
    HeldSend held(HeldKind kind) =>
        HeldSend(kind: kind, go: () {}, back: () {});
    heldSends.hold('run', held(HeldKind.picker));
    expect(input.ownerWords, isTrue);
    expect(input.unsentMessage, isFalse);
    heldSends.hold('run', held(HeldKind.prompt));
    expect(input.unsentMessage, isTrue);
    heldSends.forget();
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

  // Task 277: a holder whose conversation sleeps, unloaded and Saqlume's,
  // is live for the tracker with no console, named by its grey row; the
  // process the tracker wrote gone, it lives by its id. A foreign one is
  // gone, as it was.
  testWidgets('a sleeping holder of the window is live by its grey row, '
      'with no console', (tester) async {
    const sleeper = '7a1b2c3d';
    const foreign = '8e9f0a1b';
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        unloadedSessions: [
          unloadedSessionJson(
            jobId: sleeper,
            conversationId: 'Conv-S',
            name: 'sleeper',
            own: true,
          ),
          unloadedSessionJson(
            jobId: foreign,
            conversationId: 'conv-f',
            name: 'foreign',
            own: false,
          ),
          unloadedThreadJson(
            threadId: thread,
            name: 'codex sleeper',
            own: true,
          ),
        ],
        liveSessions: const [],
        sleepingSessions: ['claude conv-s', 'codex $thread'],
      ),
    );
    final sessions = windowTrackerSessions(
      opened.controller,
      opened.consoles.conductor,
      tester.widget<CompactPanel>(find.byType(CompactPanel).first).host,
      const NativeControl(),
    );
    const gone = TrackerProcess(pid: 4242, startTime: 1765180800000123);

    expect(sessions.live('claude conv-s'), isTrue);
    expect(sessions.asleep('claude conv-s', null), isTrue);
    expect(sessions.console('claude conv-s'), isNull, reason: 'no process');
    expect(sessions.name('claude conv-s'), 'sleeper');
    expect(sessions.rowIdOf('claude conv-s', null), 'job-claude-501-$sleeper');
    // The process `take_task` wrote is gone, and the conversation sleeps:
    // the holder lives by its id («Одно правило»).
    expect(sessions.liveOf('claude conv-s', gone), isTrue);
    expect(sessions.asleep('claude conv-s', gone), isTrue);
    expect(sessions.rowIdOf('claude conv-s', gone), 'job-claude-501-$sleeper');

    expect(sessions.live('codex $thread'), isTrue);
    expect(sessions.asleep('codex $thread', null), isTrue);
    expect(sessions.name('codex $thread'), 'codex sleeper');

    expect(sessions.live('claude conv-f'), isFalse, reason: 'foreign');
    expect(sessions.liveOf('claude conv-f', gone), isFalse);
    expect(sessions.asleep('claude conv-f', null), isFalse);
    expect(sessions.name('claude conv-f'), isNull);

    // The review of task 277: the helper naming a foreign conversation
    // asleep does not make its grey row one the window wakes. The window
    // asks the row whose it is itself.
    helper.publish(
      snapshotJson(
        unloadedSessions: [
          unloadedSessionJson(
            jobId: foreign,
            conversationId: 'conv-f',
            name: 'foreign',
            own: false,
          ),
        ],
        liveSessions: const [],
        sleepingSessions: ['claude conv-f'],
      ),
    );
    await tester.pump();
    expect(sessions.asleep('claude conv-f', null), isFalse);
    expect(sessions.asleep('claude conv-f', gone), isFalse);
    expect(sessions.name('claude conv-f'), isNull);
    expect(sessions.rowIdOf('claude conv-f', gone), isNull);

    // A helper that names none asleep: as before, a grey row is gone.
    helper.publish(
      snapshotJson(
        unloadedSessions: [
          unloadedSessionJson(
            jobId: sleeper,
            conversationId: 'Conv-S',
            name: 'sleeper',
            own: true,
          ),
        ],
        liveSessions: const [],
      ),
    );
    await tester.pump();
    expect(sessions.live('claude conv-s'), isFalse);
    expect(sessions.liveOf('claude conv-s', gone), isFalse);
    expect(sessions.asleep('claude conv-s', null), isFalse);
    expect(sessions.name('claude conv-s'), isNull);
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
    final conversations = <String>[];
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
      showConversation: conversations.add,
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
    expect(conversations, ['thread:$thread'], reason: 'on its Conversation');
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
  // Two terminals of the window show the thread; the one of another
  // process stands first. The holder's process finds its own row, and
  // the console is that row's terminal, not the first one showing the
  // thread (the sixth review of task 179).
  testWidgets('a holder of a process is the terminal of its own row, not '
      'another showing its thread', (tester) async {
    const newThread = '01a163dc-9f7e-7c63-b187-b82275ddc240';
    const startedAt = '2026-08-24T08:00:00.000Z';
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(tester, helper, world: world);
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final conductor = opened.consoles.conductor;

    host.resumeThread('~', thread);
    await settle(tester);
    final other = conductor.shellTerminals.single;
    for (var turn = 0; turn < 10 && other.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final otherTty = other.shell.tty;
    host.resumeThread('~', newThread);
    await settle(tester);
    final own = conductor.shellTerminals.singleWhere(
      (terminal) => terminal.id != other.id,
    );
    for (var turn = 0; turn < 10 && own.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final ownTty = own.shell.tty;
    expect(otherTty, isNotNull);
    expect(ownTty, isNotNull);
    expect(ownTty, isNot(otherTty));
    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T08:01:00.000Z',
        agents: [
          agentSessionJson(
            id: 'other',
            pid: 111,
            tty: otherTty,
            threadId: thread,
            own: true,
          ),
          agentSessionJson(
            id: 'own',
            pid: 222,
            tty: ownTty,
            threadId: newThread,
            own: true,
          ),
        ],
      ),
    );
    await settle(tester);
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
    );
    final process = TrackerProcess(
      pid: 222,
      startTime: DateTime.parse(startedAt).microsecondsSinceEpoch,
    );
    expect(sessions.rowIdOf('codex $thread', process), 'own');
    final input = sessions.consoleOf('codex $thread', process)!;
    expect(input.canEnd, isTrue);
    input.end();
    await settle(tester);

    final terminals = conductor.shellTerminals
        .map((terminal) => terminal.id)
        .toList();
    await hostAsks(tester, 'beforeQuit');
    expect(terminals, [other.id]);
  });

  // Codex's terminal closes with a command the owner typed in its shell
  // mode: those are the owner's words too (the second review of task 391).
  testWidgets("a codex holder's words of the owner count a command typed in "
      'its shell mode', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(tester, helper, world: world);
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final conductor = opened.consoles.conductor;
    host.resumeThread('~', thread);
    await settle(tester);
    final terminal = conductor.shellTerminals.single;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T08:01:00.000Z',
        agents: [
          agentSessionJson(
            id: 'run',
            pid: 222,
            tty: terminal.shell.tty,
            threadId: thread,
            own: true,
          ),
        ],
      ),
    );
    await settle(tester);
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
    );
    final input = sessions.consoleOf('codex $thread', null)!;
    expect(input.ownerWords, isFalse);

    terminal.shell.terminal.write('\x1b[2J\x1b[H!  echo probe\r\n');
    expect(input.ownerWords, isTrue);
    await hostAsks(tester, 'beforeQuit');
  });

  // Task 530, the review's second round: the owner left a session that was
  // ending in the half second between Saqlume's words and their Return, and
  // the words counted as a message of theirs.
  testWidgets("the window's own words waiting for their Return in codex's "
      "composer are no message of the owner's", (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(tester, helper, world: world);
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final conductor = opened.consoles.conductor;
    host.resumeThread('~', thread);
    await settle(tester);
    final terminal = conductor.shellTerminals.single;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T08:01:00.000Z',
        agents: [
          agentSessionJson(
            id: 'run',
            pid: 222,
            tty: terminal.shell.tty,
            threadId: thread,
            own: true,
          ),
        ],
      ),
    );
    await settle(tester);
    final input = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
    ).consoleOf('codex $thread', null)!;
    final shell = terminal.shell;
    world.ptys.last.say(
      '\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07'
      '\x1b[?2004h\x1b[2J\x1b[H› ',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(input.unsentMessage, isFalse);
    expect(input.listOrMessage, isFalse);

    expect(input.send('Saqlume: wrap up'), isTrue);
    world.ptys.last.say('Saqlume: wrap up');
    await tester.pump(const Duration(milliseconds: 100));
    expect(input.typing, isTrue);
    expect(input.drafting, isTrue);
    expect(input.unsentMessage, isFalse);
    shell.terminal.onOutput!('x');
    expect(input.unsentMessage, isTrue, reason: 'their key waits after it');
    await hostAsks(tester, 'beforeQuit');
  });

  // The review of task 583, round 2, finding 2: tcsh marks no commands, and
  // words that open with a number were not seen in it.
  testWidgets('words that open with a number are seen in codex of a shell '
      'that marks no commands', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(tester, helper, world: world);
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final conductor = opened.consoles.conductor;
    host.resumeThread('~', thread);
    await settle(tester);
    final terminal = conductor.shellTerminals.single;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T08:01:00.000Z',
        agents: [
          agentSessionJson(
            id: 'run',
            pid: 222,
            tty: terminal.shell.tty,
            threadId: thread,
            own: true,
          ),
        ],
      ),
    );
    await settle(tester);
    final input = windowRowInput(
      opened.controller.agentRows.singleWhere((row) => row.id == 'run'),
      opened.controller,
      conductor,
      host,
      const NativeControl(),
    )!;
    world.ptys.last.say('\x1b[2J\x1b[H› 1. Check the build\r\n');
    await tester.pump(const Duration(milliseconds: 100));
    expect(terminal.shell.commandSince, isNull);
    expect(input.listOrMessage, isTrue);
    await hostAsks(tester, 'beforeQuit');
  });

  // Task 530: a live session with no console in the window gets one unseen.
  testWidgets('the console of a live job is brought up unseen, and held till '
      'let go of', (tester) async {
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
            conversationId: 'conv-1',
            jobId: job,
            state: 'waiting_input',
          ),
          agentSessionJson(
            id: 'outside',
            vendor: 'claude',
            name: 'outside',
            conversationId: 'conv-2',
          ),
        ],
      ),
    );
    final conductor = opened.consoles.conductor;
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      tester.widget<CompactPanel>(find.byType(CompactPanel).first).host,
      const NativeControl(),
    );
    final shown = conductor.shown;
    expect(sessions.raise('claude conv-2', null), isNull, reason: 'no job');
    expect(sessions.raise('codex conv-1', null), isNull);

    final letGo = sessions.raise('claude conv-1', null);
    expect(letGo, isNotNull);
    await settle(tester);
    expect(conductor.consoleShowing(job), isNotNull);
    expect(conductor.shown, shown);
    await ttyIn(tester, conductor.consoleShowing(job)!);
    world.ptys.last.say(claudePrompt);
    await tester.pump();
    expect(sessions.console('claude conv-1')!.ready, isTrue);
    expect(sessions.raise('claude conv-1', null), isNull, reason: 'it is up');
    letGo!();
    await hostAsks(tester, 'beforeQuit');
  });

  // The review of task 572, round 1, finding 5: the helper shows a session
  // opened by its grey row till Claude Code writes its file.
  testWidgets('a sleeping holder coming up in a console of the window has '
      'it, what is decided waiting there', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        unloadedSessions: [
          unloadedSessionJson(jobId: job, conversationId: 'conv-s', own: true),
        ],
        liveSessions: const [],
        sleepingSessions: ['claude conv-s'],
      ),
    );
    final conductor = opened.consoles.conductor;
    expect(
      conversationPromptDrafts.disk?.directory,
      conductor.promptDrafts.directory,
      reason: 'finding 1: a draft of the last run is found',
    );
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      tester.widget<CompactPanel>(find.byType(CompactPanel).first).host,
      const NativeControl(),
    );
    const gone = TrackerProcess(pid: 4242, startTime: 1765180800000123);
    expect(sessions.console('claude conv-s'), isNull);

    conductor.open(job);
    await settle(tester);
    for (final process in [null, gone]) {
      final input = sessions.consoleOf('claude conv-s', process);
      expect(input?.asksInstead, isTrue);
      expect(input?.ready, isFalse);
      expect(input?.resting, isFalse);
    }

    // The input line stands before the helper shows its process (round 2,
    // finding 2): the words wait for its row, and are typed then.
    await ttyIn(tester, conductor.consoleShowing(job)!);
    world.ptys.last.say(claudePrompt);
    await tester.pump();
    for (final process in [null, gone]) {
      final input = sessions.consoleOf('claude conv-s', process);
      expect(input?.asksInstead, isTrue);
      expect(input?.ready, isFalse);
    }
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'process-s',
            vendor: 'claude',
            conversationId: 'conv-s',
            jobId: job,
            state: 'waiting_input',
          ),
        ],
      ),
    );
    await settle(tester);
    final live = sessions.console('claude conv-s');
    expect(live?.asksInstead, isFalse);
    expect(live?.ready, isTrue);
    await hostAsks(tester, 'beforeQuit');
  });

  // The holder's process runs codex in a terminal outside the window, on
  // another thread by now; a terminal of the window opened the holder's
  // thread for another process, its row not yet in the snapshot. That
  // terminal is not the holder's console (the seventh review of task 179).
  testWidgets('a holder of a process in a terminal outside the window has '
      'no console in a terminal of the window showing its thread', (
    tester,
  ) async {
    const newThread = '01a163dc-9f7e-7c63-b187-b82275ddc240';
    const startedAt = '2026-08-24T08:00:00.000Z';
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(tester, helper, world: world);
    final host = tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host;
    final conductor = opened.consoles.conductor;

    host.resumeThread('~', thread);
    await settle(tester);
    final other = conductor.shellTerminals.single;
    for (var turn = 0; turn < 10 && other.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(other.shell.tty, isNotNull);
    expect(other.shell.tty, isNot('ttys777'));
    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T08:01:00.000Z',
        agents: [
          agentSessionJson(
            id: 'outside',
            pid: 222,
            tty: 'ttys777',
            threadId: newThread,
            own: false,
          ),
        ],
      ),
    );
    await settle(tester);
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
    );
    final process = TrackerProcess(
      pid: 222,
      startTime: DateTime.parse(startedAt).microsecondsSinceEpoch,
    );
    expect(sessions.rowIdOf('codex $thread', process), 'outside');
    final input = sessions.consoleOf('codex $thread', process);
    expect(input, isNull);
    if (input?.canEnd ?? false) input!.end();
    await settle(tester);
    final terminalIds = conductor.shellTerminals
        .map((terminal) => terminal.id)
        .toList();
    await hostAsks(tester, 'beforeQuit');
    expect(terminalIds, [other.id]);
  });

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
    final conversations = <String>[];
    final sessions = windowTrackerSessions(
      opened.controller,
      conductor,
      host,
      const NativeControl(),
      showConversation: conversations.add,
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
    expect(conversations, isEmpty, reason: 'a terminal has no Conversation');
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

  /// «кнопка открыть задачу пусть переводит в Беседу» (the owner, task
  /// 157): the holder's sign shows its session on its Conversation, with
  /// a file tab of the row's shown before.
  testWidgets("the window's holder opens on its Conversation", (tester) async {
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
            conversationId: 'conv-1',
            jobId: job,
          ),
        ],
      ),
    );
    const key = 'job:$job';
    opened.window.openFileTab(key, '/tmp/notes.md');
    expect(opened.window.layout.historyDrawerOf(key).full, isFalse);
    final sessions = tester
        .widget<CentrePages>(find.byType(CentrePages))
        .tracker!
        .sessions!;
    sessions.console('claude conv-1')!.open();
    await settle(tester);
    expect(opened.consoles.conductor.shown?.job, job);
    expect(opened.window.layout.historyDrawerOf(key).full, isTrue);
    expect(opened.window.layout.fileTabs[key]?.shown, isNull);
    await hostAsks(tester, 'beforeQuit');
  });
}
