import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/prompt_drafts.dart';
import 'package:saqlume/console/prompt_rule.dart';
import 'package:saqlume/core/model/agent_session.dart';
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
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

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

  // After `/new` in codex the row shows no conversation, then the new one:
  // what is written goes with it, as after Claude Code's `/clear` (task
  // 308). A guard: the field did so before, the row's words change.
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
  });
}
