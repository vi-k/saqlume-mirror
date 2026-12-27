import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/console/history_slot.dart';
import 'package:saqlume/console/picker_card.dart' show PickerRow;
import 'package:saqlume/console/session_end_card.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/shared/dialogs/session_held_lines.dart'
    show SessionHeld;
import 'package:saqlume/tracker/tracker_holding.dart';
import 'package:saqlume/window/history_drawer.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/snapshot_fixtures.dart';

/// «End the session?» at the foot of the Conversation of a session that has
/// finished (task 583): its two answers, and the keys between it and
/// History's own prompt under it. What the answers do is of
/// `window_tracker_sessions_test.dart`.
void main() {
  final session = AgentSession.fromJson({
    ...agentSessionJson(state: 'idleInferred'),
    'conversation': {'key': 'claude:abc', 'length': 1},
  });
  final entries = [
    ConversationEntry(
      kind: ConversationEntryKind.answer,
      text: 'ответ',
      at: DateTime.utc(2026, 11, 12, 10),
    ),
  ];
  final card = find.byKey(const ValueKey('session-end-card'));
  final yes = find.byKey(const ValueKey('session-end-yes'));
  final keep = find.byKey(const ValueKey('session-end-keep'));

  late List<(String, ActBy?)> answered;
  setUp(() => answered = []);

  SessionEndAsk ask({
    bool drafted = false,
    bool listed = false,
    bool busy = false,
    String? problem,
    SessionHeld? held,
  }) => SessionEndAsk(
    number: 577,
    held: held,
    drafted: drafted,
    listed: listed,
    busy: busy,
    problem: problem,
    onEnd: (by) => answered.add(('end', by)),
    onKeep: (by) => answered.add(('keep', by)),
  );

  Future<ValueNotifier<SessionEndAsk?>> show(
    WidgetTester tester,
    SessionEndAsk? first, {
    Size size = const Size(800, 600),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final asked = ValueNotifier(first);
    addTearDown(asked.dispose);
    final links = ConsoleLinks(
      opener: _Opener(),
      home: '/tmp',
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: ValueListenableBuilder(
            valueListenable: asked,
            builder: (context, ending, _) => HistoryDrawer(
              session: session,
              ending: ending,
              place: const HistoryDrawerPlace(full: true),
              onPlace: (_) {},
              read: (_) async => entries,
              links: links,
              child: const HistoryUnder(child: SizedBox.expand()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return asked;
  }

  TextField field(WidgetTester tester) => tester.widget<TextField>(
    find.descendant(
      of: find.byType(ConversationPrompt),
      matching: find.byType(TextField),
    ),
  );
  bool promptHasKeys(WidgetTester tester) => field(tester).focusNode!.hasFocus;

  /// The answer the pointer sign stands at, by the keys.
  String? chosen(WidgetTester tester) {
    for (final (name, answer) in [('end', yes), ('keep', keep)]) {
      if (tester.widget<PickerRow>(answer).pointer) return name;
    }
    return null;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  testWidgets('says what it finished and asks, the prompt under it with the '
      'keys: Return there ends nothing', (tester) async {
    await show(tester, ask());
    expect(card, findsOneWidget);
    expect(find.text('Закончила #577'), findsOneWidget);
    expect(find.text('Завершить сессию?'), findsOneWidget);
    expect(promptHasKeys(tester), isTrue);
    expect(chosen(tester), isNull);

    await press(tester, LogicalKeyboardKey.enter);
    expect(answered, isEmpty);
    expect(
      tester.getBottomLeft(card).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(ConversationPrompt)).dy),
    );
  });

  testWidgets('a click answers at once', (tester) async {
    await show(tester, ask());
    await tester.tap(find.text('Завершить'));
    await tester.tap(find.text('Оставить'));
    expect(answered, [('end', null), ('keep', null)]);
    await tester.pump();
    expect(promptHasKeys(tester), isTrue, reason: 'a click takes no keys');
  });

  testWidgets('↑ in the empty prompt goes to «Keep», ↑ and ↓ walk, Return '
      'answers', (tester) async {
    await show(tester, ask());
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(promptHasKeys(tester), isFalse);
    expect(chosen(tester), 'keep');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(chosen(tester), 'end');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(chosen(tester), 'end');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(chosen(tester), 'keep');
    await press(tester, LogicalKeyboardKey.enter);
    expect(answered, [('keep', ActBy.key)]);
  });

  for (final (name, key) in [
    ('Escape', LogicalKeyboardKey.escape),
    ('↓ past the last answer', LogicalKeyboardKey.arrowDown),
  ]) {
    testWidgets('$name goes back to the prompt', (tester) async {
      await show(tester, ask());
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, key);
      await tester.pump();
      expect(promptHasKeys(tester), isTrue);
      expect(chosen(tester), isNull);
      expect(answered, isEmpty);
    });
  }

  testWidgets('a letter goes back to the prompt and is typed there', (
    tester,
  ) async {
    await show(tester, ask());
    addTearDown(
      () => conversationPromptDrafts.put(promptDraftKey(session), null),
    );
    await press(tester, LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF, character: 'а');
    await tester.pump();
    await tester.pump();
    expect(promptHasKeys(tester), isTrue);
    expect(field(tester).controller!.text, 'а');
    expect(answered, isEmpty);

    // With words in it, ↑ is the prompt's.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(promptHasKeys(tester), isTrue);
  });

  testWidgets('with words left in the prompt it is not ended, and is kept', (
    tester,
  ) async {
    await show(tester, ask(drafted: true));
    double strength(String text) => tester
        .widgetList<Opacity>(
          find.ancestor(of: find.text(text), matching: find.byType(Opacity)),
        )
        .fold(1, (all, one) => all * one.opacity);
    expect(strength('Завершить'), lessThan(1));
    // The reason is to be read: the dark theme all but hid it dimmed.
    expect(strength('В поле осталось сообщение: отправь или сотри его.'), 1);
    await tester.tap(find.text('Завершить'));
    expect(answered, isEmpty);
    await tester.tap(find.text('Оставить'));
    expect(answered, [('keep', null)]);
  });

  // A lead the owner ends from the epic's menu holds it open (task 530).
  testWidgets("with codex's list or words that read as one it is not ended, "
      'and says both', (tester) async {
    await show(tester, ask(listed: true));
    expect(
      find.text(
        'В консоли Codex открыт список или осталось сообщение: закрой '
        'список, а сообщение отправь или сотри.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('В поле осталось'), findsNothing);
    await tester.tap(yes);
    expect(answered, isEmpty);
    await tester.tap(keep);
    expect(answered, [('keep', null)]);
  });

  testWidgets('says what the session lets go of, as that changes', (
    tester,
  ) async {
    final holding = ValueNotifier<List<TrackerHeldItem>>([
      (
        project: '/p',
        kind: TrackerHeldKind.epic,
        number: 107,
        title: 'Icons',
        stage: null,
      ),
    ]);
    addTearDown(holding.dispose);
    await show(tester, ask(held: SessionHeld(holding, () => holding.value)));
    expect(find.textContaining('107'), findsOneWidget);
    holding.value = const [];
    await tester.pump();
    expect(find.textContaining('107'), findsNothing);
  });

  testWidgets('answered, it takes neither till it is carried out', (
    tester,
  ) async {
    await show(tester, ask(busy: true));
    await tester.tap(find.text('Завершить'));
    await tester.tap(find.text('Оставить'));
    expect(answered, isEmpty);
  });

  testWidgets('gone with the keys, it gives them back to the prompt', (
    tester,
  ) async {
    final asked = await show(tester, ask());
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(promptHasKeys(tester), isFalse);
    asked.value = null;
    await tester.pump();
    await tester.pump();
    expect(card, findsNothing);
    expect(promptHasKeys(tester), isTrue);
  });

  // The review of task 583, finding 1: Return deleted the session with the
  // pointer resting on «Keep» and that one marked.
  testWidgets('with the keys on it their answer is marked and taken, '
      'wherever the pointer rests', (tester) async {
    await show(tester, ask());
    bool marked(Finder row) => tester.widget<PickerRow>(row).pointer;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(keep));
    await tester.pump();
    expect((marked(yes), marked(keep)), (false, true));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect((marked(yes), marked(keep)), (true, false));

    await mouse.moveTo(tester.getCenter(yes));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect((marked(yes), marked(keep)), (false, true));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(answered, [('keep', ActBy.key)]);
  });

  // The review of task 583, finding 4.
  testWidgets('in a low window the answer the keys come to is in sight', (
    tester,
  ) async {
    await show(tester, ask(), size: const Size(400, 220));
    final area = tester.getRect(
      find.ancestor(of: card, matching: find.byType(SingleChildScrollView)),
    );
    bool inSight(String label) {
      final at = tester.getRect(find.text(label));
      return at.top >= area.top && at.bottom <= area.bottom;
    }

    expect(inSight('Оставить'), isFalse, reason: 'too low for both');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump();
    expect(inSight('Оставить'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump();
    expect(inSight('Завершить'), isTrue);
  });

  testWidgets('in a low window it scrolls and leaves the page a place', (
    tester,
  ) async {
    await show(
      tester,
      ask(problem: 'Helper не сохранил выбора: no'),
      size: const Size(400, 220),
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Оставить'));
    await tester.pump();
    await tester.tap(find.text('Оставить'));
    expect(answered, [('keep', null)]);
  });
}

final class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}
