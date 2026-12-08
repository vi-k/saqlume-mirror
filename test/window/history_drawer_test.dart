import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/chosen_ways.dart' show chosenWays;
import 'package:saqlume/console/console_keys.dart' show FindInHistoryIntent;
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/console/conversation_view.dart'
    show ConversationShow, conversationPage, historyStepWords, historyTaskWords;
import 'package:saqlume/console/drawer_colour.dart'
    show historyPaint, tasksPaint;
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/history_slot.dart';
import 'package:saqlume/console/picker_card.dart';
import 'package:saqlume/console/prompt_drafts.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/core/model/pending_picker.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_find_bar.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/window/history_drawer.dart';
import 'package:saqlume/window/history_intro_dialog.dart';
import 'package:saqlume/window/window_layout.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/snapshot_fixtures.dart';

/// History on its tab over the agent: «беседу сделать отдельной вкладкой
/// наравне с Консолью» (the owner's task 74, 2026-12-03). A drawer under
/// the console as well till «убери Беседу из Консоли» (2026-12-04).
void main() {
  final links = ConsoleLinks(
    opener: _Opener(),
    home: '/tmp',
    hostNames: const {},
    note: (_) {},
    beep: () {},
  );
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
  const console = Key('the-console');
  final drawer = find.byKey(const Key('history-drawer'));
  final filters = find.byKey(const Key('history-filters'));
  // The centre's tabs over it, as the stand lays them.
  final consoleTab = find.byKey(const Key('stand-console-tab'));
  final historyTab = find.byKey(const Key('stand-history-tab'));

  /// History round a console, as [place] says, the filters under it as on
  /// the terminal's strip and the centre's tabs beside them; what the owner
  /// does to it, and a press on a tab, goes back in.
  Future<List<HistoryDrawerPlace>> show(
    WidgetTester tester, {
    HistoryDrawerPlace place = const HistoryDrawerPlace(),
    AgentSession? row,
    bool noRow = false,
    bool? keepsOnDisk,
    List<bool>? kept,
    DateTime Function()? now,
    Future<bool> Function(PendingPicker picker, List<String> answers)?
    onAnswerPicker,
    FocusNode? consoleKeys,
    VoidCallback? onPromptChose,
    PromptDrafts? promptDrafts,
    List<ConversationEntry>? page,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 600 + DrawerLine.thickness)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final told = <HistoryDrawerPlace>[];
    var current = place;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          // As the console round its frame hears it ([ConsoleView]).
          child: NotificationListener<ConversationPromptChose>(
            onNotification: (_) {
              onPromptChose?.call();
              return true;
            },
            child: StatefulBuilder(
              builder: (context, setState) {
                void place(HistoryDrawerPlace next) {
                  told.add(next);
                  setState(() => current = next);
                }

                return HistoryDrawer(
                  session: noRow ? null : (row ?? session),
                  place: current,
                  onPlace: place,
                  read: (_) async => page ?? entries,
                  links: links,
                  keepsOnDisk: keepsOnDisk,
                  onKeep: kept?.add,
                  now: now,
                  onAnswerPicker: onAnswerPicker,
                  promptDrafts: promptDrafts,
                  // Over the console, the filters on the header's ground
                  // in a row of their own, as History's header has them.
                  child: Builder(
                    builder: (context) => Column(
                      children: [
                        Expanded(
                          child: HistoryUnder(
                            child: consoleKeys == null
                                ? const SizedBox.expand(key: console)
                                : Focus(
                                    focusNode: consoleKeys,
                                    child: const SizedBox.expand(key: console),
                                  ),
                          ),
                        ),
                        Row(
                          children: [
                            ?HistorySlot.maybeOf(
                              context,
                            )?.filters(ground: panelGround(Brightness.light)),
                            const Spacer(),
                            for (final (key, full) in [
                              ('stand-console-tab', false),
                              ('stand-history-tab', true),
                            ])
                              GestureDetector(
                                key: Key(key),
                                behavior: HitTestBehavior.opaque,
                                onTap: () =>
                                    place(current.copyWith(full: full)),
                                child: const SizedBox(width: 40, height: 12),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return told;
  }

  // «нужна быстрая загрузка беседы, хотя бы последних строк, чтобы сразу
  // показать на экране при возобновлении сессии» (the owner, 2026-11-27):
  // a sleeping job's console stands on its row with no process, and History
  // stood empty over it till Claude Code had woken the job.
  testWidgets('over a sleeping job, History shows the conversation its row '
      'carries before any process wakes it', (tester) async {
    final unloaded = UnloadedSession.fromJson(
      unloadedSessionJson(conversation: {'key': 'claude:abc', 'length': 1}),
    );
    await show(
      tester,
      place: const HistoryDrawerPlace(full: true),
      row: unloaded.asRow,
    );
    await tester.pump();
    expect(
      tester.widget<MdGridView>(find.byType(MdGridView)).text,
      contains('ответ'),
    );
  });

  // «у сводки цвет нижней черты сделай, как сейчас линия фильтров» (the
  // owner, 2026-11-28); History's line's before, from «разделитель между
  // сводкой и беседой цвета беседы» (2026-11-27), and the tasks' before
  // that. On the header's ground, where the filters stand on it from
  // «вкладки Фильтров перенеси в шапку отдельной строкой» (the owner's
  // task 74, 2026-12-04): the filter chosen and the rule one colour.
  testWidgets('the rule between the summary and the page is as quiet as '
      'the filters\' line, the chosen filter\'s on the header', (tester) async {
    await show(tester, place: const HistoryDrawerPlace(full: true));
    final slot = tester.widget<HistorySlot>(find.byType(HistorySlot));
    final colours = drawerLineColours(Brightness.light, historyPaint);
    expect(
      slot.rule,
      DrawerChoice.lineOf(colours, panelGround(Brightness.light)),
    );
    expect(slot.rule, isNot(colours.line));
    // The filter chosen, «Всё», on the header's ground, the rule's colour.
    expect(
      tester
          .widget<Container>(
            find.descendant(
              of: find.byKey(const Key('history-filter-all')),
              matching: find.byType(Container),
            ),
          )
          .color,
      slot.rule,
    );
  });

  // «при нажатии на ответы переместить на первый ответ» (the owner,
  // 2026-11-28): the summary's «ответов: N» asks for them, and a filter
  // without answers gives way to «Всё», where they are.
  testWidgets('asked for the answers from the summary, a page without '
      'them turns to «Всё»', (tester) async {
    for (final filter in HistoryFilter.values) {
      final told = await show(
        tester,
        place: HistoryDrawerPlace(full: true, filter: filter),
      );
      final slot = tester.widget<HistorySlot>(find.byType(HistorySlot));
      slot.show!(ConversationShow.answers);
      await tester.pump();
      expect(
        told.map((place) => place.filter),
        filter.shows(ConversationEntryKind.answer)
            ? isEmpty
            : [HistoryFilter.all],
        reason: '$filter',
      );
    }
  });

  // «на Консоль переключает только сам пользователь, автоматических
  // переключений не надо» (the owner's task 74, 2026-12-03): a way pressed,
  // keys typed, a question the session asks in its console and the end of
  // its step took History down from over the whole agent, and brought it
  // back, since «при нажатии на подсказку автоматически сворачивать беседу»
  // (2026-11-27) till then.
  group('the Conversation shown stays shown', () {
    final asked = DateTime.utc(2026, 12, 3, 10);
    const over = HistoryDrawerPlace(full: true);

    AgentSession at(String state, {DateTime? asking}) => AgentSession.fromJson({
      ...agentSessionJson(
        state: state,
        stateSince: asked.toIso8601String(),
        askingSince: asking?.toIso8601String(),
      ),
      'conversation': {'key': 'claude:abc', 'length': 1},
    });

    testWidgets('a way pressed moves nothing', (tester) async {
      final told = await show(tester, place: over, now: () => asked);
      expect(chosenWays.press(session.id, 'да', send: true), isTrue);
      await tester.pump();
      await tester.pump();
      expect(told, isEmpty);
      expect(tester.widget<HistorySlot>(find.byType(HistorySlot)).full, isTrue);
    });

    testWidgets('a question in the console moves nothing, nor the step '
        'over', (tester) async {
      final asking = await show(
        tester,
        place: over,
        row: at('waitingPermission', asking: asked),
        now: () => asked,
      );
      await tester.pump();
      expect(asking, isEmpty);
      final answered = await show(
        tester,
        place: over,
        row: at('waitingInput'),
        now: () => asked,
      );
      await tester.pump();
      expect(answered, isEmpty);
    });
  });

  // «беседе нужно собственное поле для ввода промпта прям из Беседы.
  // подсказки вносят текст в это поле» (the owner's task 74, 2026-12-03).
  group('its own prompt over the whole agent', () {
    // The console's tab shown, and History's.
    const under = HistoryDrawerPlace();
    const over = HistoryDrawerPlace(full: true);
    final field = find.byKey(const ValueKey('conversation-prompt-field'));
    String written(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.text;
    bool keyed(WidgetTester tester) =>
        tester.widget<TextField>(field).focusNode!.hasFocus;
    late FocusNode keys;
    late List<String> sent;
    late List<void Function()> drops;
    final words = lookupAppLocalizations(const Locale('ru'));
    final refused = find.text(words.conversationPromptRefused);

    bool send(String text, {required void Function() onDropped}) {
      sent.add(text);
      drops.add(onDropped);
      return true;
    }

    setUp(() {
      keys = FocusNode(debugLabel: 'the-console');
      sent = [];
      drops = [];
      chosenWays.offerPrompt(session.id, send);
    });
    tearDown(() {
      chosenWays.withdrawPrompt(session.id, send);
      conversationPromptDrafts.clear();
      keys.dispose();
    });

    testWidgets('its tab shown, it stands at the foot with the keys, the '
        "console's shown, the keys go back", (tester) async {
      await show(tester, place: under, consoleKeys: keys);
      keys.requestFocus();
      await tester.pump();
      expect(field, findsNothing);

      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      expect(field, findsOneWidget);
      expect(keyed(tester), isTrue);
      final prompt = tester.getRect(
        find.byKey(const ValueKey('conversation-prompt')),
      );
      expect(
        prompt.bottom,
        tester.getRect(find.byKey(const Key('the-console'))).bottom,
        reason: "its foot, on the terminal's strip",
      );
      expect(
        prompt.top,
        greaterThanOrEqualTo(tester.getRect(drawer).bottom),
        reason: 'under the page',
      );

      await show(tester, place: under, consoleKeys: keys);
      await tester.pump();
      expect(field, findsNothing);
      expect(keys.hasFocus, isTrue);
    });

    testWidgets('Enter sends what is written to the console, Shift-Enter '
        'starts a new line, and with no console it stays', (tester) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(written(tester), 'почини\n');
      await tester.enterText(field, 'почини\nтесты  ');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(sent, ['почини\nтесты']);
      expect(written(tester), isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sent, hasLength(1), reason: 'nothing written, nothing sent');
      chosenWays.withdrawPrompt(session.id, send);
      await tester.enterText(field, 'влей');
      await tester.pump();
      expect(refused, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(written(tester), 'влей');
      expect(refused, findsOneWidget, reason: 'said where it was pressed');
      await tester.enterText(field, 'влей ветку');
      await tester.pump();
      expect(refused, findsNothing, reason: 'written again');
    });

    // «большой промпт в Беседе не скроллится на новых строках: курсор
    // уходит вниз, его не видно» (the owner's task 128, 2026-12-05).
    group('past its eight lines, it shows the line of the cursor', () {
      ScrollPosition scroll(WidgetTester tester) => tester
          .state<ScrollableState>(
            find.descendant(of: field, matching: find.byType(Scrollable)),
          )
          .position;
      final eight = List.generate(8, (i) => 'строка ${i + 1}').join('\n');

      testWidgets('Shift-Enter at its foot', (tester) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, eight);
        await tester.pumpAndSettle();
        expect(scroll(tester).maxScrollExtent, 0, reason: 'eight fit');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(written(tester), '$eight\n\n');
        final position = scroll(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, position.maxScrollExtent);
      });

      testWidgets('a way pressed into it', (tester) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, eight);
        await tester.pumpAndSettle();
        chosenWays.press(session.id, 'собери', send: false);
        await tester.pumpAndSettle();
        expect(written(tester), '$eight\nсобери');
        final position = scroll(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, position.maxScrollExtent);
      });

      // The review of task 128, round 3: a put in the frame's post-frame
      // callbacks, a showing asked before it and not done yet.
      testWidgets('a long way put in the callbacks after a frame, a short '
          'one before it', (tester) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => chosenWays.press(session.id, eight, send: false),
        );
        chosenWays.press(session.id, 'собери', send: false);
        await tester.pumpAndSettle();
        expect(written(tester), 'собери\n$eight');
        final position = scroll(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, position.maxScrollExtent);
      });

      // The review of task 128, finding 2.
      testWidgets('a prompt the console never pastes, come back', (
        tester,
      ) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, '$eight\nи ещё\nи ещё');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(written(tester), isEmpty);
        drops.single();
        await tester.pumpAndSettle();
        expect(written(tester), '$eight\nи ещё\nи ещё');
        final position = scroll(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, position.maxScrollExtent);
      });

      // The review of task 128, finding 1: the field keeps its keys as the
      // draft comes in, and no focus coming shows the cursor.
      testWidgets("another session's draft shown", (tester) async {
        conversationPromptDrafts.put(
          'other',
          PromptDraft.atEnd('$eight\nи ещё'),
        );
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        expect(keyed(tester), isTrue);
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          row: AgentSession.fromJson({
            ...agentSessionJson(id: 'other', state: 'idleInferred'),
            'conversation': {'key': 'claude:def', 'length': 1},
          }),
        );
        await tester.pumpAndSettle();
        expect(written(tester), '$eight\nи ещё');
        final position = scroll(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, position.maxScrollExtent);
      });

      // The review of task 128, round 2: shown while the build goes on,
      // the field must not ask the overlay over it to build again.
      testWidgets("another session's draft shown, the keys the console's", (
        tester,
      ) async {
        conversationPromptDrafts.put(
          'other',
          PromptDraft.atEnd('$eight\nи ещё'),
        );
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        keys.requestFocus();
        await tester.pump();
        expect(keyed(tester), isFalse);
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          row: AgentSession.fromJson({
            ...agentSessionJson(id: 'other', state: 'idleInferred'),
            'conversation': {'key': 'claude:def', 'length': 1},
          }),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(written(tester), '$eight\nи ещё');
        final position = scroll(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, position.maxScrollExtent);
      });

      testWidgets("its conversation named only now, the conversation's "
          "draft, the keys the console's", (tester) async {
        conversationPromptDrafts.put('abc', PromptDraft.atEnd('$eight\nи ещё'));
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        keys.requestFocus();
        await tester.pump();
        expect(keyed(tester), isFalse);
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          row: AgentSession.fromJson({
            ...agentSessionJson(state: 'idleInferred', conversationId: 'abc'),
            'conversation': {'key': 'claude:abc', 'length': 1},
          }),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(written(tester), '$eight\nи ещё');
        final position = scroll(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, position.maxScrollExtent);
      });

      testWidgets("its conversation named only now, the conversation's "
          'draft', (tester) async {
        conversationPromptDrafts.put('abc', PromptDraft.atEnd('$eight\nи ещё'));
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        expect(keyed(tester), isTrue);
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          row: AgentSession.fromJson({
            ...agentSessionJson(state: 'idleInferred', conversationId: 'abc'),
            'conversation': {'key': 'claude:abc', 'length': 1},
          }),
        );
        await tester.pumpAndSettle();
        expect(written(tester), '$eight\nи ещё');
        final position = scroll(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, position.maxScrollExtent);
      });
    });

    // «Отклик на нажатие» in docs/conventions.md: the field empties at
    // once, and what the console never pastes — the agent asking in it,
    // no prompt up within its patience — comes back and says so.
    testWidgets('a prompt the console never pastes comes back into it, '
        'before what is written since, and says it was not sent', (
      tester,
    ) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(written(tester), isEmpty);
      expect(refused, findsNothing);
      await tester.enterText(field, 'и тесты');
      drops.single();
      await tester.pump();
      expect(written(tester), 'почини\nи тесты');
      expect(refused, findsOneWidget);
    });

    // «можем мы убрать фокус с беседы, но при этом оставить возможность
    // выделять и копировать текст в беседе и сводке через Cmd+C?» (the
    // owner, 2026-11-27): one choice at a time, Command-C copying it.
    testWidgets('words chosen in it tell the console round it once, and a '
        'choice on its page lets them go', (tester) async {
      var told = 0;
      await show(
        tester,
        place: over,
        consoleKeys: keys,
        onPromptChose: () => told++,
      );
      await tester.pump();
      await tester.enterText(field, 'почини тесты');
      await tester.pump();
      expect(told, 0);
      final text = tester.widget<TextField>(field).controller!;
      text.selection = const TextSelection(baseOffset: 0, extentOffset: 6);
      expect(told, 1);
      text.selection = const TextSelection(baseOffset: 0, extentOffset: 7);
      expect(told, 1, reason: 'as it chose, not as the choice grew');

      // Over the whole page, its one answer in it.
      final page = tester.getRect(find.byType(MdGridView));
      final mouse = await tester.startGesture(
        page.topLeft + const Offset(RenderMdGrid.inset, 1),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(page.bottomRight - const Offset(2, 2));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();
      final slot = tester.widget<HistorySlot>(find.byType(HistorySlot));
      expect(slot.chosen!.isChosen, isTrue, reason: 'the page chose');
      expect(text.selection.isCollapsed, isTrue, reason: "the field's went");
      expect(text.selection.extentOffset, 7);
    });

    testWidgets('a prompt dropped with its tab gone waits in its draft', (
      tester,
    ) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await show(tester, place: under, consoleKeys: keys);
      await tester.pump();
      drops.single();
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      expect(written(tester), 'почини');
    });

    // «при нажатии на подсказку без Cmd должно сразу отправлять промпт»
    // (the owner, 2026-12-04): a way pressed to be sent went into it and
    // waited for Enter till then.
    testWidgets('a way pressed goes into it while its tab shows, a line of '
        'its own, sent with what is written when pressed to be', (
      tester,
    ) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      keys.requestFocus();
      await tester.pump();
      // A Command-click, or a draft: in, not sent.
      chosenWays.press(session.id, 'собери\n', send: false);
      await tester.pump();
      expect(written(tester), 'собери');
      expect(keyed(tester), isTrue, reason: 'the keys with it');
      chosenWays.press(session.id, 'и покажи\n', send: false);
      await tester.pump();
      expect(written(tester), 'собери\nи покажи');
      expect(sent, isEmpty, reason: 'not sent: the owner finishes it');
      // A plain click: sent at once, with what is written before it.
      chosenWays.press(session.id, 'влей', send: true);
      await tester.pump();
      expect(sent, ['собери\nи покажи\nвлей']);
      expect(written(tester), isEmpty);
      expect(keyed(tester), isTrue);
      expect(
        chosenWays.of(session.id),
        containsAll(['собери', 'и покажи', 'влей']),
      );
      // Alone, it goes alone.
      chosenWays.press(session.id, 'проверь', send: true);
      await tester.pump();
      expect(sent, ['собери\nи покажи\nвлей', 'проверь']);

      // The console's tab shown, no page to press one on, and nothing takes
      // it: the strip's ways go to the console straight.
      await show(tester, place: under, consoleKeys: keys);
      await tester.pump();
      expect(chosenWays.takes(session.id), isFalse);
    });

    testWidgets('a press on its page gives the keys back to it', (
      tester,
    ) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      keys.requestFocus();
      await tester.pump();
      expect(keyed(tester), isFalse);
      await tester.tap(drawer);
      await tester.pump();
      expect(keyed(tester), isTrue);
    });

    // «в Беседе почему-то не срабатывает первый Cmd-C, второй
    // срабатывает» (the owner's task 124, 2026-12-05): a press on the page
    // took the keys from the field, and they came back only at the frame
    // the next key brought, Command-C copying nothing till then.
    Future<TestGesture> choose(WidgetTester tester) async {
      final page = tester.getRect(find.byType(MdGridView));
      final mouse = await tester.startGesture(
        page.topLeft + const Offset(RenderMdGrid.inset, 1),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(page.bottomRight - const Offset(2, 2));
      await tester.pump();
      return mouse;
    }

    testWidgets('a choice on its page leaves it the keys all along', (
      tester,
    ) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      expect(keyed(tester), isTrue);
      final mouse = await choose(tester);
      expect(keyed(tester), isTrue, reason: 'the press took none');
      await mouse.up();
      await mouse.removePointer();
      expect(keyed(tester), isTrue);
      final slot = tester.widget<HistorySlot>(find.byType(HistorySlot));
      expect(slot.chosen!.isChosen, isTrue);
    });

    testWidgets('a choice on its page brings the keys back from elsewhere '
        'at the frame it asks for', (tester) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      keys.requestFocus();
      await tester.pump();
      expect(keyed(tester), isFalse);
      final mouse = await choose(tester);
      await mouse.up();
      await mouse.removePointer();
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump();
      expect(keyed(tester), isTrue);
    });

    // The second review of task 124: a press anywhere else lets them go,
    // as a text field's does on the desktop.
    testWidgets('a press beside its page lets the keys go', (tester) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      expect(keyed(tester), isTrue);
      await tester.tap(historyTab, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(keyed(tester), isFalse);
    });

    // The second review of task 124: a tap from accessibility comes to the
    // window's tap regions with no pointer the page could hear.
    testWidgets('a tap on its page from accessibility leaves it the keys', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await show(
        tester,
        place: over,
        consoleKeys: keys,
        page: [
          ConversationEntry(
            kind: ConversationEntryKind.answer,
            text: [for (var i = 0; i < 150; i++) 'строка $i'].join('\n'),
            at: DateTime.utc(2026, 11, 12, 10),
          ),
        ],
      );
      await tester.pump();
      await tester.pump();
      expect(keyed(tester), isTrue);
      // Scrolled up, the page shows its way down: its own button, over it.
      tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(MdGridView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .jumpTo(0);
      await tester.pump();
      await tester.pump();
      final down = find.bySemanticsLabel('Перейти вниз');
      expect(down, findsOneWidget);
      tester.binding.platformDispatcher.onSemanticsActionEvent!(
        ui.SemanticsActionEvent(
          type: ui.SemanticsAction.tap,
          nodeId: tester.semantics.find(down).id,
          viewId: tester.view.viewId,
        ),
      );
      await tester.pumpAndSettle();
      expect(down, findsNothing, reason: 'the button took the tap');
      expect(keyed(tester), isTrue);
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 124: the page in the text fields' group kept the
    // find bar's keys, and Command-C copied what it had chosen.
    testWidgets('a choice on its page takes the keys from its find bar', (
      tester,
    ) async {
      final bar = find.byKey(const ValueKey('markdown-find-field'));
      bool finds() => tester
          .widget<EditableText>(
            find.descendant(of: bar, matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus;
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      Actions.invoke(
        tester.element(find.byKey(console)),
        const FindInHistoryIntent(),
      );
      await tester.pump();
      await tester.pump();
      expect(finds(), isTrue);
      final mouse = await choose(tester);
      await mouse.up();
      await mouse.removePointer();
      await tester.pump();
      expect(finds(), isFalse);
      expect(keyed(tester), isTrue);
    });

    // The review of task 124: the page in a group of the prompt's own left
    // the field's menu outside it, and a press on its items let the keys
    // go before they did anything.
    testWidgets("its own menu's items work, the keys staying with it", (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.hasStrings' => {'value': true},
          'Clipboard.getData' => {'text': ' и '},
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини тесты');
      await tester.pump();
      // Past the words: the caret at their end.
      final mouse = await tester.startGesture(
        tester.getCenter(field),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();
      final press = await tester.startGesture(
        tester.getCenter(find.text('Вставить')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(keyed(tester), isTrue, reason: 'the press on the item took none');
      await press.up();
      await press.removePointer();
      await tester.pumpAndSettle();
      expect(written(tester), 'почини тесты и ');
      expect(keyed(tester), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 124: kept open over the page in the text fields'
    // group, it stood there after the choice.
    testWidgets('its own menu goes at a press on its page, the keys '
        'staying with it', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини тесты');
      await tester.pump();
      final mouse = await tester.startGesture(
        tester.getCenter(field),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();
      expect(find.text('Вставить'), findsOneWidget);
      final choice = await choose(tester);
      await choice.up();
      await choice.removePointer();
      await tester.pumpAndSettle();
      expect(find.text('Вставить'), findsNothing);
      expect(keyed(tester), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // «не показывай промпт во время показа пикера» (the owner, 2026-12-04,
    // in task 75's feed): Claude Code takes no paste while its picker is up,
    // and a prompt sent then came back unsent ten seconds later.
    group('while the picker stands on its page', () {
      final card = find.byKey(const ValueKey('picker-card'));
      final prompt = find.byKey(const ValueKey('conversation-prompt'));
      Future<bool> answer(PendingPicker picker, List<String> answers) async =>
          true;
      AgentSession picking() => AgentSession.fromJson({
        ...agentSessionJson(state: 'waitingInput'),
        'conversation': {'key': 'claude:abc', 'length': 1},
        'picker': {
          'id': 'p1',
          'session_id': session.id,
          'since': '2026-12-04T04:00:00Z',
          'questions': [
            {
              'question': 'Какой цвет?',
              'header': 'Цвет',
              'options': [
                {'label': 'Красный'},
                {'label': 'Зелёный'},
              ],
            },
          ],
        },
      });

      testWidgets('the prompt is not shown and the card has its keys; after '
          'it the prompt is back, with what was written and the keys', (
        tester,
      ) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          onAnswerPicker: answer,
        );
        await tester.pump();
        await tester.enterText(field, 'черновик');
        expect(keyed(tester), isTrue);

        await show(
          tester,
          place: over,
          consoleKeys: keys,
          onAnswerPicker: answer,
          row: picking(),
        );
        await tester.pump();
        expect(card, findsOneWidget);
        expect(prompt, findsNothing);
        expect(PickerCard.holdsKeys(), isTrue, reason: 'the prompt had them');

        // No way is pressed meanwhile: the prompt could neither show it
        // nor send it.
        expect(chosenWays.takes(session.id), isFalse);
        expect(chosenWays.press(session.id, 'подожди', send: true), isFalse);
        await tester.pump();
        expect(sent, isEmpty);
        expect(
          chosenWays.of(session.id),
          isNot(contains('подожди')),
          reason: 'not spent',
        );
        expect(PickerCard.holdsKeys(), isTrue, reason: 'still the card');

        await show(
          tester,
          place: over,
          consoleKeys: keys,
          onAnswerPicker: answer,
        );
        await tester.pump();
        expect(card, findsNothing);
        expect(prompt, findsOneWidget);
        expect(written(tester), 'черновик');
        expect(keyed(tester), isTrue);
        expect(chosenWays.takes(session.id), isTrue);
      });

      testWidgets('its tab shown, the keys go to the card, and a press on '
          'the page gives them back to it', (tester) async {
        await show(
          tester,
          place: under,
          consoleKeys: keys,
          onAnswerPicker: answer,
          row: picking(),
        );
        keys.requestFocus();
        await tester.pump();
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          onAnswerPicker: answer,
          row: picking(),
        );
        await tester.pump();
        expect(card, findsOneWidget);
        expect(prompt, findsNothing);
        expect(PickerCard.holdsKeys(), isTrue);

        keys.requestFocus();
        await tester.pump();
        expect(PickerCard.holdsKeys(), isFalse);
        await tester.tapAt(
          tester.getRect(drawer).topCenter + const Offset(0, 4),
        );
        await tester.pump();
        expect(PickerCard.holdsKeys(), isTrue);
      });

      // The card goes as its answers are refused, the snapshot saying the
      // picker waits till the helper says otherwise: with the prompt
      // hidden still, neither would stand there, and the keys would go
      // nowhere.
      testWidgets('its answers refused, the card is gone and the prompt is '
          'back with the keys', (tester) async {
        Future<bool> refuse(PendingPicker picker, List<String> answers) async =>
            false;
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          onAnswerPicker: refuse,
          row: picking(),
        );
        await tester.pump();
        expect(card, findsOneWidget);
        expect(prompt, findsNothing);
        expect(PickerCard.holdsKeys(), isTrue);
        expect(chosenWays.takes(session.id), isFalse, reason: 'no way taken');

        await tester.tap(find.text('Красный'));
        await tester.pump();
        await tester.pump();
        expect(card, findsNothing);
        expect(prompt, findsOneWidget);
        expect(keyed(tester), isTrue);
        expect(chosenWays.takes(session.id), isTrue);
      });
    });

    testWidgets('what is not sent stays with its session', (tester) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'черновик');
      await show(tester, place: under, consoleKeys: keys);
      await tester.pump();
      await show(
        tester,
        place: over,
        consoleKeys: keys,
        row: AgentSession.fromJson({
          ...agentSessionJson(id: 'other', state: 'idleInferred'),
          'conversation': {'key': 'claude:def', 'length': 1},
        }),
      );
      await tester.pump();
      expect(written(tester), isEmpty, reason: "another session's");
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      expect(written(tester), 'черновик');
    });

    // «промпт в Беседе не сохраняется после рестарта saqlume», «можно
    // не сохранять на каждой правке, а только при выходе? и позицию курсора
    // тоже надо сохранять» (the owner's task 119, 2026-12-05).
    group('over a restart of the window', () {
      late PromptDrafts drafts;
      setUp(() {
        final temporary = Directory.systemTemp.createTempSync('prompt_drafts');
        addTearDown(() => temporary.deleteSync(recursive: true));
        drafts = PromptDrafts('${temporary.path}/prompt-drafts');
      });

      /// The window quits, as `beforeQuit` has it, and starts again: what
      /// it held in memory is gone.
      Future<void> restart(WidgetTester tester, {AgentSession? row}) async {
        conversationPromptDrafts.saveTo(drafts);
        await tester.pumpWidget(const SizedBox());
        conversationPromptDrafts.clear();
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          row: row,
          promptDrafts: PromptDrafts(drafts.directory),
        );
        await tester.pump();
      }

      TextEditingController text(WidgetTester tester) =>
          tester.widget<TextField>(field).controller!;

      testWidgets('what is not sent goes to the disk at the quit, not '
          'before, and comes back; sent, it does not', (tester) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        await tester.enterText(field, 'почини\nвторое');
        await tester.pump();
        expect(drafts.of(session.id), isNull, reason: 'not before the quit');
        await restart(tester);
        expect(written(tester), 'почини\nвторое');

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sent, ['почини\nвторое']);
        await restart(tester);
        expect(written(tester), isEmpty);
        expect(drafts.of(session.id), isNull);
      });

      testWidgets('where the cursor stood comes back, and what was '
          'selected', (tester) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        await tester.enterText(field, 'почини это');
        text(tester).selection = const TextSelection.collapsed(offset: 3);
        await tester.pump();
        await restart(tester);
        expect(written(tester), 'почини это');
        expect(
          text(tester).selection,
          const TextSelection.collapsed(offset: 3),
        );
        expect(keyed(tester), isTrue);

        text(tester).selection = const TextSelection(
          baseOffset: 9,
          extentOffset: 7,
        );
        await tester.pump();
        await restart(tester);
        expect(
          text(tester).selection,
          const TextSelection(baseOffset: 9, extentOffset: 7),
        );
      });

      testWidgets('the cursor comes back as another session is shown and '
          'this one again', (tester) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'почини это');
        text(tester).selection = const TextSelection.collapsed(offset: 2);
        await tester.pump();
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          row: AgentSession.fromJson({
            ...agentSessionJson(id: 'other', state: 'idleInferred'),
            'conversation': {'key': 'claude:def', 'length': 1},
          }),
        );
        await tester.pump();
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        expect(written(tester), 'почини это');
        expect(
          text(tester).selection,
          const TextSelection.collapsed(offset: 2),
        );
      });

      // The review of task 119: an agent in a terminal of the window dies
      // with it, and the conversation resumed has a new process.
      testWidgets('kept by its conversation, it comes back to the same '
          'conversation in a new process, and not to another', (tester) async {
        AgentSession codex(String id, String thread) => AgentSession.fromJson({
          ...agentSessionJson(
            id: id,
            vendor: 'codex',
            state: 'idleInferred',
            conversationId: thread,
          ),
          'conversation': {'key': 'codex:$thread', 'length': 1},
        });

        await show(
          tester,
          place: over,
          consoleKeys: keys,
          row: codex('process-codex-1', 'thread-a'),
          promptDrafts: drafts,
        );
        await tester.pump();
        await tester.enterText(field, 'почини');
        await restart(tester, row: codex('process-codex-2', 'thread-b'));
        expect(written(tester), isEmpty, reason: 'another conversation');
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          row: codex('process-codex-3', 'thread-a'),
          promptDrafts: drafts,
        );
        await tester.pump();
        expect(written(tester), 'почини');
      });

      testWidgets('the same session, its conversation named only now, takes '
          'what is written with it', (tester) async {
        final named = AgentSession.fromJson({
          ...agentSessionJson(state: 'idleInferred', conversationId: 'abc'),
          'conversation': {'key': 'claude:abc', 'length': 1},
        });
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        await tester.enterText(field, 'почини');
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
          row: named,
        );
        await tester.pump();
        expect(written(tester), 'почини');
        conversationPromptDrafts.saveTo(drafts);
        expect(drafts.of('abc')?.text, 'почини');
        expect(drafts.of(session.id), isNull);
      });

      // The review of task 119, finding 1: the first snapshot after a
      // restart may bring the row before its conversation is named.
      testWidgets('an empty field, its conversation named only now, shows '
          "the conversation's draft and keeps it", (tester) async {
        drafts.keep('abc', PromptDraft.atEnd('почини'));
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        expect(written(tester), isEmpty);
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
          row: AgentSession.fromJson({
            ...agentSessionJson(state: 'idleInferred', conversationId: 'abc'),
            'conversation': {'key': 'claude:abc', 'length': 1},
          }),
        );
        await tester.pump();
        expect(written(tester), 'почини');
        conversationPromptDrafts.saveTo(drafts);
        expect(drafts.of('abc')?.text, 'почини');
      });

      testWidgets('a session that turns to another conversation shows that '
          "one's draft, what is written after it", (tester) async {
        AgentSession on(String conversation) => AgentSession.fromJson({
          ...agentSessionJson(
            state: 'idleInferred',
            conversationId: conversation,
          ),
          'conversation': {'key': 'claude:$conversation', 'length': 1},
        });
        drafts.keep('b', PromptDraft.atEnd('старое'));
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
          row: on('fresh'),
        );
        await tester.pump();
        await tester.enterText(field, 'новое');
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
          row: on('b'),
        );
        await tester.pump();
        expect(written(tester), 'старое\nновое');
        conversationPromptDrafts.saveTo(drafts);
        expect(drafts.of('b')?.text, 'старое\nновое');
        expect(drafts.of('fresh'), isNull);
      });

      testWidgets('a prompt the console never types, its tab gone, waits '
          'in its draft and goes to the disk at the quit', (tester) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        await tester.enterText(field, 'почини');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await show(
          tester,
          place: under,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        drops.single();
        conversationPromptDrafts.saveTo(drafts);
        expect(drafts.of(session.id)?.text, 'почини');
      });
    });
  });

  testWidgets('with no session there is no page, nor filters, its tab '
      'shown too', (tester) async {
    await show(
      tester,
      noRow: true,
      place: const HistoryDrawerPlace(full: true),
    );
    expect(drawer, findsNothing);
    expect(filters, findsNothing);
    expect(find.byKey(console), findsOneWidget);
  });

  test('History is kept with the layout', () {
    const drawer = HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks);
    final layout = WindowLayout(chartRows: const []).withHistoryDrawer(drawer);
    expect(WindowLayout.decode(layout.encode())!.historyDrawer, drawer);
    expect(HistoryDrawerPlace.fromJson(null), const HistoryDrawerPlace());
  });

  group('filters', _filters);

  group('the first show says what History is', () {
    // «при первом открытии Истории показывать сообщение о том, что это
    // такое (в том числе о Задаче и Сейчас), и что история сохраняется
    // только в памяти, если не включено сохранение на диск. предложить
    // оставить так или включить сохранение на диск» (`TODO.md`,
    // 2026-11-12).
    final intro = find.byType(HistoryIntroDialog, skipOffstage: false);
    final stay = find.byKey(const Key('history-intro-stay'));
    final change = find.byKey(const Key('history-intro-switch'));
    final noMore = find.byKey(const Key('history-intro-ask-no-more'));
    final asked = DateTime.utc(2026, 11, 12, 18);

    /// The console's tab shown, then History's again.
    Future<void> reopen(WidgetTester tester) async {
      await tester.tap(consoleTab);
      await tester.pump();
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
    }

    testWidgets('kept in memory, it says so and turns keeping on disk on '
        'when asked; it is not said again for a week', (tester) async {
      final kept = <bool>[];
      var now = asked;
      final told = await show(
        tester,
        keepsOnDisk: false,
        kept: kept,
        now: () => now,
      );
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
      expect(drawer, findsOneWidget);
      // The Task and the Now in the console's type, as the page draws them:
      // «Задачу и Сейчас показать шрифтом консоли и зеленым цветом» (the
      // owner, 2026-11-12), then «Задачи и Сейчас без фона» and «у Задач
      // цвет должен быть тусклее» (2026-11-27).
      final family = consoleTextStyle.toTextStyle().fontFamily;
      // «Сейчас» in the steps' own words (2026-11-27).
      final tasks = drawerLineColours(Brightness.light, tasksPaint).words;
      for (final (line, words) in [
        (
          '◆ Цель — над чем сессия работает в целом.',
          historyTaskWords(Brightness.light, tasks),
        ),
        (
          '◇ Шаг — что сессия делает прямо сейчас.',
          historyStepWords(Brightness.light, tasks),
        ),
      ]) {
        final text = tester.widget<Text>(find.text(line));
        expect(text.style?.fontFamily, family);
        expect(text.style?.color, words);
        expect(text.style?.fontWeight, isNot(FontWeight.bold));
        expect(
          find.ancestor(of: find.text(line), matching: find.byType(ColoredBox)),
          findsNothing,
        );
      }
      expect(find.textContaining('хранится в памяти'), findsOneWidget);
      expect(
        find.descendant(of: stay, matching: find.text('Оставить так')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: change, matching: find.text('Сохранять на диск')),
        findsOneWidget,
      );
      await tester.tap(change);
      await tester.pumpAndSettle();
      expect(stay, findsNothing);
      expect(kept, [true]);
      expect(told.last, HistoryDrawerPlace(full: true, askedAt: asked));

      // «через какое-то время переспрашивать» (the owner, 2026-11-12).
      now = asked.add(const Duration(hours: 23));
      await reopen(tester);
      expect(told.last.full, isTrue);
      expect(stay, findsNothing);
      now = asked.add(HistoryDrawerPlace.askAgainAfter);
      await reopen(tester);
      expect(stay, findsOneWidget);
      await tester.tap(stay);
      await tester.pumpAndSettle();
      expect(told.last.askedAt, now);
      expect(kept, [true]);
    });

    testWidgets('«Больше не спрашивать», off at first, ticked, it is not said '
        'again', (tester) async {
      var now = asked;
      final told = await show(tester, keepsOnDisk: false, now: () => now);
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(noMore).value, isFalse);
      expect(
        find.descendant(
          of: noMore,
          matching: find.text('Больше не спрашивать'),
        ),
        findsOneWidget,
      );
      await tester.tap(noMore);
      await tester.pump();
      await tester.tap(stay);
      await tester.pumpAndSettle();
      expect(
        told.last,
        HistoryDrawerPlace(full: true, askedAt: asked, askNoMore: true),
      );
      now = asked.add(const Duration(days: 365));
      await reopen(tester);
      expect(stay, findsNothing);
    });

    testWidgets('kept on disk, it says so and can keep it in memory only', (
      tester,
    ) async {
      final kept = <bool>[];
      final told = await show(
        tester,
        keepsOnDisk: true,
        kept: kept,
        now: () => asked,
      );
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
      expect(find.textContaining('сохраняется на диск'), findsOneWidget);
      expect(
        find.descendant(of: change, matching: find.text('Только в памяти')),
        findsOneWidget,
      );
      await tester.tap(change);
      await tester.pumpAndSettle();
      expect(kept, [false]);
      expect(told.last.askedAt, asked);
    });

    testWidgets('leaving it as it is changes no setting', (tester) async {
      final kept = <bool>[];
      final told = await show(
        tester,
        keepsOnDisk: false,
        kept: kept,
        now: () => asked,
      );
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
      await tester.tap(stay);
      await tester.pumpAndSettle();
      expect(kept, isEmpty);
      expect(told.last.askedAt, asked);
    });

    testWidgets('sent away with Escape, it changes nothing and is asked '
        'again in time', (tester) async {
      final kept = <bool>[];
      final told = await show(
        tester,
        keepsOnDisk: true,
        kept: kept,
        now: () => asked,
      );
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
      expect(change, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(change, findsNothing);
      expect(kept, isEmpty);
      expect(told.last, HistoryDrawerPlace(full: true, askedAt: asked));
    });

    testWidgets('asked a while ago, or with the settings not known yet, it '
        'is not said', (tester) async {
      var told = await show(
        tester,
        keepsOnDisk: false,
        now: () => asked,
        place: HistoryDrawerPlace(
          askedAt: asked.subtract(const Duration(hours: 12)),
        ),
      );
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
      expect(told.single.full, isTrue);
      expect(stay, findsNothing);

      told = await show(
        tester,
        now: () => asked,
        place: const HistoryDrawerPlace(),
      );
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
      expect(stay, findsNothing);
      expect(told.single, const HistoryDrawerPlace(full: true));
    });

    testWidgets('a tab the window starts shown is not «shown»', (tester) async {
      await show(
        tester,
        keepsOnDisk: false,
        now: () => asked,
        place: const HistoryDrawerPlace(full: true),
      );
      await tester.pumpAndSettle();
      expect(stay, findsNothing);
      expect(intro, findsNothing);
    });

    test('when it was asked, and not to ask again, are kept with the '
        'layout', () {
      final said = HistoryDrawerPlace(askedAt: asked, askNoMore: true);
      final layout = WindowLayout(chartRows: const []).withHistoryDrawer(said);
      expect(WindowLayout.decode(layout.encode())!.historyDrawer, said);
      final first = WindowLayout.decode(
        WindowLayout(chartRows: const []).encode(),
      )!.historyDrawer;
      expect(first.askedAt, isNull);
      expect(first.asksAt(asked), isTrue);
      // The first build's flag is not read: whoever answered it is asked
      // the shorter words once more.
      expect(
        HistoryDrawerPlace.fromJson({'introduced': true}).asksAt(asked),
        isTrue,
      );
    });
  });
}

// «добавить в Историю фильтрацию: вся переписка / только сводка сессии /
// только задачи сессии. предложи названия и где разместить переключатель»
// (the owner's TODO.md), then «промпты четвёртым фильтром», «при нажатии
// открывать это место в Истории», «размещение - ок» (the owner,
// 2026-11-16).
void _filters() {
  final links = ConsoleLinks(
    opener: _Opener(),
    home: '/tmp',
    hostNames: const {},
    note: (_) {},
    beep: () {},
  );
  final session = AgentSession.fromJson({
    ...agentSessionJson(state: 'idleInferred'),
    'conversation': {'key': 'claude:filters', 'length': 4},
  });
  ConversationEntry entry(ConversationEntryKind kind, String text, int at) =>
      ConversationEntry(
        kind: kind,
        text: text,
        at: DateTime.utc(2026, 11, 16, 10, at),
      );
  final said = [
    entry(ConversationEntryKind.prompt, 'промпт', 0),
    entry(ConversationEntryKind.task, 'задача', 1),
    entry(ConversationEntryKind.answer, 'ответ', 2),
    entry(ConversationEntryKind.now, 'сейчас', 3),
  ];
  final filters = find.byKey(const Key('history-filters'));

  Future<(List<HistoryDrawerPlace>, List<int?>)> show(
    WidgetTester tester,
    HistoryDrawerPlace place, {
    AgentSession? row,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 600 + DrawerLine.thickness)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final told = <HistoryDrawerPlace>[];
    final places = <int?>[];
    var current = place;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: StatefulBuilder(
            builder: (context, setState) => HistoryDrawer(
              session: row ?? session,
              place: current,
              onPlace: (next) {
                told.add(next);
                setState(() => current = next);
              },
              read: (_) async => said,
              links: links,
              onConversationPlace: places.add,
              // Over the whole agent, the filters under it, in a row of
              // their own as in History's header in the agent's frame.
              child: Builder(
                builder: (context) => Column(
                  children: [
                    Expanded(
                      child: HistoryUnder(
                        child: const SizedBox.expand(
                          key: Key('filters-console'),
                        ),
                      ),
                    ),
                    ?HistorySlot.maybeOf(context)!.filters(
                      ground: consoleTheme(Brightness.light).background,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return (told, places);
  }

  String page(WidgetTester tester) =>
      tester.widget<MdGridView>(find.byType(MdGridView)).text;

  // «вкладки фильтров переверни верх ногами. нади сделай линию» (the
  // owner, 2026-11-26) hung them from a line of their own; «переверни кнопки
  // фильтров, нижнюю линию убери» (2026-11-28) stood them on a line again.
  testWidgets('the filters stand on a line as a handle does, round at the '
      'top, with no line of their own', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(brightness: Brightness.light),
        home: Material(
          child: HistoryDrawer(
            session: session,
            place: const HistoryDrawerPlace(full: true),
            onPlace: (_) {},
            read: (_) async => said,
            links: links,
            child: Builder(
              builder: (context) => Align(
                alignment: Alignment.topLeft,
                child: HistorySlot.maybeOf(context)!
                    .filters(ground: consoleTheme(Brightness.light).background),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final whole = tester.getRect(filters);
    // «Всё» first: «Сводка», first before it from 2026-11-27, is a height
    // of History's since «из фильтров убери кнопку сводки» (the owner,
    // 2026-11-28); nor over the whole agent after them: «кнопку на всю
    // высоту из фильтров убери» (the same day).
    final first = tester.getRect(find.byKey(const Key('history-filter-all')));
    final last = tester.getRect(
      find.byKey(const Key('history-filter-prompts')),
    );
    expect(first.left, whole.left);
    expect(last.right, whole.right);
    expect(whole.height, DrawerLine.handleHeight, reason: "a handle's height");
    final clips = tester.widgetList<ClipRRect>(
      find.descendant(of: filters, matching: find.byType(ClipRRect)),
    );
    expect(clips, isNotEmpty);
    for (final clip in clips) {
      expect(
        clip.borderRadius,
        const BorderRadius.vertical(top: Radius.circular(5)),
        reason: 'round at the top, as the handle',
      );
    }
  });

  testWidgets('its tab shown, the filters stand under it, «Всё» chosen; '
      "the console's shown, there are none", (tester) async {
    await show(tester, const HistoryDrawerPlace());
    expect(filters, findsNothing);

    await show(tester, const HistoryDrawerPlace(full: true));
    expect(filters, findsOneWidget);
    expect(
      find.descendant(of: filters, matching: find.text('Сводка')),
      findsNothing,
    );
    for (final word in ['Всё', 'Цели', 'Промпты']) {
      expect(
        find.descendant(of: filters, matching: find.text(word)),
        findsOneWidget,
      );
    }
    expect(
      tester.widget<Text>(find.byKey(const Key('history-filter-chosen'))).data,
      'Всё',
    );
    // Solid, those not chosen muted: «сейчас вкладки фильтров
    // полупрозрачные и их плохо видно, на фоне текста консоли. сделай
    // непрозрачные, но приглушённым цветом» (the owner, 2026-11-16).
    Color fillOf(String name) => tester
        .widget<Container>(
          find.descendant(
            of: find.byKey(Key('history-filter-$name')),
            matching: find.byType(Container),
          ),
        )
        .color!;
    final chosen = fillOf('all');
    for (final name in ['all', 'tasks', 'prompts']) {
      expect(fillOf(name).a, 1.0, reason: '$name solid');
    }
    final muted = fillOf('tasks');
    expect(muted, isNot(chosen));
    final hsv = HSVColor.fromColor;
    expect(hsv(muted).saturation, lessThan(hsv(chosen).saturation));
  });

  testWidgets('a press on a filter shows its entries alone, from the end', (
    tester,
  ) async {
    final (told, places) = await show(
      tester,
      const HistoryDrawerPlace(full: true),
    );
    expect(page(tester), contains('ответ'));
    // «Задачи»: the tasks and their steps, where «Сводка» was (the owner,
    // 2026-11-27).
    await tester.tap(find.byKey(const Key('history-filter-tasks')));
    await tester.pump();
    await tester.pump();
    expect(told.last.filter, HistoryFilter.tasks);
    expect(told.last.full, isTrue);
    expect(places, [null]);
    expect(page(tester), contains('задача'));
    expect(page(tester), contains('сейчас'));
    expect(page(tester), isNot(contains('ответ')));
    expect(page(tester), isNot(contains('промпт')));
    expect(
      tester.widget<Text>(find.byKey(const Key('history-filter-chosen'))).data,
      'Цели',
    );

    await tester.tap(find.byKey(const Key('history-filter-prompts')));
    await tester.pump();
    await tester.pump();
    expect(told.last.filter, HistoryFilter.prompts);
    expect(page(tester), contains('промпт'));
    expect(page(tester), isNot(contains('задача')));

    // The filter chosen, pressed again, changes nothing.
    told.clear();
    await tester.tap(find.byKey(const Key('history-filter-prompts')));
    await tester.pump();
    expect(told, isEmpty);
  });

  testWidgets('a click on an entry of a filtered page shows it in the whole '
      'conversation, at the top', (tester) async {
    final (told, places) = await show(
      tester,
      const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
    );
    final grid = tester.getRect(find.byType(MdGridView));
    // The step, on the page's last line.
    await tester.tapAt(
      Offset(grid.center.dx, grid.bottom - 2),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.pump();
    expect(told.last.filter, HistoryFilter.all);
    final whole = conversationPage(said, time: (_) => '');
    final start = whole.frames[3].start;
    expect(places, [start]);
    // The step lights up there, as one the map takes the page to: «тоже
    // самое и при нажатии на Задачу и Сейчас в окнах, а не в minimap» (the
    // owner, 2026-11-18).
    expect(tester.widget<MdGridView>(find.byType(MdGridView)).flash, (
      start: start,
      end: whole.text.length,
    ));
    final render = mdGridUnder(tester, find.byType(MdGridView));
    final layout = render.mdLayout!;
    final lines = [for (var i = 0; i < layout.lineCount; i++) layout.line(i)];
    expect(
      render.flashOf(lines.firstWhere((line) => line.text.contains('сейчас'))),
      1,
    );
    expect(
      render.flashOf(lines.firstWhere((line) => line.text.contains('задача'))),
      0,
    );
  });

  /// Command-F in the console: «сделай перехват Cmd-F в консоли -
  /// открывай историю, если она закрыта, в фильтре "Всё" и ищи там» (the
  /// owner, 2026-11-19): History's tab shown.
  group('Command-F in the console', () {
    final bar = find.byType(MdFindBar);
    final field = find.byKey(const ValueKey('markdown-find-field'));
    void ask(WidgetTester tester) => Actions.invoke(
      tester.element(find.byKey(const Key('filters-console'))),
      const FindInHistoryIntent(),
    );
    bool typedIn(WidgetTester tester) => tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus;

    testWidgets("the console's tab shown, History's comes with all the "
        'entries, and its page finds', (tester) async {
      // A conversation not read before: the page opens empty, reads it and
      // only then has a grid to find in.
      final (told, places) = await show(
        tester,
        const HistoryDrawerPlace(filter: HistoryFilter.tasks),
        row: AgentSession.fromJson({
          ...agentSessionJson(state: 'idleInferred'),
          'conversation': {'key': 'claude:find', 'length': 4},
        }),
      );
      expect(bar, findsNothing);
      ask(tester);
      await tester.pump();
      expect(find.byType(MdGridView), findsNothing);
      await tester.pump();
      await tester.pump();
      expect(told.last.full, isTrue);
      expect(told.last.filter, HistoryFilter.all);
      expect(places, [null], reason: 'at the end of the whole conversation');
      expect(bar, findsOneWidget);
      expect(typedIn(tester), isTrue);
      await tester.enterText(field, 'ответ');
      await tester.pump();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('markdown-find-count')))
            .data,
        '1 из 1',
      );
    });

    testWidgets('its tab shown, it finds in the page it shows', (tester) async {
      final (told, _) = await show(
        tester,
        const HistoryDrawerPlace(full: true, filter: HistoryFilter.prompts),
      );
      ask(tester);
      await tester.pump();
      expect(told, isEmpty);
      expect(bar, findsOneWidget);
      expect(typedIn(tester), isTrue);
      expect(page(tester), contains('промпт'));
      expect(page(tester), isNot(contains('ответ')));
    });
  });

  // «нажатие на страницу Беседы возвращает их полю, а не консоли» (the
  // design of the owner's task 74, 2026-12-03); to the console from «при
  // нажатии на беседу возвращай фокус в консоль» (the owner, 2026-11-29)
  // till then.
  testWidgets('a click on the page gives the keys back to its prompt, a '
      'Command-click not', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 600 + DrawerLine.thickness)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final consoleKeys = FocusNode(debugLabel: 'console');
    final elsewhere = FocusNode(debugLabel: 'elsewhere');
    addTearDown(consoleKeys.dispose);
    addTearDown(elsewhere.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Column(
            children: [
              Focus(focusNode: elsewhere, child: const SizedBox(height: 10)),
              Expanded(
                child: HistoryDrawer(
                  session: session,
                  place: const HistoryDrawerPlace(full: true),
                  onPlace: (_) {},
                  read: (_) async => said,
                  links: links,
                  child: HistoryUnder(
                    child: Focus(
                      focusNode: consoleKeys,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    final page = find.byType(MdGridView);
    expect(page, findsOneWidget);

    elsewhere.requestFocus();
    await tester.pump();
    await tester.tapAt(tester.getCenter(page), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'conversation-prompt',
    );
    expect(consoleKeys.hasFocus, isFalse);

    // A Command-click opens a link: the keys go with it, not here.
    elsewhere.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(tester.getCenter(page), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(elsewhere.hasFocus, isTrue);
  });

  test('the filter is kept with History, «Всё» by default', () {
    const place = HistoryDrawerPlace(filter: HistoryFilter.tasks);
    expect(place.toJson()['filter'], 'tasks');
    expect(HistoryDrawerPlace.fromJson(place.toJson()), place);
    expect(const HistoryDrawerPlace().toJson().containsKey('filter'), isFalse);
    expect(
      HistoryDrawerPlace.fromJson({'filter': 'nonsense'}).filter,
      HistoryFilter.all,
    );
    // «Сводка» a build before 2026-11-28 wrote as a filter: «Всё».
    expect(
      HistoryDrawerPlace.fromJson({'full': true, 'filter': 'summary'}),
      const HistoryDrawerPlace(full: true),
    );
  });
}

class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}
