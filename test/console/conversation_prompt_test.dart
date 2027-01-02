import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/console_session.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/prompt_drafts.dart';
import 'package:saqlume/console/prompt_rule.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/pending_picker.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/launching_row.dart';
import 'package:saqlume/markdown/md_glyphs.dart' show timeColour;
import 'package:saqlume/window/edit_menu.dart';

import '../support/snapshot_fixtures.dart';

// «серого фона нет ни у строки промпта, ни у карточки пикера … над и под
// каждым — по строке с горизонтальной чертой … ❯ стоит у самого левого
// края» (the owner's task 209, 2026-12-08).
void main() {
  final session = AgentSession.fromJson({
    ...agentSessionJson(id: 'p1', vendor: 'claude', conversationId: 'abc'),
    'conversation': {'key': 'claude:abc', 'length': 1},
  });
  final prompt = find.byKey(const ValueKey('conversation-prompt'));
  final field = find.byKey(const ValueKey('conversation-prompt-field'));
  final sign = find.byKey(const ValueKey('conversation-prompt-sign'));
  final rules = find.byType(PromptRule);
  late FocusNode keys;

  setUp(() => keys = FocusNode());
  tearDown(() {
    keys.dispose();
    conversationPromptDrafts.clear();
  });

  Future<void> pump(
    WidgetTester tester, {
    double width = 600,
    AgentSession? shown,
    ConsoleQuestion? question,
    bool holds = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: ConversationPrompt(
                session: shown ?? session,
                focusNode: keys,
                question: question,
                holds: holds,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  // Task 565: with sessions opening on their Conversation, a console that
  // did not open would say so where nobody looks.
  testWidgets('says over the field why the console shows no viewer', (
    tester,
  ) async {
    final changed = ValueNotifier(0);
    addTearDown(changed.dispose);
    ConsoleState? state;
    var again = 0;
    var opened = 0;
    await pump(
      tester,
      question: ConsoleQuestion(
        changed: changed,
        asks: () => false,
        over: () => state,
        again: () => again++,
        open: () => opened++,
      ),
    );
    final line = find.byKey(const ValueKey('conversation-console-over'));
    final button = find.byKey(const ValueKey('conversation-console-again'));
    expect(line, findsNothing);
    for (final (now, says, word) in [
      (const ConsoleClosed(), 'The conversation is closed', 'Connect again'),
      (
        const ConsoleFailed(ConsoleFailure.didNotStart),
        'The console could not start Claude Code',
        'Try again',
      ),
      (
        const ConsoleAttachFailed(1),
        "Couldn't open the conversation (code 1)",
        'Try again',
      ),
    ]) {
      state = now;
      changed.value++;
      await tester.pump();
      expect(tester.widget<Text>(line).data, says);
      expect(tester.widget<Text>(button).data, word);
    }
    await tester.tap(button);
    expect((again, opened), (1, 0));
    await tester.tap(line);
    expect((again, opened), (1, 1));
  });

  // Task 411: the console's question no hook names, Claude Code's as it
  // resumes a long conversation; the owner's answer in the Conversation was
  // lost to it.
  testWidgets('says over the field while the console asks a question, and '
      'that what was pressed waits for it; a press opens the console', (
    tester,
  ) async {
    final changed = ValueNotifier(0);
    addTearDown(changed.dispose);
    var asks = false;
    var waits = false;
    var opened = 0;
    var held = <String>[];
    final line = find.byKey(const ValueKey('conversation-console-asks'));
    await pump(
      tester,
      question: ConsoleQuestion(
        changed: changed,
        asks: () => asks,
        waits: () => waits,
        held: () => held,
        open: () => opened++,
      ),
    );
    expect(line, findsNothing);

    asks = true;
    changed.value++;
    await tester.pump();
    expect(line, findsOneWidget);
    expect(
      tester.widget<Text>(line).data,
      'The console is waiting for an answer to its question',
    );
    expect(
      tester.getTopLeft(line).dy,
      lessThan(tester.getTopLeft(field).dy),
      reason: 'over the field',
    );

    waits = true;
    changed.value++;
    await tester.pump();
    expect(tester.widget<Text>(line).data, contains('once you answer it'));

    await tester.tap(line);
    expect(opened, 1);

    // The prompts it keeps, under it, quiet.
    held = ['почини', 'и тесты'];
    changed.value++;
    await tester.pump();
    final first = find.byKey(const ValueKey('conversation-console-held-0'));
    final second = find.byKey(const ValueKey('conversation-console-held-1'));
    expect(tester.widget<Text>(first).data, '❯ почини');
    expect(tester.widget<Text>(second).data, '❯ и тесты');
    expect(
      tester.getTopLeft(first).dy,
      greaterThan(tester.getTopLeft(line).dy),
    );
    expect(tester.getTopLeft(second).dy, lessThan(tester.getTopLeft(field).dy));

    // Gone, the question; the prompts kept a moment more stand alone
    // (codex review of task 411, round 1, finding 1).
    // Gone, the question; what the window still keeps is said, and the
    // prompts stand (codex review of task 411, rounds 1 and 2).
    asks = false;
    changed.value++;
    await tester.pump();
    expect(
      tester.widget<Text>(line).data,
      'What you pressed here goes once the console takes words again',
    );
    expect(tester.widget<Text>(first).data, '❯ почини');
    expect(tester.getTopLeft(second).dy, lessThan(tester.getTopLeft(field).dy));

    held = [];
    changed.value++;
    await tester.pump();
    expect(first, findsNothing);
    expect(line, findsOneWidget, reason: 'an answer waits');

    waits = false;
    held = ['почини'];
    changed.value++;
    await tester.pump();
    expect(line, findsOneWidget, reason: 'a prompt waits');

    held = [];
    changed.value++;
    await tester.pump();
    expect(line, findsNothing);
  });

  testWidgets('no grey ground: a rule in the prompts\' orange over and '
      'under it, the whole width, a line of the console high', (tester) async {
    await pump(tester);
    final cell = consoleCell();
    final line = drawerLineColours(Brightness.light, historyPaint).line;

    expect(
      find.descendant(
        of: prompt,
        matching: find.byWidgetPredicate(
          (widget) =>
              (widget is DecoratedBox &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration as BoxDecoration).color ==
                      promptGround(Brightness.light)) ||
              (widget is ColoredBox &&
                  widget.color == promptGround(Brightness.light)),
        ),
      ),
      findsNothing,
    );
    expect(rules, findsNWidgets(2));
    final frame = tester.getRect(prompt);
    for (final rule in tester.widgetList<PromptRule>(rules)) {
      expect(rule.colour, line);
    }
    final top = tester.getRect(rules.first);
    final bottom = tester.getRect(rules.last);
    expect(top.width, frame.width);
    expect(top.height, closeTo(cell.height, 0.01));
    expect(top.top, frame.top);
    expect(bottom.bottom, frame.bottom);
    // One line of words between them.
    await tester.enterText(field, 'go');
    await tester.pump();
    expect(tester.getSize(prompt).height, closeTo(3 * cell.height, 0.01));
  });

  testWidgets('❯ at the very edge in the colour of the ways to go on, the '
      'words two cells in', (tester) async {
    await pump(tester);
    final cell = consoleCell();
    final line = drawerLineColours(Brightness.light, historyPaint).line;

    final mark = tester.widget<Text>(sign);
    expect(mark.data, '❯');
    expect(mark.style!.color, timeColour(Brightness.light, line));
    expect(tester.getTopLeft(sign).dx, tester.getTopLeft(prompt).dx);
    expect(
      tester.getTopLeft(field).dx,
      closeTo(tester.getTopLeft(prompt).dx + 2 * cell.width, 0.01),
    );
    expect(
      tester.widget<TextField>(field).decoration!.maintainHintSize,
      isFalse,
    );
  });

  testWidgets('the refusal stands between the rules, over the field', (
    tester,
  ) async {
    await pump(tester);
    // No console takes it: refused.
    await tester.enterText(field, 'run the tests');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    final refused = find.byKey(const ValueKey('conversation-prompt-refused'));
    expect(refused, findsOneWidget);
    final line = tester.getRect(refused);
    expect(line.top, greaterThanOrEqualTo(tester.getRect(rules.first).bottom));
    expect(line.bottom, lessThanOrEqualTo(tester.getRect(field).top + 0.01));
    expect(
      line.left,
      closeTo(tester.getTopLeft(field).dx, 0.01),
      reason: 'two cells in, as the words',
    );
  });

  // Task 572: words sent to a session unloaded came back after ten
  // seconds, though it was only coming up.
  testWidgets('says over the field that the session is still coming up while '
      'words wait for it, how to take them back, and nothing with none', (
    tester,
  ) async {
    final changed = ValueNotifier(0);
    addTearDown(changed.dispose);
    var (wakes, asks) = (true, false);
    var held = <String>[];
    final line = find.byKey(const ValueKey('conversation-console-asks'));
    await pump(
      tester,
      question: ConsoleQuestion(
        changed: changed,
        asks: () => asks,
        waits: () => held.isNotEmpty,
        wakes: () => wakes,
        takesBack: () => held.isNotEmpty,
        held: () => held,
      ),
    );
    expect(line, findsNothing);

    held = ['почини'];
    changed.value++;
    await tester.pump();
    expect(
      tester.widget<Text>(line).data,
      'The session is still coming up: what you sent goes by itself · Esc to '
      'take back',
    );
    expect(find.text('❯ почини'), findsOneWidget);

    asks = true;
    changed.value++;
    await tester.pump();
    expect(
      tester.widget<Text>(line).data,
      allOf(contains('once you answer it'), endsWith('· Esc to take back')),
    );

    (wakes, asks) = (false, false);
    changed.value++;
    await tester.pump();
    expect(
      tester.widget<Text>(line).data,
      startsWith('What you pressed here goes once the console takes'),
    );
  });

  // After `/new` in codex the row shows no conversation, then the new one:
  // what is written goes with it, as after Claude Code's `/clear` (task
  // 308). A guard: the field did so before, the row's words change.
  // Task 481: a picker of eight questions would push the page out of sight.
  testWidgets("a console's long picker takes a third of the window at most, "
      'and a press on it opens the console', (tester) async {
    var opened = 0;
    await pump(
      tester,
      question: ConsoleQuestion(
        changed: ValueNotifier(0),
        asks: () => true,
        questions: [
          for (var i = 1; i <= 8; i++)
            PickerQuestion(
              question: 'Which part $i?',
              options: [
                for (var j = 1; j <= 8; j++)
                  PickerOption(label: 'Way $i.$j', description: 'the why'),
              ],
            ),
        ],
        open: () => opened++,
      ),
    );
    final list = find.byKey(const ValueKey('conversation-console-questions'));
    final third =
        tester.view.physicalSize.height / tester.view.devicePixelRatio / 3;
    expect(tester.getSize(list).height, moreOrLessEquals(third));
    expect(tester.takeException(), isNull);
    final last = find.text('  · Way 8.8 — the why', findRichText: true);
    expect(last.hitTestable(), findsNothing);
    await tester.drag(list, const Offset(0, -4000));
    await tester.pump();
    expect(last.hitTestable(), findsOneWidget);
    expect(opened, 0);
    await tester.tap(last);
    expect(opened, 1);
  });

  testWidgets("a codex row's draft goes with it from the old thread to the "
      'new one, straight or through none', (tester) async {
    AgentSession codex(String? conversation) => AgentSession.fromJson(
      agentSessionJson(id: 'x1', vendor: 'codex', conversationId: conversation),
    );
    Future<void> show(AgentSession row) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: ConversationPrompt(session: row, focusNode: keys),
          ),
        ),
      );
      await tester.pump();
    }

    // Straight on, and by way of none, the row's own id the draft's key.
    for (final through in [false, true]) {
      conversationPromptDrafts.clear();
      await show(codex('thread-a'));
      await tester.enterText(field, 'go on');
      await tester.pump();
      if (through) await show(codex(null));
      await show(codex('thread-b'));
      expect(
        tester.widget<TextField>(field).controller!.text,
        'go on',
        reason: through ? 'by way of no conversation' : 'straight on',
      );
    }
  });

  // «начал писать промпт в Беседе, через несколько секунд экран моргнул
  // и мой введённый текст исчез» (the owner, 2026-12-16).
  group("a launch's draft", () {
    const launch = LaunchingSession(
      id: 'launch:1',
      folder: '/Users/owner/work/panel',
      name: 'kj',
      job: 'ab12cd34',
    );
    const codexLaunch = LaunchingSession(
      id: 'launch:2',
      folder: '/Users/owner/work/panel',
      name: 'cx',
      vendor: AgentVendor.codex,
      tty: '/dev/ttys004',
    );
    AgentSession row(String id, {String? job, String? tty, String? vendor}) =>
        AgentSession.fromJson(
          agentSessionJson(
            id: id,
            vendor: vendor ?? 'claude',
            jobId: job,
            tty: tty,
            conversationId: 'talk-$id',
          ),
        );
    Future<void> show(WidgetTester tester, AgentSession shown) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: ConversationPrompt(session: shown, focusNode: keys),
          ),
        ),
      );
      await tester.pump();
    }

    String written(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.text;

    for (final (name, from, to) in [
      ('claude', launch, row('p1', job: 'ab12cd34')),
      ('codex', codexLaunch, row('x1', tty: '/dev/ttys004', vendor: 'codex')),
    ]) {
      testWidgets('goes on in the helper\'s row of the launch, $name', (
        tester,
      ) async {
        await show(tester, from.asRow(home: '/Users/owner'));
        await tester.enterText(field, 'half a prompt');
        await tester.pump();
        await show(tester, to);
        expect(written(tester), 'half a prompt');
      });
    }

    // The second review of task 384, finding 1: the window carries the
    // launch's words as the snapshot comes, and the field, still showing
    // the launch until the next frame, takes a letter meanwhile.
    for (final (name, from, to) in [
      ('claude', launch, row('p1', job: 'ab12cd34')),
      ('codex', codexLaunch, row('x1', tty: '/dev/ttys004', vendor: 'codex')),
    ]) {
      testWidgets('a letter typed as the window carries it goes on once, '
          '$name', (tester) async {
        final standing = from.asRow(home: '/Users/owner');
        await show(tester, standing);
        await tester.enterText(field, 'my draft');
        await tester.pump();
        carryLaunchPrompt(standing.id, to);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'my draft!',
            selection: TextSelection(baseOffset: 3, extentOffset: 9),
          ),
        );
        await show(tester, to);
        final text = tester.widget<TextField>(field).controller!;
        expect(text.text, 'my draft!');
        expect(
          text.selection,
          const TextSelection(baseOffset: 3, extentOffset: 9),
        );
      });
    }

    testWidgets('stays with the launch when another session is shown', (
      tester,
    ) async {
      final standing = launch.asRow(home: '/Users/owner');
      await show(tester, standing);
      await tester.enterText(field, 'half a prompt');
      await tester.pump();
      await show(tester, row('p2', job: 'ef56ab78'));
      expect(written(tester), isEmpty);
      await show(tester, standing);
      expect(written(tester), 'half a prompt');
    });
  });

  // «после восстановления сессии из выгруженных через несколько секунд
  // очищается промпт» (the owner's task 408, 2026-12-18): the row of the
  // unloaded conversation goes as the helper sees its process.
  group("an unloaded session's draft", () {
    const thread = '01a164ad-82ff-7c60-b8ab-944bee4e580a';
    final sleeping = UnloadedSession.fromJson(
      unloadedSessionJson(conversationId: 'talk-1'),
    ).asRow;
    final sleepingThread = UnloadedSession.fromJson(
      unloadedThreadJson(threadId: thread),
    ).asRow;
    AgentSession live(String conversation, {String vendor = 'claude'}) =>
        AgentSession.fromJson(
          agentSessionJson(
            id: 'p-$conversation',
            vendor: vendor,
            jobId: vendor == 'claude' ? 'bb0b8993' : null,
            conversationId: conversation,
          ),
        );
    Future<void> show(
      WidgetTester tester,
      AgentSession shown, {
      PromptDrafts? drafts,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: ConversationPrompt(
              session: shown,
              focusNode: keys,
              drafts: drafts,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    String written(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.text;

    for (final (name, from, to) in [
      ('claude', sleeping, live('talk-1')),
      ('codex', sleepingThread, live(thread, vendor: 'codex')),
    ]) {
      testWidgets('goes on in the row of its process, $name', (tester) async {
        await show(tester, from);
        await tester.enterText(field, 'half a prompt');
        await tester.pump();
        await show(tester, to);
        expect(written(tester), 'half a prompt');
      });
    }

    testWidgets('goes on in the row of its process shown after another', (
      tester,
    ) async {
      await show(tester, sleeping);
      await tester.enterText(field, 'half a prompt');
      await tester.pump();
      await show(tester, live('talk-9'));
      expect(written(tester), isEmpty, reason: 'another conversation');
      await show(tester, live('talk-1'));
      expect(written(tester), 'half a prompt');
    });

    testWidgets('kept on the disk under its row before, comes back to it and '
        'goes on in its process', (tester) async {
      final temporary = Directory.systemTemp.createTempSync('unloaded_draft');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final drafts = PromptDrafts('${temporary.path}/prompt-drafts');
      expect(
        drafts.keep(sleeping.id, PromptDraft.atEnd('written last week')),
        isTrue,
      );
      await show(tester, sleeping, drafts: drafts);
      expect(written(tester), 'written last week');
      await show(tester, live('talk-1'), drafts: drafts);
      expect(written(tester), 'written last week');
    });

    // The first review of task 408, finding 1: the conversation woken with
    // its Conversation never opened on its unloaded row.
    for (final (name, before, process) in [
      (
        'claude',
        sleeping.id,
        agentSessionJson(
          id: 'process-claude-501-7-1',
          vendor: 'claude',
          jobId: 'bb0b8993',
          conversationId: 'talk-1',
        ),
      ),
      (
        'codex',
        sleepingThread.id,
        agentSessionJson(
          id: 'process-codex-501-8-1',
          vendor: 'codex',
          conversationId: thread,
        ),
      ),
    ]) {
      testWidgets('kept on the disk under its row before, comes to its '
          'process shown first, $name', (tester) async {
        final temporary = Directory.systemTemp.createTempSync('unloaded_draft');
        addTearDown(() => temporary.deleteSync(recursive: true));
        final drafts = PromptDrafts('${temporary.path}/prompt-drafts');
        expect(
          drafts.keep(before, PromptDraft.atEnd('written last week')),
          isTrue,
        );
        await show(tester, AgentSession.fromJson(process), drafts: drafts);
        expect(written(tester), 'written last week');
      });
    }

    testWidgets("kept on the disk under another job's row, stays there", (
      tester,
    ) async {
      final temporary = Directory.systemTemp.createTempSync('unloaded_draft');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final drafts = PromptDrafts('${temporary.path}/prompt-drafts');
      expect(
        drafts.keep('job-claude-501-ef56ab78', PromptDraft.atEnd('elsewhere')),
        isTrue,
      );
      await show(
        tester,
        AgentSession.fromJson(
          agentSessionJson(
            id: 'process-claude-501-7-1',
            vendor: 'claude',
            jobId: 'bb0b8993',
            conversationId: 'talk-1',
          ),
        ),
        drafts: drafts,
      );
      expect(written(tester), isEmpty);
    });

    // The first review of task 408, finding 3: codex's shared server shows
    // the thread before its window's row names it, and the window hides the
    // thread's row once the window's comes.
    test("a codex send held for its row goes by the thread's row to its "
        "window's", () {
      final said = <String>[];
      heldSends.hold(
        sleepingThread.id,
        HeldSend(
          kind: HeldKind.prompt,
          text: 'go on',
          go: () => said.add('go'),
          back: () => said.add('back'),
        ),
      );
      final threads = AgentSession.fromJson(
        agentSessionJson(
          id: 'thread-$thread',
          vendor: 'codex',
          pid: null,
          threadId: thread,
          conversationId: thread,
        ),
      );
      final window = live(thread, vendor: 'codex');
      final again = carryWokenSends([sleepingThread], [threads]);
      expect([for (final row in again) row.id], [threads.id]);
      expect(heldSends.of(threads.id).map((send) => send.text), ['go on']);
      expect(carryWokenSends(again, [threads]), hasLength(1));
      expect(carryWokenSends(again, [threads, window]), isEmpty);
      expect(heldSends.holds(threads.id), isFalse);
      expect(heldSends.of(window.id).map((send) => send.text), ['go on']);
      expect(heldSends.undoAll(window.id), isTrue);
      expect(said, ['back']);
    });

    // The second review of task 408, findings 1 and 2: codex's window comes
    // before it names the thread its terminal of the window resumes.
    group('a codex window naming no thread yet', () {
      const tty = '/dev/ttys004';
      setUp(() => codexResumedOnTty = const {tty: thread});
      tearDown(() => codexResumedOnTty = const {});
      AgentSession window({String? conversation}) => AgentSession.fromJson(
        agentSessionJson(
          id: 'process-codex-501-8-1',
          vendor: 'codex',
          tty: tty,
          conversationId: conversation,
        ),
      );

      testWidgets('keeps what is written, once, till it names it', (
        tester,
      ) async {
        await show(tester, sleepingThread);
        await tester.enterText(field, 'half a prompt');
        await tester.pump();
        await show(tester, window());
        expect(written(tester), 'half a prompt');
        await tester.enterText(field, 'half a prompt, more');
        await tester.pump();
        await show(tester, window(conversation: thread));
        expect(written(tester), 'half a prompt, more');
      });

      testWidgets("another terminal's window takes none of it", (tester) async {
        await show(tester, sleepingThread);
        await tester.enterText(field, 'half a prompt');
        await tester.pump();
        await show(
          tester,
          AgentSession.fromJson(
            agentSessionJson(
              id: 'process-codex-501-9-1',
              vendor: 'codex',
              tty: '/dev/ttys009',
            ),
          ),
        );
        expect(written(tester), isEmpty);
      });

      test('a send held for the thread goes to the window, not to the '
          "thread's row it hides", () {
        final said = <String>[];
        heldSends.hold(
          sleepingThread.id,
          HeldSend(
            kind: HeldKind.prompt,
            text: 'go on',
            go: () => said.add('go'),
            back: () => said.add('back'),
          ),
        );
        final threads = AgentSession.fromJson(
          agentSessionJson(
            id: 'thread-$thread',
            vendor: 'codex',
            pid: null,
            threadId: thread,
            conversationId: thread,
          ),
        );
        expect(carryWokenSends([sleepingThread], [threads, window()]), isEmpty);
        expect(heldSends.of(window().id).map((send) => send.text), ['go on']);
        expect(heldSends.undoAll(window().id), isTrue);
        expect(said, ['back']);
      });
    });

    test('a send held for its row goes on held for the row of the process '
        'that woke it, and for no other', () {
      final said = <String>[];
      HeldSend send(String text) => HeldSend(
        kind: HeldKind.prompt,
        text: text,
        go: () => said.add('go $text'),
        back: () => said.add('back $text'),
      );
      heldSends
        ..hold(sleeping.id, send('claude'))
        ..hold(sleepingThread.id, send('codex'));
      final claude = live('talk-1');
      final codex = live(thread, vendor: 'codex');
      carryWokenSends(
        [sleeping, sleepingThread],
        [live('talk-9', vendor: 'codex'), sleeping, codex],
      );
      expect(heldSends.holds(sleeping.id), isTrue, reason: 'not woken yet');
      expect(heldSends.of(codex.id).map((send) => send.text), ['codex']);
      carryWokenSends([sleeping], [claude]);
      expect(heldSends.of(claude.id).map((send) => send.text), ['claude']);
      expect(heldSends.undoAll(claude.id), isTrue);
      expect(heldSends.undoAll(codex.id), isTrue);
      expect(said, ['back claude', 'back codex']);
    });
  });

  testWidgets('a narrow page wraps the hint, a line of words stands one '
      'line high', (tester) async {
    await pump(tester, width: 200);
    final cell = consoleCell();
    expect(tester.getSize(field).height, greaterThan(1.5 * cell.height));

    await tester.enterText(field, 'go');
    await tester.pump();
    expect(tester.getSize(field).height, closeTo(cell.height, 0.01));
  });

  // One field stands for every session, and what Command-Z took back was
  // its last words, whoever's: another session's came into it, and were
  // kept as this one's draft (task 362).
  group('Command-Z', () {
    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
    AgentSession row(String id, {String? conversation}) =>
        AgentSession.fromJson(
          agentSessionJson(
            id: id,
            vendor: 'claude',
            conversationId: conversation ?? 'talk-$id',
          ),
        );
    final one = row('a1');
    final other = row('b1');

    TextEditingValue held(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.value;
    String? draftOf(AgentSession of) =>
        conversationPromptDrafts[promptDraftKey(of)]?.text;

    /// As the owner types: into the field with the keys, which nothing
    /// gives it anew.
    Future<void> type(WidgetTester tester, String text) async {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
      );
      await tester.pump();
    }

    /// Past the half a second Flutter keeps what was typed for before it
    /// is a step to take back.
    Future<void> settle(WidgetTester tester) =>
        tester.pump(const Duration(milliseconds: 600));

    Future<void> undo(WidgetTester tester, {bool again = false}) async {
      const meta = LogicalKeyboardKey.metaLeft;
      const shift = LogicalKeyboardKey.shiftLeft;
      await tester.sendKeyDownEvent(meta, platform: 'macos');
      if (again) await tester.sendKeyDownEvent(shift, platform: 'macos');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'macos');
      if (again) await tester.sendKeyUpEvent(shift, platform: 'macos');
      await tester.sendKeyUpEvent(meta, platform: 'macos');
      await tester.pump();
    }

    for (final (moment, wait) in [
      ('a while after', true),
      ('at once after', false),
    ]) {
      testWidgets("brings back no words of the session before, shown $moment "
          'they were typed', (tester) async {
        conversationPromptDrafts.put(
          promptDraftKey(other),
          PromptDraft.atEnd('its own'),
        );
        await pump(tester, shown: one);
        keys.requestFocus();
        await tester.pump();
        await type(tester, 'for the first');
        await settle(tester);
        await type(tester, 'for the first alone');
        if (wait) await settle(tester);

        await pump(tester, shown: other);
        expect(held(tester).text, 'its own');
        expect(keys.hasPrimaryFocus, isTrue);
        for (final again in [false, true, false]) {
          await undo(tester, again: again);
          expect(held(tester).text, 'its own', reason: 'at once');
        }
        await settle(tester);
        for (final again in [false, true, false, false]) {
          await undo(tester, again: again);
          expect(held(tester).text, 'its own', reason: 'once settled');
          expect(draftOf(other), 'its own');
        }

        // Its own steps are its own, down to what it opened with.
        await type(tester, 'its own, longer');
        await settle(tester);
        await undo(tester);
        expect(held(tester).text, 'its own');
        await undo(tester);
        expect(held(tester).text, 'its own');
        await undo(tester, again: true);
        expect(held(tester).text, 'its own, longer');
        expect(draftOf(other), 'its own, longer');
        expect(draftOf(one), 'for the first alone');
      }, variant: macOS);
    }

    testWidgets('empties a field the session opened empty, and no more', (
      tester,
    ) async {
      await pump(tester, shown: one);
      keys.requestFocus();
      await tester.pump();
      await type(tester, 'for the first');
      await pump(tester, shown: other);
      expect(held(tester).text, isEmpty);
      await settle(tester);
      await type(tester, 'hello');
      await settle(tester);
      await undo(tester);
      expect(held(tester).text, isEmpty);
      await undo(tester);
      expect(held(tester).text, isEmpty);
      await undo(tester, again: true);
      expect(held(tester).text, 'hello');
    }, variant: macOS);

    // A guard: so it was before.
    testWidgets('takes back what was typed last in the session, at once too, '
        'and its conversation named anew changes nothing', (tester) async {
      await pump(tester, shown: one);
      keys.requestFocus();
      await tester.pump();
      await settle(tester);
      await type(tester, 'run');
      await settle(tester);
      await type(tester, 'run the tests');
      await undo(tester);
      expect(held(tester).text, 'run', reason: 'typed this moment');
      await undo(tester);
      expect(held(tester).text, isEmpty);
      await undo(tester, again: true);
      expect(held(tester).text, 'run');
      await type(tester, 'run them');
      await settle(tester);

      tester.widget<TextField>(field).controller!.selection =
          const TextSelection(baseOffset: 0, extentOffset: 3);
      await tester.pump();
      final named = row('a1', conversation: 'talk-new');
      await pump(tester, shown: named);
      expect(held(tester).text, 'run them');
      expect(
        held(tester).selection,
        const TextSelection(baseOffset: 0, extentOffset: 3),
      );
      expect(keys.hasPrimaryFocus, isTrue);
      await undo(tester);
      expect(held(tester).text, 'run');
      expect(draftOf(named), 'run');
      await undo(tester, again: true);
      expect(held(tester).text, 'run them');

      // The same conversation in another process: one history still, and
      // the menu bar's items take it as the keys do.
      await pump(tester, shown: row('c1', conversation: 'talk-new'));
      expect(held(tester).text, 'run them');
      expect(editFromMenu('undo'), isTrue);
      await tester.pump();
      expect(held(tester).text, 'run');
      expect(editFromMenu('redo'), isTrue);
      await tester.pump();
      expect(held(tester).text, 'run them');
    }, variant: macOS);

    // The field is moved under another session's history, not built anew:
    // its menu open over it and what it types go on.
    testWidgets('the field goes on as it stood under another session', (
      tester,
    ) async {
      await pump(tester, shown: one);
      keys.requestFocus();
      await tester.pump();
      await type(tester, 'for the first');
      final state = tester.state(find.byType(EditableText));
      await tester.tap(field, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await pump(tester, shown: other);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.state(find.byType(EditableText)), same(state));
      expect(keys.hasPrimaryFocus, isTrue);
      await type(tester, 'for the other');
      expect(held(tester).text, 'for the other');
      expect(draftOf(other), 'for the other');
      expect(draftOf(one), 'for the first');
    }, variant: macOS);

    // A quote may come before the field ever had the keys, and with no
    // cursor Command-Z did not know what it held.
    for (final written in ['', 'смотри']) {
      testWidgets('takes a quote back to «$written»', (tester) async {
        if (written.isNotEmpty) {
          conversationPromptDrafts.put(
            promptDraftKey(one),
            PromptDraft.atEnd(written),
          );
        }
        await pump(tester, shown: one);
        expect(keys.hasFocus, isFalse);
        await settle(tester);
        chosenWays.quoteFor(one.id)!.take!('> раз');
        await tester.pump();
        expect(held(tester).text, isNot(written));
        await settle(tester);
        await undo(tester);
        expect(held(tester).text, written);
      }, variant: macOS);
    }
  });

  // The owner's task 646.
  group('a quote of the page', () {
    TextEditingValue held(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.value;

    testWidgets('goes after what is written, the cursor under it', (
      tester,
    ) async {
      await pump(tester);
      await tester.enterText(field, 'смотри');
      tester.widget<TextField>(field).controller!.selection =
          const TextSelection.collapsed(offset: 2);
      keys.unfocus();
      await tester.pump();
      chosenWays.quoteFor('p1')!.take!('> раз');
      chosenWays.quoteFor('p1')!.take!('> два');
      await tester.pump();
      const text = 'смотри\n\n> раз\n\n> два\n\n';
      expect(held(tester).text, text);
      expect(
        held(tester).selection,
        const TextSelection.collapsed(offset: text.length),
      );
      expect(keys.hasPrimaryFocus, isTrue);
      expect(conversationPromptDrafts[promptDraftKey(session)]?.text, text);
    });

    testWidgets('is not taken into a command', (tester) async {
      await pump(tester);
      for (final (text, takes) in [
        ('! ls', false),
        ('/compact', false),
        ('ls', true),
        ('', true),
      ]) {
        await tester.enterText(field, text);
        await tester.pump();
        expect(
          chosenWays.quoteFor('p1')!.take,
          takes ? isNotNull : isNull,
          reason: text,
        );
      }
    });

    testWidgets('goes into a field hidden under a card, the keys left with '
        'the card', (tester) async {
      await pump(tester, holds: true);
      chosenWays.quoteFor('p1')!.take!('> раз');
      await tester.pump();
      expect(keys.hasFocus, isFalse);
      await pump(tester);
      expect(held(tester).text, '> раз\n\n');
    });

    testWidgets('goes to the session shown, to none with no field', (
      tester,
    ) async {
      final other = AgentSession.fromJson(
        agentSessionJson(id: 'p2', vendor: 'claude', conversationId: 'def'),
      );
      await pump(tester);
      await pump(tester, shown: other);
      expect(chosenWays.quoteFor('p1'), isNull);
      chosenWays.quoteFor('p2')!.take!('> раз');
      await tester.pump();
      expect(held(tester).text, '> раз\n\n');
      await tester.pumpWidget(const SizedBox());
      expect(chosenWays.quoteFor('p2'), isNull);
    });
  });
}
