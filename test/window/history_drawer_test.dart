import 'dart:async';
import 'dart:convert' show base64Decode;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_dialog.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/chosen_ways.dart' show TakePrompt, chosenWays;
import 'package:saqlume/console/console_keys.dart' show FindInHistoryIntent;
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/conversation_offers.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/console/conversation_view.dart'
    show ConversationShow, WindowWays, conversationPage;
import 'package:saqlume/console/drawer_colour.dart' show historyPaint;
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/field_choice.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/history_slot.dart';
import 'package:saqlume/console/offers_place.dart';
import 'package:saqlume/console/picker_card.dart';
import 'package:saqlume/console/picker_drafts.dart';
import 'package:saqlume/console/prompt_drafts.dart';
import 'package:saqlume/console/prompt_rule.dart';
import 'package:saqlume/console/ways_blocked.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/codex_question.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/core/model/pending_picker.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/launching_row.dart';
import 'package:saqlume/markdown/md_find_bar.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/tracker/tracker_answer.dart' show TrackerAnswerTyped;
import 'package:saqlume/tracker/tracker_model.dart'
    show
        TrackerChange,
        TrackerEditDecision,
        TrackerNumber,
        TrackerOfferDecision,
        TrackerRef;
import 'package:saqlume/tracker/tracker_offers.dart' show TrackerOffer;
import 'package:saqlume/tracker/tracker_questions.dart' show TrackerQuestion;
import 'package:saqlume/tracker/tracker_session_offers.dart';
import 'package:saqlume/window/edit_menu.dart';
import 'package:saqlume/window/history_drawer.dart';
import 'package:saqlume/window/window_layout.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/action_log_heard.dart';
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
  final historyTab = find.byKey(const Key('stand-history-tab'));

  /// History round a console, as [place] says, its filters on its page,
  /// and the centre's tabs under it; what the owner does to it, and a press
  /// on a tab, goes back in.
  Future<List<HistoryDrawerPlace>> show(
    WidgetTester tester, {
    HistoryDrawerPlace place = const HistoryDrawerPlace(),
    AgentSession? row,
    bool noRow = false,
    Future<bool?> Function(PendingPicker picker, List<String?> answers)?
    onAnswerPicker,
    Future<bool?> Function(PendingPicker picker)? onDeclinePicker,
    Future<bool?> Function(CodexQuestion question, List<String?> answers)?
    onAnswerCodex,
    bool Function(CodexQuestion question, List<String?> answers)?
    onCodexAnswersBack,
    PickerDrafts? pickerDrafts,
    FocusNode? consoleKeys,
    VoidCallback? onPromptChose,
    PromptDrafts? promptDrafts,
    List<ConversationEntry>? page,
    SessionOffers? offers,
    ValueNotifier<OffersPlace>? offersPlace,
    void Function(String path)? onOpenFile,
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
          child: NotificationListener<FieldChose>(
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
                  onAnswerPicker: onAnswerPicker,
                  onDeclinePicker: onDeclinePicker,
                  onAnswerCodex: onAnswerCodex,
                  onCodexAnswersBack: onCodexAnswersBack,
                  pickerDrafts: pickerDrafts,
                  promptDrafts: promptDrafts,
                  onOpenFile: onOpenFile,
                  offers: offers,
                  offersPlace: offersPlace?.value ?? const OffersPlace(),
                  onOffersPlace: offersPlace == null
                      ? null
                      : (next) => setState(() => offersPlace.value = next),
                  // Over the console, the centre's tabs under it.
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
      final told = await show(tester, place: over);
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
      );
      await tester.pump();
      expect(asking, isEmpty);
      final answered = await show(tester, place: over, row: at('waitingInput'));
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

    late List<List<String>> sentImages;

    bool send(
      String text, {
      required List<String> images,
      required void Function() onDropped,
      void Function()? onTakenBack,
      int? turn,
    }) {
      sent.add(text);
      sentImages.add(images);
      drops.add(onDropped);
      return true;
    }

    TakePrompt bindSend() => send;
    final bound = bindSend;

    setUp(() {
      keys = FocusNode(debugLabel: 'the-console');
      sent = [];
      sentImages = [];
      drops = [];
      chosenWays.offerPrompt(session.id, bound);
    });
    tearDown(() {
      heldSends.forget();
      chosenWays.withdrawPrompt(session.id, bound);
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

    // «сейчас после переключения вкладок уходит фокус из поля промпта. не
    // надо так» (the owner's task 225, 2026-12-08).
    testWidgets('a press on a filter leaves it its keys, the caret where it '
        'was', (tester) async {
      final told = await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини тесты');
      final text = tester.widget<TextField>(field).controller!;
      text.selection = const TextSelection.collapsed(offset: 6);
      await tester.pump();
      expect(keyed(tester), isTrue);

      await tester.tap(
        find.byKey(const Key('history-filter-prompts')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump();
      expect(told.last.filter, HistoryFilter.prompts, reason: 'chosen');
      expect(
        tester
            .widget<Text>(find.byKey(const Key('history-filter-chosen')))
            .data,
        'Промпты',
      );
      expect(keyed(tester), isTrue);
      expect(text.selection, const TextSelection.collapsed(offset: 6));
      expect(written(tester), 'почини тесты');
    });

    // The review of the owner's task 225: the case above looked two frames
    // after the release, when a press on the page brings the keys back
    // whatever the press took ([HistoryDrawer]'s `_keysBack`).
    testWidgets('a press on a filter takes the keys at no moment: down, up, '
        'and with ⌘ held, which brings none back', (tester) async {
      final told = await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини тесты');
      await tester.pump();
      expect(keyed(tester), isTrue);

      final press = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('history-filter-tasks'))),
        kind: PointerDeviceKind.mouse,
      );
      expect(keyed(tester), isTrue, reason: 'on the press');
      await tester.pump();
      expect(keyed(tester), isTrue, reason: 'a frame after the press');
      await press.up();
      expect(keyed(tester), isTrue, reason: 'on the release');
      await tester.pump();
      expect(told.last.filter, HistoryFilter.tasks);

      // A Command-click: the page gives no keys back after it.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(
        find.byKey(const Key('history-filter-all')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await tester.pump();
      expect(told.last.filter, HistoryFilter.all);
      expect(keyed(tester), isTrue, reason: 'with ⌘ held');
      expect(written(tester), 'почини тесты');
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
      expect(written(tester), isEmpty);
      expect(sent, isEmpty, reason: 'held a few seconds (task 258)');
      await tester.pump(heldSendDelay);
      expect(sent, ['почини\nтесты']);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sent, hasLength(1), reason: 'nothing written, nothing sent');
      chosenWays.withdrawPrompt(session.id, bound);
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

    // «окно держит отправленный промпт ... около 3 секунд, esc в это время
    // возвращает назад: промпт в поле» (the owner's task 258).
    group('held a few seconds', () {
      final mark = find.byKey(const ValueKey('prompt-rule-label'));

      // The first review of task 384, finding 4: sent from a launch's
      // row and still held as the helper's row of it comes, Esc there
      // takes it back, and a refusal at its time comes back to the row.
      for (final refusing in [false, true]) {
        testWidgets(
          refusing
              ? "a launch's refused after the helper's row of it came, it "
                    'comes back there and says so'
              : "a launch's taken back on the helper's row of it",
          (tester) async {
            final launching = const LaunchingSession(
              id: 'launch:1',
              folder: '/tmp/panel',
              name: 'kj',
              job: 'ab12cd34',
            ).asRow(home: '/tmp');
            final row = AgentSession.fromJson({
              ...agentSessionJson(
                id: 'process-claude-1',
                state: 'idleInferred',
                jobId: 'ab12cd34',
                conversationId: 'c9',
              ),
              'conversation': {'key': 'claude:c9', 'length': 1},
            });
            bool refuse(
              String text, {
              required List<String> images,
              required void Function() onDropped,
              void Function()? onTakenBack,
              int? turn,
            }) => false;
            TakePrompt bindRefuse() => refuse;
            final TakePrompt Function() take = refusing ? bindRefuse : bound;
            chosenWays.offerPrompt(launching.id, take);
            addTearDown(() => chosenWays.withdrawPrompt(launching.id, take));

            await show(tester, place: over, consoleKeys: keys, row: launching);
            await tester.pump();
            await tester.enterText(field, 'почини тесты');
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pump();
            expect(written(tester), isEmpty);

            carryLaunchPrompt(launching.id, row);
            await show(tester, place: over, consoleKeys: keys, row: row);
            await tester.pump();
            if (refusing) {
              await tester.pump(heldSendDelay);
              expect(written(tester), 'почини тесты');
              expect(refused, findsOneWidget);
            } else {
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pump();
              expect(written(tester), 'почини тесты');
              await tester.pump(const Duration(seconds: 10));
              expect(sent, isEmpty);
            }
          },
        );
      }

      testWidgets('taken back, it is in the field as it was, unsaid, and '
          'never goes', (tester) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'почини тесты');
        final text = tester.widget<TextField>(field).controller!;
        text.selection = const TextSelection.collapsed(offset: 6);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(written(tester), isEmpty);
        expect(mark, findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(written(tester), 'почини тесты');
        expect(text.selection, const TextSelection.collapsed(offset: 6));
        expect(refused, findsNothing);
        expect(keyed(tester), isTrue);
        expect(mark, findsNothing);
        await tester.pump(const Duration(seconds: 10));
        expect(sent, isEmpty);
      });

      testWidgets('one Esc takes both back in the order '
          'sent before what is written', (tester) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'первый');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(seconds: 1));
        await tester.enterText(field, 'второй');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.enterText(field, 'третий');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(written(tester), 'первый\nвторой\nтретий');
        await tester.pump(const Duration(seconds: 10));
        expect(sent, isEmpty);
      });

      // Task 572: the console keeps what was sent to a session coming up.
      testWidgets('one Esc takes back what the console keeps too, before '
          'what is held still, and says nothing of a refusal', (tester) async {
        final kept = <({int turn, void Function() back})>[];
        bool keep(
          String text, {
          required List<String> images,
          required void Function() onDropped,
          void Function()? onTakenBack,
          int? turn,
        }) {
          kept.add((turn: turn!, back: onTakenBack!));
          return true;
        }

        TakePrompt bindKeep() => keep;
        final TakePrompt Function() take = bindKeep;
        chosenWays.offerPrompt(
          session.id,
          take,
          takeBack: ({after}) {
            final back = [
              for (final each in kept.reversed)
                if (after == null || each.turn > after) each,
            ];
            kept.removeWhere(back.contains);
            for (final each in back) {
              each.back();
            }
            return back.isNotEmpty;
          },
        );
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        for (final text in ['первый', 'второй']) {
          await tester.enterText(field, text);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump(heldSendDelay);
        }
        expect(kept, hasLength(2));
        await tester.enterText(field, 'третий');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(written(tester), 'первый\nвторой\nтретий');
        expect(refused, findsNothing);
        expect(kept, isEmpty);
      });

      testWidgets('each goes at its own time with no label over the field', (
        tester,
      ) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'первый');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(seconds: 2));
        await tester.enterText(field, 'второй');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(seconds: 1));
        expect(sent, ['первый']);
        expect(mark, findsNothing);
        await tester.pump(const Duration(seconds: 2));
        expect(sent, ['первый', 'второй']);
        expect(mark, findsNothing);
      });

      testWidgets('Esc in Tasks returns a hidden prompt only in its session', (
        tester,
      ) async {
        const tasks = HistoryDrawerPlace(
          full: true,
          filter: HistoryFilter.tasks,
        );
        await show(tester, place: tasks, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'скрытый');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(find.byType(MdGridView), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(written(tester), 'скрытый');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        final other = AgentSession.fromJson({
          ...agentSessionJson(id: 'other', state: 'idleInferred'),
          'conversation': {'key': 'claude:other', 'length': 1},
        });
        await show(tester, place: over, consoleKeys: keys, row: other);
        await tester.pump();
        expect(
          tester.widget<MdGridView>(find.byType(MdGridView)).text,
          isNot(contains('скрытый')),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(heldSendDelay);
        expect(sent, ['скрытый']);
      });

      testWidgets('Esc in the field takes it back; on the console\'s tab '
          'Esc takes nothing, and it goes at its time', (tester) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'почини');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(written(tester), 'почини');
        expect(keyed(tester), isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await show(tester, place: under, consoleKeys: keys);
        await tester.pump();
        keys.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(heldSendDelay);
        expect(sent, ['почини'], reason: 'its own console took it');
      });

      testWidgets('refused at its time, it comes back and says so, its '
          'field gone too', (tester) async {
        var take = false;
        bool refuse(
          String text, {
          required List<String> images,
          required void Function() onDropped,
          void Function()? onTakenBack,
          int? turn,
        }) => take;
        TakePrompt bindRefuse() => refuse;
        final refusing = bindRefuse;
        chosenWays.offerPrompt(session.id, refusing);
        addTearDown(() => chosenWays.withdrawPrompt(session.id, refusing));

        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'почини');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(heldSendDelay);
        expect(written(tester), 'почини');
        expect(refused, findsOneWidget);

        await tester.enterText(field, 'влей');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await show(tester, place: under, consoleKeys: keys);
        await tester.pump(heldSendDelay);
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        expect(written(tester), 'влей');
        expect(refused, findsOneWidget, reason: 'said by the field anew');
        take = true;
      });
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
        await tester.pump(heldSendDelay);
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
      await tester.pump(heldSendDelay);
      await tester.enterText(field, 'и тесты');
      drops.single();
      await tester.pump();
      expect(written(tester), 'почини\nи тесты');
      expect(refused, findsOneWidget);
    });

    // Task 346: a question of Claude Code stood where its input line was,
    // and the owner is told where to answer it.
    testWidgets('a prompt dropped for a question in the terminal says so, its '
        'field gone meanwhile too', (tester) async {
      var asks = true;
      chosenWays.offerPrompt(
        session.id,
        bound,
        asks: () =>
            () => asks,
      );
      final asked = find.text(words.conversationPromptAsks);

      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(heldSendDelay);
      drops.last();
      await tester.pump();
      expect(written(tester), 'почини');
      expect(asked, findsOneWidget);
      expect(refused, findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(heldSendDelay);
      expect(asked, findsNothing);
      await show(tester, place: under, consoleKeys: keys);
      drops.last();
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      expect(written(tester), 'почини');
      expect(asked, findsOneWidget, reason: 'said by the field anew');

      asks = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(heldSendDelay);
      drops.last();
      await tester.pump();
      expect(asked, findsNothing);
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
      await tester.pump(heldSendDelay);
      drops.single();
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      expect(written(tester), 'почини');
    });

    // «при нажатии на команду, блокировать все остальные подсказки. если
    // промпт не пустой, блокировать команды» (the owner's task 495).
    testWidgets('a command and words are never gathered into one message', (
      tester,
    ) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      void press(String way, {bool send = false}) =>
          chosenWays.press(session.id, send ? way : '$way\n', send: send);

      press('/rename имя');
      press('принимаю');
      press('/clear');
      press('принимаю', send: true);
      expect(written(tester), '/rename имя');
      expect(chosenWays.of(session.id), isNot(contains('принимаю')));

      // Typed over with words, the commands are blocked, the words not.
      await tester.enterText(field, '  \n');
      press('принимаю');
      expect(written(tester), 'принимаю');
      press('/clear');
      press('! ls', send: true);
      press('и покажи');
      expect(written(tester), 'принимаю\nи покажи');
      await tester.enterText(field, '');

      // Sent by a plain click, it is still the field's till it went: Esc
      // would put it back beside what was pressed meanwhile.
      press('/rename имя', send: true);
      await tester.pump(const Duration(seconds: 1));
      expect(written(tester), isEmpty);
      press('принимаю');
      expect(written(tester), isEmpty);
      expect(heldSends.undoAll(session.id), isTrue);
      await tester.pump();
      expect(written(tester), '/rename имя');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(heldSendDelay);
      expect(sent, ['/rename имя']);
      press('принимаю', send: true);
      await tester.pump(heldSendDelay);
      expect(sent, ['/rename имя', 'принимаю']);
    });

    // «можно возвращать цвет ранее нажатым, если промпт очищается» (the
    // owner at the show of task 495).
    testWidgets('a way put into it and wiped unsent is chosen no more, one '
        'sent stays', (tester) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      void press(String way, {bool send = false}) =>
          chosenWays.press(session.id, send ? way : '$way\n', send: send);
      Set<String> chosen() => {
        for (final way in ['раз', 'два', 'три'])
          if (chosenWays.of(session.id).contains(way)) way,
      };
      chosenWays.choose(session.id, 'три');
      press('раз');
      press('два');
      expect(chosen(), {'раз', 'два', 'три'});
      await tester.enterText(field, 'раз');
      expect(chosen(), {'раз', 'два', 'три'}, reason: 'not empty yet');
      await tester.enterText(field, '');
      expect(chosen(), {'три'}, reason: 'chosen elsewhere, it stays');

      // Taken back by Esc and wiped: again none; sent, for good, and put
      // once more and wiped it is the one sent still.
      press('раз', send: true);
      await tester.pump(const Duration(seconds: 1));
      expect(chosen(), {'раз', 'три'});
      heldSends.undoAll(session.id);
      await tester.pump();
      expect(written(tester), 'раз');
      expect(chosen(), {'раз', 'три'});
      await tester.enterText(field, '');
      expect(chosen(), {'три'});
      press('раз', send: true);
      await tester.pump(heldSendDelay);
      expect(sent, ['раз']);
      expect(chosen(), {'раз', 'три'});
      press('раз');
      await tester.enterText(field, '');
      expect(chosen(), {'раз', 'три'});

      // Refused by the console, it is back in the field, and wiped there.
      press('два', send: true);
      await tester.pump(heldSendDelay);
      drops.last();
      await tester.pump();
      expect(written(tester), 'два');
      await tester.enterText(field, '');
      expect(chosen(), {'раз', 'три'});
    });

    testWidgets('the page hears when what is written blocks other ways, not '
        'of each letter', (tester) async {
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      var told = 0;
      void hear() => told++;
      chosenWays.addListener(hear);
      addTearDown(() => chosenWays.removeListener(hear));
      await tester.enterText(field, 'п');
      await tester.enterText(field, 'по');
      await tester.enterText(field, 'поч');
      expect(told, 1);
      expect(waysBlocked(session.id), WaysBlocked.commands);
      await tester.enterText(field, '/clear');
      expect(told, 2);
      expect(waysBlocked(session.id), WaysBlocked.all);
      await tester.enterText(field, '');
      expect(told, 3);
      expect(waysBlocked(session.id), WaysBlocked.none);
    });

    testWidgets('a draft the field opens with blocks from the start', (
      tester,
    ) async {
      conversationPromptDrafts.put(
        promptDraftKey(session),
        PromptDraft.atEnd('/clear'),
      );
      var told = 0;
      void hear() => told++;
      chosenWays.addListener(hear);
      addTearDown(() => chosenWays.removeListener(hear));
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      expect(told, greaterThan(0));
      expect(waysBlocked(session.id), WaysBlocked.all);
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
      final pressed = actionsHeard();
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
      await tester.pump(heldSendDelay);
      expect(sent, ['собери\nи покажи\nвлей']);
      expect(written(tester), isEmpty);
      expect(keyed(tester), isTrue);
      expect(
        chosenWays.of(session.id),
        containsAll(['собери', 'и покажи', 'влей']),
      );
      // Alone, it goes alone.
      chosenWays.press(session.id, 'проверь', send: true);
      await tester.pump(heldSendDelay);
      expect(sent, ['собери\nи покажи\nвлей', 'проверь']);
      // «заведи лог на нажатия на подсказки» (the owner, task 355): a press
      // a line, as pressed, not what was sent with it.
      expect(
        [
          for (final each in pressed)
            if (each['event'] == 'suggestion_pressed')
              (each['place'], each['how'], each['text']),
        ],
        [
          ('conversation', 'inserted', 'собери'),
          ('conversation', 'inserted', 'и покажи'),
          ('conversation', 'sent', 'влей'),
          ('conversation', 'sent', 'проверь'),
        ],
      );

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

    // Task 491: the menu stands in the overlay, outside the page.
    for (final (way, leave) in [
      (
        'its copy pressed',
        (WidgetTester tester, TestGesture mouse) async {
          final copy = find.text('Копировать текст');
          await mouse.moveTo(tester.getCenter(copy));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          await mouse.down(tester.getCenter(copy));
          await tester.pump(const Duration(milliseconds: 80));
          await mouse.up();
        },
      ),
      (
        'its copy pressed the moment the pointer comes',
        (WidgetTester tester, TestGesture mouse) async {
          await mouse.moveTo(tester.getCenter(find.text('Копировать текст')));
          await mouse.down(tester.getCenter(find.text('Копировать текст')));
          await mouse.up();
        },
      ),
      // The right button held to the item and let go there, and the left one
      // pressed with no move between: no hover, so the item took no keys.
      (
        'its copy pressed with no move of the mouse',
        (WidgetTester tester, TestGesture mouse) async {
          final still = await tester.startGesture(
            tester.getCenter(find.text('Копировать текст')),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump(const Duration(milliseconds: 80));
          expect(keyed(tester), isTrue, reason: 'the press took none');
          await still.up();
          await still.removePointer();
        },
      ),
      (
        'let go with Escape',
        (WidgetTester tester, TestGesture mouse) async {
          await mouse.moveTo(tester.getCenter(find.text('Копировать текст')));
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        },
      ),
      (
        'let go with a press on the page',
        (WidgetTester tester, TestGesture mouse) async {
          final page = tester.getRect(find.byType(MdGridView));
          await mouse.down(page.bottomLeft + const Offset(4, -4));
          await tester.pump(const Duration(milliseconds: 80));
          await mouse.up();
        },
      ),
    ]) {
      testWidgets("its page's right menu, $way, leaves it the keys", (
        tester,
      ) async {
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        final first = await choose(tester);
        await first.up();
        await first.removePointer();
        expect(keyed(tester), isTrue);
        final page = tester.getRect(find.byType(MdGridView));
        final right = await tester.startGesture(
          page.topLeft + const Offset(RenderMdGrid.inset + 4, 6),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await right.up();
        await right.removePointer();
        await tester.pumpAndSettle();
        expect(find.text('Копировать текст'), findsOneWidget);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await leave(tester, mouse);
        await tester.pumpAndSettle();
        await mouse.removePointer();
        expect(find.text('Копировать текст'), findsNothing);
        expect(keyed(tester), isTrue);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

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

    // «при нажатии на полосы промпта в Беседе уходит фокус» (the owner's
    // task 287, 2026-12-13): the rules over and under it, its sign and the
    // line of a refusal are the prompt's own, as its field is.
    group('a press on its frame', () {
      final prompt = find.byKey(const ValueKey('conversation-prompt'));
      final rules = find.descendant(
        of: prompt,
        matching: find.byType(PromptRule),
      );
      final sign = find.byKey(const ValueKey('conversation-prompt-sign'));
      TextSelection caret(WidgetTester tester) =>
          tester.widget<TextField>(field).controller!.selection;

      for (final (name, at) in [
        ('its upper rule', (WidgetTester tester) => rules.first),
        ('its lower rule', (WidgetTester tester) => rules.last),
        ('its sign', (WidgetTester tester) => sign),
      ]) {
        testWidgets('on $name leaves it the keys, the caret where it stood', (
          tester,
        ) async {
          await show(tester, place: over, consoleKeys: keys);
          await tester.pump();
          await tester.enterText(field, 'run the tests');
          tester.widget<TextField>(field).controller!.selection =
              const TextSelection.collapsed(offset: 3);
          await tester.pump();
          expect(keyed(tester), isTrue);
          await tester.tap(at(tester), kind: PointerDeviceKind.mouse);
          await tester.pump();
          await tester.pump();
          expect(keyed(tester), isTrue);
          expect(caret(tester), const TextSelection.collapsed(offset: 3));
          expect(written(tester), 'run the tests');
        }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

        testWidgets('on $name brings the keys back from the console', (
          tester,
        ) async {
          await show(tester, place: over, consoleKeys: keys);
          await tester.pump();
          keys.requestFocus();
          await tester.pump();
          expect(keyed(tester), isFalse);
          await tester.tap(at(tester), kind: PointerDeviceKind.mouse);
          await tester.pump();
          await tester.pump();
          expect(keyed(tester), isTrue);
        }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
      }

      testWidgets('on a rule closes its own menu, the keys staying with it', (
        tester,
      ) async {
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
        final paste = find.text('Вставить');
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'почини тесты');
        await tester.pump();
        await tester.tapAt(
          tester.getCenter(field),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(paste, findsOneWidget);
        await tester.tap(rules.first, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(paste, findsNothing);
        expect(keyed(tester), isTrue);
        expect(written(tester), 'почини тесты');
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('on the line of a refusal leaves it the keys', (
        tester,
      ) async {
        chosenWays.withdrawPrompt(session.id, bound);
        await show(tester, place: over, consoleKeys: keys);
        await tester.pump();
        await tester.enterText(field, 'run the tests');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(refused, findsOneWidget);
        await tester.tap(refused, kind: PointerDeviceKind.mouse);
        await tester.pump();
        await tester.pump();
        expect(keyed(tester), isTrue);
        chosenWays.offerPrompt(session.id, bound);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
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

    // A press on the page lets the find bar's keys go, and a Command-click
    // gave them back nowhere: Escape and Command-C did nothing over the
    // menu of files it found (beside the fourth review of task 86).
    testWidgets('a Command-click on its page from its find bar gives the '
        'keys back to it', (tester) async {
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
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(
        tester.getCenter(find.byType(MdGridView)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(finds(), isFalse);
      expect(keyed(tester), isTrue);
    });

    // Task 514: ⌘G did nothing with the keys in the console.
    testWidgets('«Find Next» in the console goes on in the Conversation over '
        'it, the keys staying', (tester) async {
      final keys = FocusNode(debugLabel: 'console');
      addTearDown(keys.dispose);
      final bar = find.byType(MdFindBar);
      final field = find.byKey(const ValueKey('markdown-find-field'));
      String count() => tester
          .widget<Text>(find.byKey(const ValueKey('markdown-find-count')))
          .data!;
      Future<bool> menu(String action) async {
        final answered = editFromMenu(action);
        await tester.pump();
        await tester.pump();
        return answered;
      }

      Future<void> toConsole() async {
        keys.requestFocus();
        await tester.pump();
      }

      await show(
        tester,
        place: const HistoryDrawerPlace(full: true),
        consoleKeys: keys,
        page: [
          for (var n = 0; n < 3; n++)
            ConversationEntry(
              kind: ConversationEntryKind.answer,
              text: 'ответ $n',
              at: DateTime.utc(2026, 11, 12, 10, n),
            ),
        ],
      );
      await tester.pump();
      await toConsole();
      expect(await menu('findNext'), isFalse, reason: 'nothing looked for');
      expect(bar, findsNothing);

      expect(await menu('find'), isTrue);
      await tester.enterText(field, 'ответ');
      await tester.pump();
      await tester.pump();
      expect(count(), '1 из 3');
      await toConsole();
      expect(await menu('findNext'), isTrue);
      expect(count(), '2 из 3');
      expect(await menu('findNext'), isTrue);
      expect(count(), '3 из 3');
      expect(await menu('findPrevious'), isTrue);
      expect(count(), '2 из 3');
      expect(keys.hasPrimaryFocus, isTrue);

      // Closed by Escape, it is opened again on its words, as from a file.
      await menu('find');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(bar, findsNothing);
      await toConsole();
      expect(await menu('findNext'), isTrue);
      expect(bar, findsOneWidget);
      expect(keys.hasPrimaryFocus, isTrue);
      expect(count(), '3 из 3');
      expect(await menu('findPrevious'), isTrue);
      expect(count(), '2 из 3');

      // And by «Find Previous» it is opened at the one before.
      await menu('find');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await toConsole();
      expect(await menu('findPrevious'), isTrue);
      expect(bar, findsOneWidget);
      expect(count(), '1 из 3');

      // Words found nowhere have no next one.
      await tester.enterText(field, 'нигде');
      await tester.pump();
      await tester.pump();
      await toConsole();
      expect(await menu('findNext'), isFalse);

      // Nor does the bar closed on them come back (the owner's word).
      await tester.enterText(field, 'нигде');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(bar, findsNothing);
      await toConsole();
      expect(await menu('findNext'), isFalse);
      expect(await menu('findPrevious'), isFalse);
      expect(bar, findsNothing);
      expect(keys.hasPrimaryFocus, isTrue);

      // The Conversation put away finds nothing.
      await tester.tap(find.byKey(const Key('stand-console-tab')));
      await tester.pump();
      await tester.pump();
      await toConsole();
      expect(await menu('findNext'), isFalse);
      expect(bar, findsNothing);
    });

    // The page takes no keys, its prompt holds them: Escape went to the
    // prompt, and the right button's menu stood over the page (the fourth
    // review of task 86, finding 1).
    testWidgets("Escape in it closes the page's menu first, the keys staying "
        'with it', (tester) async {
      final copy = find.text(words.markdownCopyText);
      await show(tester, place: over, consoleKeys: keys);
      await tester.pump();
      await tester.enterText(field, 'почини');
      await tester.pump();
      final mouse = await choose(tester);
      await mouse.up();
      await mouse.removePointer();
      await tester.pump();
      await tester.tapAt(
        tester.getCenter(find.byType(MdGridView)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(copy, findsOneWidget);
      expect(keyed(tester), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(copy, findsNothing);
      expect(keyed(tester), isTrue);
      expect(written(tester), 'почини');
      final slot = tester.widget<HistorySlot>(find.byType(HistorySlot));
      expect(slot.chosen!.isChosen, isTrue, reason: 'the choice stays');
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
      Future<bool> answer(PendingPicker picker, List<String?> answers) async =>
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

      testWidgets(
        'an undelivered picker restores the marked card and removes the page answer',
        (tester) async {
          final reply = Completer<bool?>();
          await show(
            tester,
            place: over,
            consoleKeys: keys,
            row: picking(),
            onAnswerPicker: (_, _) => reply.future,
          );
          await tester.pump();
          await tester.tap(find.text('Красный'));
          await tester.pump();
          MdGridView page() =>
              tester.widget<MdGridView>(find.byType(MdGridView));
          expect(page().frames.last.mark, '❯');
          // Its count and Esc right under it (task 330's trial).
          expect(page().text, endsWith('Красный  \n3 · Esc — вернуть'));
          await tester.pump(heldSendDelay);
          expect(card, findsNothing);
          expect(prompt, findsNothing);
          expect(page().text, endsWith('Красный'));
          reply.complete(null);
          await tester.pump();
          await tester.pump();
          expect(page().text, 'ответ');
          expect(card, findsOneWidget);
          expect(find.text('●'), findsOneWidget);
          expect(PickerCard.holdsKeys(), isTrue);
          expect(prompt, findsNothing);
        },
      );

      // The card goes as its answers are refused, the snapshot saying the
      // picker waits till the helper says otherwise: with the prompt
      // hidden still, neither would stand there, and the keys would go
      // nowhere.
      testWidgets('its answers refused, the card is gone and the prompt is '
          'back with the keys', (tester) async {
        Future<bool> refuse(
          PendingPicker picker,
          List<String?> answers,
        ) async => false;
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
        await tester.pump(heldSendDelay);
        await tester.pump();
        expect(card, findsNothing);
        expect(prompt, findsOneWidget);
        expect(keyed(tester), isTrue);
        expect(chosenWays.takes(session.id), isTrue);
      });

      // «Esc в пикере снимает вопрос в самой сессии» (the owner's task
      // 209): from wherever on the card the keys are, the picker goes to
      // the helper to be taken back; the card stands quiet till it says,
      // then goes, the prompt back with the keys.
      group('Esc', () {
        testWidgets('from the card takes the picker back; taken, the card '
            'goes and the prompt is back with the keys', (tester) async {
          final declined = <String>[];
          final word = Completer<bool?>();
          Future<bool?> decline(PendingPicker picker) {
            declined.add(picker.id);
            return word.future;
          }

          await show(
            tester,
            place: over,
            consoleKeys: keys,
            onAnswerPicker: answer,
            onDeclinePicker: decline,
            row: picking(),
          );
          await tester.pump();
          expect(PickerCard.holdsKeys(), isTrue);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(declined, ['p1']);
          expect(card, findsOneWidget, reason: 'quiet till the helper says');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(declined, ['p1'], reason: 'once');

          word.complete(true);
          await tester.pump();
          await tester.pump();
          expect(card, findsNothing);
          expect(prompt, findsOneWidget);
          expect(keyed(tester), isTrue);
        });

        // The owner's task 258: an answer held, the first Esc takes it
        // back, the card live again with the keys; the next takes the
        // picker back.
        testWidgets('from the card with its answer held gives the card back '
            'first, nothing sent; the next takes the picker back', (
          tester,
        ) async {
          final declined = <String>[];
          final sent = <List<String?>>[];
          await show(
            tester,
            place: over,
            consoleKeys: keys,
            onAnswerPicker: (picker, answers) async {
              sent.add(answers);
              return true;
            },
            onDeclinePicker: (picker) async {
              declined.add(picker.id);
              return true;
            },
            row: picking(),
          );
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(card, findsNothing);
          expect(prompt, findsNothing);
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'history-area',
          );

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(card, findsOneWidget);
          expect(declined, isEmpty);
          expect(PickerCard.holdsKeys(), isTrue);
          await tester.pump(heldSendDelay);
          expect(sent, isEmpty);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(declined, ['p1']);
        });

        testWidgets('from the card\'s own answer field takes it back too', (
          tester,
        ) async {
          final declined = <String>[];
          await show(
            tester,
            place: over,
            consoleKeys: keys,
            onAnswerPicker: answer,
            onDeclinePicker: (picker) async {
              declined.add(picker.id);
              return true;
            },
            row: picking(),
          );
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('picker-own-0')));
          await tester.enterText(
            find.byKey(const ValueKey('picker-own-0')),
            'Синий',
          );
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(declined, ['p1']);
        });

        testWidgets('with the keys in the console it is the console\'s', (
          tester,
        ) async {
          final declined = <String>[];
          await show(
            tester,
            place: over,
            consoleKeys: keys,
            onAnswerPicker: answer,
            onDeclinePicker: (picker) async {
              declined.add(picker.id);
              return true;
            },
            row: picking(),
          );
          await tester.pump();
          keys.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(declined, isEmpty);
          expect(card, findsOneWidget);
        });

        testWidgets("with a menu open over the page it closes the menu "
            'alone', (tester) async {
          final declined = <String>[];
          final copy = find.text(words.markdownCopyText);
          await show(
            tester,
            place: over,
            consoleKeys: keys,
            onAnswerPicker: answer,
            onDeclinePicker: (picker) async {
              declined.add(picker.id);
              return true;
            },
            row: picking(),
          );
          await tester.pump();
          final mouse = await choose(tester);
          await mouse.up();
          await mouse.removePointer();
          await tester.pump();
          await tester.tapAt(
            tester.getCenter(find.byType(MdGridView)),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          expect(copy, findsOneWidget);
          expect(PickerCard.holdsKeys(), isTrue);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(copy, findsNothing);
          expect(declined, isEmpty);
          expect(card, findsOneWidget);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(declined, ['p1']);
        });
      });
    });

    // The offers waiting on the items the session holds or leads, under
    // its prompt (task 219).
    group('the offers under it', () {
      final line = find.byKey(const ValueKey('conversation-offers-line'));
      final opened = find.byKey(const ValueKey('conversation-offers-open'));
      final card = find.byKey(const ValueKey('picker-card'));
      final prompt = find.byKey(const ValueKey('conversation-prompt'));
      late _Offers offers;
      late ValueNotifier<OffersPlace> place;
      Future<bool> answer(PendingPicker picker, List<String?> answers) async =>
          true;
      AgentSession picking({String id = 'p1'}) => AgentSession.fromJson({
        ...agentSessionJson(state: 'waitingInput'),
        'conversation': {'key': 'claude:abc', 'length': 1},
        'picker': {
          'id': id,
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
      SessionOffer offer(int item, String text) => SessionOffer(
        project: '/Users/owner/dev/app',
        item: TrackerNumber(item),
        itemTitle: 'Task $item',
        offer: 1,
        note: TrackerOffer(
          number: 1,
          by: 'saqlume#207',
          title: 'Offer $item',
          text: text,
        ),
      );

      setUp(() {
        offers = _Offers([
          offer(209, List.filled(40, 'A long line.').join('\n\n')),
          offer(213, 'Short.'),
        ]);
        place = ValueNotifier(const OffersPlace());
      });
      tearDown(() => place.dispose());

      Future<void> showOffers(WidgetTester tester, {AgentSession? row}) => show(
        tester,
        place: over,
        consoleKeys: keys,
        onAnswerPicker: answer,
        row: row,
        offers: offers,
        offersPlace: place,
      );

      testWidgets('stand under the prompt at History\'s foot, open no higher '
          'than a third of it; the prompt goes up over them', (tester) async {
        await showOffers(tester);
        await tester.pump();
        final history = tester.getRect(find.byType(HistoryOver));
        final folded = tester.getRect(find.byType(ConversationOffers));
        expect(folded.bottom, history.bottom);
        expect(tester.getRect(prompt).bottom, folded.top);
        final promptWas = tester.getRect(prompt);
        await tester.tap(line);
        await tester.pump();
        expect(place.value, const OffersPlace(open: true));
        expect(opened, findsOneWidget);
        final open = tester.getRect(find.byType(ConversationOffers));
        expect(open.bottom, history.bottom);
        expect(open.height, lessThanOrEqualTo(history.height / 3));
        expect(open.height, greaterThan(history.height / 3 - 30));
        expect(tester.getRect(prompt).bottom, open.top);
        expect(tester.getRect(prompt).top, lessThan(promptWas.top));
      });

      testWidgets(
        'a picker delivery failure leaves the keys in the question being typed',
        (tester) async {
          final reply = Completer<bool?>();
          await show(
            tester,
            place: over,
            consoleKeys: keys,
            row: picking(),
            onAnswerPicker: (_, _) => reply.future,
            offersPlace: place,
            offers: _Offers(const [
              SessionOffer(
                project: '/app',
                item: TrackerNumber(330),
                itemTitle: 'Esc',
                offer: 2,
                kind: SessionOfferKind.question,
                question: TrackerQuestion(
                  number: 2,
                  by: 'agent',
                  title: 'How?',
                ),
              ),
            ]),
          );
          await tester.pump();
          await tester.tap(find.text('Красный'));
          await tester.pump(heldSendDelay);
          await tester.tap(line);
          await tester.pump();
          final own = find.descendant(
            of: find.byKey(const ValueKey('tracker-question-2-own')),
            matching: find.byType(EditableText),
          );
          await tester.enterText(own, 'пишу');
          await tester.pump();
          final field = tester.widget<EditableText>(own);
          expect(field.focusNode.hasFocus, isTrue);
          reply.complete(null);
          await tester.pump();
          await tester.pump();
          expect(card, findsOneWidget);
          expect(field.focusNode.hasFocus, isTrue);
          expect(field.controller.text, 'пишу');
        },
      );

      testWidgets(
        'two decisions empty the block and Esc restores both on the first tab',
        (tester) async {
          await showOffers(tester);
          await tester.tap(line);
          await tester.pump();
          await tester.tap(
            find.byKey(const ValueKey('conversation-offer-task')),
          );
          await tester.pump();
          expect(find.text('Offer 213'), findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey('conversation-offer-drop')),
          );
          await tester.pump();
          await tester.pump();
          expect(line, findsNothing);
          expect(keyed(tester), isTrue);
          final page = tester.widget<MdGridView>(find.byType(MdGridView));
          expect(page.text, contains('✓ Завести задачу · #209 «Offer 209»'));
          expect(page.text, contains('✓ Снять · #213 «Offer 213»'));
          expect('3 · Esc — вернуть'.allMatches(page.text), hasLength(2));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          await tester.pump();
          expect(
            place.value,
            OffersPlace(open: true, shown: offers.offers.first.key),
          );
          expect(find.text('Ждут решения · 2'), findsOneWidget);
          expect(find.text('Offer 209'), findsOneWidget);
          expect(heldSends.holds(session.id), isFalse);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(opened, findsNothing);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      );

      testWidgets('a press in them takes the keys from the prompt, Escape '
          'folds them and gives the keys back', (tester) async {
        await showOffers(tester);
        await tester.pump();
        expect(keyed(tester), isTrue);
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(keyed(tester), isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(find.text('Offer 213'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(keyed(tester), isTrue);
        expect(written(tester), isEmpty);
        expect(opened, findsNothing);
        expect(place.value, const OffersPlace());
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // «пусть Esc сворачивает предложения» (the owner, 2026-12-10).
      testWidgets('a press in them open, Escape folds them and the prompt '
          'has the keys', (tester) async {
        place.value = const OffersPlace(open: true);
        await showOffers(tester);
        await tester.pump();
        expect(opened, findsOneWidget);
        await tester.tap(find.text('Offer 209'));
        await tester.pump();
        expect(keyed(tester), isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(opened, findsNothing);
        expect(place.value, const OffersPlace());
        expect(keyed(tester), isTrue);
        expect(written(tester), isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The review of task 219, round 1, finding 2.
      testWidgets('a press on their line folds them open and gives the '
          'prompt the keys, as Escape does', (tester) async {
        await showOffers(tester);
        await tester.pump();
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(opened, findsOneWidget);
        expect(keyed(tester), isFalse);
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(opened, findsNothing);
        expect(place.value, const OffersPlace());
        expect(keyed(tester), isTrue, reason: 'keys at the prompt');
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The review of task 219, round 1, finding 1: requirement 21.
      testWidgets('a picker come while the keys are in them gives them to its '
          'card; so does the next one over them opened under the card', (
        tester,
      ) async {
        await showOffers(tester);
        await tester.pump();
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(keyed(tester), isFalse);
        await showOffers(tester, row: picking());
        await tester.pump();
        await tester.pump();
        expect(opened, findsNothing);
        expect(PickerCard.holdsKeys(), isTrue, reason: 'keys at the picker');
        // Opened under the card (Ч-А), the keys in them.
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(opened, findsOneWidget);
        expect(PickerCard.holdsKeys(), isFalse);
        await showOffers(tester, row: picking(id: 'p2'));
        await tester.pump();
        await tester.pump();
        expect(opened, findsNothing);
        expect(
          PickerCard.holdsKeys(),
          isTrue,
          reason: 'keys at the next picker',
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // Open with a picker answer held, the first Esc takes
      // the answer back, not folds them: «первый Esc отменяет отправку,
      // а не закрывает блок» (the owner, 2026-12-14, task 317).
      testWidgets('open with the picker answer held, the first '
          'Esc takes the answer back', (tester) async {
        addTearDown(heldSends.forget);
        await showOffers(tester, row: picking());
        await tester.pump();
        await tester.tap(find.text('Красный'));
        await tester.pump();
        expect(card, findsNothing);
        expect(prompt, findsNothing);
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(opened, findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(card, findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
        expect(find.text('Красный'), findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // Neither card nor prompt over them, the answer sent: their own
      // upper rule, as the lower: «у предложения пропадает верхняя линия
      // (общая с промптом). рисуй её в этот момент тем же цветом, что
      // нижнюю» (the owner, task 330's trial).
      testWidgets('the picker answered, card and prompt gone, they draw '
          'their upper rule in the lower\'s colour; Esc, the card is back '
          'and the rule its', (tester) async {
        addTearDown(heldSends.forget);
        await showOffers(tester, row: picking());
        await tester.pump();
        final rules = find.descendant(
          of: find.byType(ConversationOffers),
          matching: find.byType(PromptRule),
        );
        expect(rules, findsOneWidget);
        await tester.tap(find.text('Красный'));
        await tester.pump();
        await tester.pump();
        expect(card, findsNothing);
        expect(prompt, findsNothing);
        expect(rules, findsNWidgets(2));
        final [upper, lower] = tester.widgetList<PromptRule>(rules).toList();
        expect(upper.colour, lower.colour);
        expect(
          tester.getRect(find.byWidget(upper)).top,
          tester.getRect(find.byType(ConversationOffers)).top,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump();
        expect(card, findsOneWidget);
        expect(rules, findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('with the console\'s tab shown none stand', (tester) async {
        await show(
          tester,
          place: under,
          consoleKeys: keys,
          offers: offers,
          offersPlace: place,
        );
        expect(line, findsNothing);
      });

      testWidgets('under the picker\'s card they stand folded, kept open; '
          'gone, they are open on the same tab (П-Б)', (tester) async {
        place.value = OffersPlace(open: true, shown: offers.offers[1].key);
        await showOffers(tester, row: picking());
        await tester.pump();
        expect(card, findsOneWidget);
        expect(prompt, findsNothing);
        expect(line, findsOneWidget);
        expect(opened, findsNothing);
        expect(
          tester.getRect(card).bottom,
          lessThanOrEqualTo(tester.getRect(line).top),
        );
        expect(PickerCard.holdsKeys(), isTrue);
        expect(place.value.open, isTrue, reason: 'kept as it was');
        await showOffers(tester);
        await tester.pump();
        expect(opened, findsOneWidget);
        expect(find.text('Offer 213'), findsOneWidget);
      });

      testWidgets('a press on their line under the card opens them; Escape '
          'folds them and gives the keys to the card; the next picker '
          'folds them (Ч-А)', (tester) async {
        await showOffers(tester, row: picking());
        await tester.pump();
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(place.value, const OffersPlace(open: true));
        expect(opened, findsOneWidget);
        expect(card, findsOneWidget);
        expect(PickerCard.holdsKeys(), isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(PickerCard.holdsKeys(), isTrue);
        expect(opened, findsNothing);
        expect(place.value, const OffersPlace());
        // Opened again under it, then another picker: folded again, still
        // kept open.
        await tester.tap(line);
        await tester.pump();
        expect(opened, findsOneWidget);
        await showOffers(tester, row: picking(id: 'p2'));
        await tester.pump();
        expect(opened, findsNothing);
        expect(place.value.open, isTrue);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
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

    // Task 518: codex works on while it asks, so its question leaves the
    // prompt's field where it is.
    group("codex's question", () {
      final line = find.byWidgetPredicate(
        (widget) => switch (widget.key) {
          ValueKey(value: ('codex-question-line', _)) => true,
          _ => false,
        },
      );
      final card = find.byKey(const ValueKey('picker-card'));
      final refused = find.byKey(const ValueKey('codex-question-not-sent'));

      AgentSession asking(
        String id, {
        bool asks = true,
        int count = 1,
        int from = 1,
        int times = 1,
      }) => AgentSession.fromJson({
        ...agentSessionJson(id: id, vendor: 'codex', state: 'working'),
        'conversation': {'key': 'codex:$id', 'length': 1},
        if (asks)
          'codex_questions': [
            for (var time = 1; time <= times; time++)
              {
                'id': '$id-$time:$from',
                'session_id': id,
                'since': '2026-12-27T17:04:00Z',
                'questions': [
                  for (var at = from; at <= count; at++)
                    {
                      'question': 'Вопрос $at?${time == 1 ? '' : ' Раз $time'}',
                      'options': [
                        {'label': 'Да'},
                        {'label': 'Нет'},
                      ],
                    },
                ],
                'names': [for (var at = from; at <= count; at++) 'n$at'],
              },
          ],
      });

      /// The seconds an answer is held, gone.
      Future<void> due(WidgetTester tester) async {
        await tester.pump(const Duration(seconds: 6));
        await tester.pump();
      }

      testWidgets('stands as a line over the field, which keeps its keys, '
          'and opens on a press; Escape folds it, its marks kept', (
        tester,
      ) async {
        final sent = <List<String?>>[];
        Future<bool?> answer(CodexQuestion _, List<String?> answers) async {
          sent.add(answers);
          return true;
        }

        final folder = Directory.systemTemp.createTempSync('codex-question-');
        addTearDown(() => folder.deleteSync(recursive: true));
        await show(
          tester,
          place: over,
          row: asking('cq-fold', count: 2),
          onAnswerCodex: answer,
          pickerDrafts: PickerDrafts(folder.path),
        );
        await tester.pump();
        expect(line, findsOneWidget);
        expect(card, findsNothing);
        expect(field, findsOneWidget);
        await tester.enterText(field, 'мимо вопроса');

        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(card, findsOneWidget);
        expect(PickerCard.holdsKeys(), isTrue);
        expect(written(tester), 'мимо вопроса');
        await tester.tap(find.text('Нет'));
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump();
        expect(card, findsNothing);
        expect(line, findsOneWidget);
        expect(PickerCard.holdsKeys(), isFalse);
        expect(sent, isEmpty);

        // Opened again and sent with the second left unanswered.
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        await tester.tap(find.textContaining('✔'));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('picker-answer')));
        await due(tester);
        expect(sent, [
          ['Нет', null],
        ]);
        expect(line, findsNothing);

        // The one left unanswered stands under a line of its own.
        await show(
          tester,
          place: over,
          row: asking('cq-fold', count: 2, from: 2),
          onAnswerCodex: answer,
          pickerDrafts: PickerDrafts(folder.path),
        );
        await tester.pump();
        expect(card, findsNothing);
        expect(line, findsOneWidget);
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(card, findsOneWidget);
        expect(find.text('Вопрос 2?'), findsOneWidget);
        await tester.tap(find.text('Да'));
        await due(tester);
        expect(sent.last, ['Да']);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('stands beside another asked later, either answered first, '
          'each with its own marks', (tester) async {
        final sent = <(String, List<String?>)>[];
        final folder = Directory.systemTemp.createTempSync('codex-question-');
        addTearDown(() => folder.deleteSync(recursive: true));
        await show(
          tester,
          place: over,
          row: asking('cq-two', count: 2, times: 2),
          onAnswerCodex: (question, answers) async {
            sent.add((question.picker.id, answers));
            return true;
          },
          pickerDrafts: PickerDrafts(folder.path),
        );
        await tester.pump();
        expect(line, findsNWidgets(2));
        await tester.tap(line.first);
        await tester.pump();
        await tester.pump();
        await tester.tap(find.text('Нет'));
        await tester.pump();

        // The later opened folds the first, and goes first.
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(card, findsOneWidget);
        expect(find.text('Вопрос 1? Раз 2'), findsOneWidget);
        await tester.tap(find.text('Да'));
        await tester.pump();
        await tester.tap(find.text('Да'));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('picker-answer')));
        await due(tester);
        expect(sent, hasLength(1));
        expect(sent.single.$1, 'cq-two-2:1');
        expect(sent.single.$2, ['Да', 'Да']);

        expect(line, findsOneWidget);
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        await tester.tap(find.textContaining('✔'));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('picker-answer')));
        await due(tester);
        expect(sent.last.$1, 'cq-two-1:1');
        expect(sent.last.$2, ['Нет', null]);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('not sent, comes back with what was marked and says why', (
        tester,
      ) async {
        bool? taken;
        await show(
          tester,
          place: over,
          row: asking('cq-refused'),
          onAnswerCodex: (_, _) async => taken,
        );
        await tester.pump();
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        await tester.tap(find.text('Да'));
        await tester.pump();
        expect(card, findsNothing, reason: 'held');
        await due(tester);
        expect(card, findsOneWidget);
        expect(refused, findsOneWidget);
        expect(find.text('●'), findsOneWidget);

        taken = true;
        await tester.tap(find.text('Да'));
        await tester.pump();
        expect(refused, findsNothing);
        await due(tester);
        expect(card, findsNothing);
        expect(refused, findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The review of task 518, finding 5.
      testWidgets('answers taken back once codex asks no more are not lost', (
        tester,
      ) async {
        final folder = Directory.systemTemp.createTempSync('codex-question-');
        addTearDown(() => folder.deleteSync(recursive: true));
        final sent = <List<String?>>[];
        final back = <List<String?>>[];
        Future<void> draw({required bool asks}) => show(
          tester,
          place: over,
          row: asking('cq-back', asks: asks),
          onAnswerCodex: (_, answers) async {
            sent.add(answers);
            return true;
          },
          onCodexAnswersBack: (_, answers) {
            back.add(answers);
            return true;
          },
          pickerDrafts: PickerDrafts(folder.path),
        );
        for (final asks in [true, false]) {
          await draw(asks: true);
          await tester.pump();
          await tester.pump();
          if (card.evaluate().isEmpty) {
            await tester.tap(line);
            await tester.pump();
            await tester.pump();
          }
          await tester.tap(find.text('Да'));
          await tester.pump();
          await draw(asks: asks);
          await tester.pump();
          expect(heldSends.undoLast('cq-back'), isTrue);
          await tester.pump();
          expect(
            back,
            asks
                ? isEmpty
                : [
                    ['Да'],
                  ],
            reason: 'asks: $asks',
          );
          expect(card, asks ? findsOneWidget : findsNothing);
        }
        await due(tester);
        expect(sent, isEmpty);
        expect(
          folder.listSync(),
          isEmpty,
          reason: 'the field has them, no draft is left',
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The review of task 518, finding 6.
      testWidgets('answered in part in the console, keeps open what was '
          'written to the rest', (tester) async {
        final folder = Directory.systemTemp.createTempSync('codex-question-');
        addTearDown(() => folder.deleteSync(recursive: true));
        Future<void> draw({int from = 1}) => show(
          tester,
          place: over,
          row: asking('cq-part', count: 2, from: from),
          onAnswerCodex: (_, _) async => true,
          pickerDrafts: PickerDrafts(folder.path),
        );
        await draw();
        await tester.pump();
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.pump();
        expect(find.text('Вопрос 2?'), findsOneWidget);
        final own = find.descendant(
          of: card,
          matching: find.byType(EditableText),
        );
        await tester.enterText(own.first, 'свои слова');
        await tester.pump();

        await draw(from: 2);
        await tester.pump();
        await tester.pump();
        expect(card, findsOneWidget);
        expect(
          tester.widget<EditableText>(own.first).controller.text,
          'свои слова',
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The review of task 518, finding 7.
      testWidgets('with nothing answered sends nothing, and shows the first '
          'question', (tester) async {
        final sent = <List<String?>>[];
        await show(
          tester,
          place: over,
          row: asking('cq-none', count: 2),
          onAnswerCodex: (_, answers) async {
            sent.add(answers);
            return null;
          },
        );
        await tester.pump();
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        await tester.tap(find.textContaining('✔'));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('picker-answer')));
        await due(tester);
        expect(sent, isEmpty);
        expect(refused, findsNothing);
        expect(card, findsOneWidget);
        expect(find.text('Вопрос 1?'), findsWidgets);
        expect(find.byKey(const ValueKey('picker-answer')), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('goes once codex asks no more', (tester) async {
        Future<bool?> answer(CodexQuestion _, List<String?> _) async => true;
        await show(
          tester,
          place: over,
          row: asking('cq-gone'),
          onAnswerCodex: answer,
        );
        await tester.pump();
        await tester.tap(line);
        await tester.pump();
        await tester.pump();
        expect(card, findsOneWidget);
        await show(
          tester,
          place: over,
          row: asking('cq-gone', asks: false),
          onAnswerCodex: answer,
        );
        await tester.pump();
        expect(card, findsNothing);
        expect(line, findsNothing);
        expect(field, findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('of a codex in no terminal of the window takes no press', (
        tester,
      ) async {
        await show(tester, place: over, row: asking('cq-elsewhere'));
        await tester.pump();
        expect(line, findsOneWidget);
        await tester.tap(line);
        await tester.pump();
        expect(card, findsNothing);
        expect(find.text('ответь там, где открыт Codex'), findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    });

    // Task 282: «добавить вставку картинок в промпт в Беседе».
    group('pictures', () {
      late Directory temporary;
      late PromptDrafts drafts;
      late String folder;
      final thumb = find.byKey(
        const ValueKey('conversation-prompt-pictures-0'),
      );
      final second = find.byKey(
        const ValueKey('conversation-prompt-pictures-1'),
      );

      setUp(() {
        temporary = Directory.systemTemp.createTempSync('prompt_pictures');
        drafts = PromptDrafts('${temporary.path}/prompt-drafts');
        folder = '${temporary.path}/prompt-paste';
      });
      tearDown(() => temporary.deleteSync(recursive: true));

      /// The host writes [name] into the folder of pastes at Command-V,
      /// or refuses the write ([unwritten]), or refuses a picture too large
      /// keeping its copy as [name] ([tooLarge]).
      String clipboard(
        WidgetTester tester, {
        String name = 'paste-1.png',
        bool unwritten = false,
        bool tooLarge = false,
      }) {
        final path = '$folder/$name';
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel(NativeControl.channelName),
          (call) async {
            switch (call.method) {
              case 'clipboardFiles':
                return <String>[];
              case 'clipboardImageToFile':
                if (unwritten) {
                  throw PlatformException(code: ClipboardImageUnwritten.code);
                }
                File(path)
                  ..createSync(recursive: true)
                  ..writeAsBytesSync(_onePixel);
                if (tooLarge) {
                  throw PlatformException(
                    code: ClipboardImageTooLarge.code,
                    details: path,
                  );
                }
                return path;
            }
            return null;
          },
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(
            const MethodChannel(NativeControl.channelName),
            null,
          ),
        );
        return path;
      }

      Future<void> commandV(WidgetTester tester) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        await tester.pump();
      }

      /// The copy the host kept of a picture refused goes as the offer to
      /// make it smaller goes (review of task 416, round 2).
      testWidgets('the copy the host kept of a picture refused goes with '
          'the offer', (tester) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        await tester.enterText(field, 'смотри');
        final first = clipboard(tester, name: 'refused-1.png', tooLarge: true);
        await commandV(tester);
        expect(File(first).existsSync(), isTrue);

        final second = clipboard(tester, name: 'refused-2.png', tooLarge: true);
        await commandV(tester);
        expect(File(first).existsSync(), isFalse, reason: 'refused again');
        expect(File(second).existsSync(), isTrue);

        await tester.enterText(field, 'смотри сюда');
        await tester.pump();
        expect(File(second).existsSync(), isFalse, reason: 'the words changed');
      });

      testWidgets('on Linux Control-V puts the picture over the words, and '
          'Meta-V does not', (tester) async {
        debugKeysSystem = PlacesSystem.linux;
        addTearDown(() => debugKeysSystem = null);
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        clipboard(tester);
        await tester.enterText(field, 'что тут не так?');
        await commandV(tester);
        expect(thumb, findsNothing, reason: "Plasma's clipboard history");

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.pump();
        expect(thumb, findsOneWidget);
        expect(written(tester), 'что тут не так?');
      });

      testWidgets('Command-V puts a picture over the words; Enter sends it '
          'before them, a picture alone too', (tester) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        final shot = clipboard(tester);
        await tester.enterText(field, 'что тут не так?');
        await commandV(tester);
        expect(thumb, findsOneWidget);
        expect(written(tester), 'что тут не так?');

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(heldSendDelay);
        expect(sent, ['что тут не так?']);
        expect(sentImages, [
          [shot],
        ]);
        expect(thumb, findsNothing);
        expect(written(tester), isEmpty);
        expect(File(shot).existsSync(), isTrue, reason: 'codex reads it later');

        final alone = clipboard(tester, name: 'paste-2.png');
        await commandV(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(heldSendDelay);
        expect(sent.last, isEmpty);
        expect(sentImages.last, [alone]);
      });

      testWidgets('a prompt the console never types comes back with its '
          'pictures; the × lets one go', (tester) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        clipboard(tester);
        await commandV(tester);
        final kept = clipboard(tester, name: 'paste-2.png');
        await commandV(tester);
        expect(second, findsOneWidget);
        await tester.enterText(field, 'сравни');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(heldSendDelay);
        expect(thumb, findsNothing);

        drops.single();
        await tester.pump();
        expect(written(tester), 'сравни');
        expect(second, findsOneWidget);
        expect(refused, findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('conversation-prompt-pictures-remove-0')),
        );
        await tester.pump();
        expect(second, findsNothing);
        expect(thumb, findsOneWidget);
        expect(conversationPromptDrafts[session.id]?.images, [kept]);
      });

      // The review of task 346: no words to change, and the line stood over
      // the empty field for good.
      testWidgets('a picture alone, dropped for a question and sent again or '
          'let go, leaves no refusal', (tester) async {
        chosenWays.offerPrompt(
          session.id,
          bound,
          asks: () =>
              () => true,
        );
        final asked = find.text(words.conversationPromptAsks);
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        final path = clipboard(tester);
        await commandV(tester);
        Future<void> refuse() async {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump(heldSendDelay);
          drops.last();
          await tester.pump();
          expect(sentImages.last, [path]);
          expect(thumb, findsOneWidget);
          expect(asked, findsOneWidget);
        }

        await refuse();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(heldSendDelay);
        await tester.pump();
        expect(sentImages, hasLength(2));
        expect(thumb, findsNothing);
        expect(asked, findsNothing);

        drops.last();
        await tester.pump();
        expect(asked, findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('conversation-prompt-pictures-remove-0')),
        );
        await tester.pump();
        expect(thumb, findsNothing);
        expect(asked, findsNothing);
      });

      testWidgets('a picture the disk refused is said, and no text goes in', (
        tester,
      ) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        clipboard(tester, unwritten: true);
        await commandV(tester);
        expect(
          find.byKey(const ValueKey('conversation-prompt-image-unwritten')),
          findsOneWidget,
        );
        expect(thumb, findsNothing);
        expect(written(tester), isEmpty);
      });

      testWidgets('the field takes what another put into its draft: a '
          'prompt come back to a field gone', (tester) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        final shot = clipboard(tester);
        await commandV(tester);
        await tester.enterText(field, 'почини');
        await tester.pump();

        conversationPromptDrafts.put(
          session.id,
          PromptDraft.atEnd('вернулось\nпочини', images: [shot]),
        );
        await tester.pump();
        expect(written(tester), 'вернулось\nпочини');
        expect(thumb, findsOneWidget);
        await tester.enterText(field, 'вернулось\nпочини!');
        await tester.pump();
        expect(
          conversationPromptDrafts[session.id],
          PromptDraft.atEnd('вернулось\nпочини!', images: [shot]),
        );
      });

      testWidgets('pictures stay with the draft over a restart', (
        tester,
      ) async {
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: drafts,
        );
        await tester.pump();
        final shot = clipboard(tester);
        await commandV(tester);
        conversationPromptDrafts.saveTo(drafts);
        await tester.pumpWidget(const SizedBox());
        conversationPromptDrafts.clear();
        await show(
          tester,
          place: over,
          consoleKeys: keys,
          promptDrafts: PromptDrafts(drafts.directory),
        );
        await tester.pump();
        expect(thumb, findsOneWidget);
        expect(drafts.of(session.id)?.images, [shot]);
      });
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
        await tester.pump(heldSendDelay);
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
        await tester.pump(heldSendDelay);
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

  // «Беседу хранить всегда на диске» (the owner's task 296, 2026-12-13):
  // the first show no longer says what History is nor asks where it keeps
  // the conversations, and the owner's place is all it sends.
  testWidgets('the first show asks nothing', (tester) async {
    final told = await show(tester);
    await tester.tap(historyTab);
    await tester.pumpAndSettle();
    expect(drawer, findsOneWidget);
    expect(find.byType(AppDialog, skipOffstage: false), findsNothing);
    expect(told.single, const HistoryDrawerPlace(full: true));
  });

  // Task 405: a picture of a prompt opens beside the console, as a task's
  // feed opens one.
  testWidgets('a picture of a prompt pressed opens beside the console', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('pictures-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final path = '${folder.path}/red.png';
    File(path).writeAsBytesSync(_png);
    final opened = <String>[];
    await show(
      tester,
      place: const HistoryDrawerPlace(full: true),
      onOpenFile: opened.add,
      page: [
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: '[Image #1] вот',
          at: DateTime.utc(2026, 12, 21, 10),
          pictures: [path],
        ),
      ],
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('conversation-image-0-red.png')),
    );
    expect(opened, [path]);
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
    List<ConversationEntry>? entries,
    Brightness brightness = Brightness.light,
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
        theme: ThemeData(brightness: brightness),
        home: Material(
          child: StatefulBuilder(
            builder: (context, setState) => HistoryDrawer(
              session: row ?? session,
              place: current,
              onPlace: (next) {
                told.add(next);
                setState(() => current = next);
              },
              read: (_) async => entries ?? said,
              links: links,
              onConversationPlace: places.add,
              // Over the whole agent, the filters on its page.
              child: const HistoryUnder(
                child: SizedBox.expand(key: Key('filters-console')),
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
  // фильтров, нижнюю линию убери» (2026-11-28) stood them on a line again,
  // in a row of their own in History's header from 2026-12-04; «переверни
  // вкладки верх ногами, что бы они были направлены в беседу. пустую
  // строку для этого не надо. пусть накладываются на текст беседы» (the
  // owner's task 225, 2026-12-08) hangs them over its page.
  testWidgets('the filters hang from the top of the page over its text, at '
      'its right end, round at the bottom', (tester) async {
    await show(
      tester,
      const HistoryDrawerPlace(full: true),
      entries: [
        for (var at = 0; at < 60; at++)
          entry(ConversationEntryKind.answer, 'ответ $at', at),
      ],
    );
    final whole = tester.getRect(filters);
    final drawer = find.byKey(const Key('history-drawer'));
    final page = tester.getRect(drawer);
    expect(find.descendant(of: drawer, matching: filters), findsOneWidget);
    expect(whole.top, page.top, reason: "from the page's top edge");
    expect(
      whole.right,
      page.right - DrawerLine.inset,
      reason: "as far in as the terminal's handle under it",
    );
    // Over the text, no row of their own: the grid goes on under them.
    final grid = find.byType(MdGridView);
    expect(tester.getRect(grid).top, page.top);
    // At the page's start its blank line over the first entry is room
    // enough for them: the first line is not under them.
    final cell = tester.state<MdGridViewState>(grid).textBottom!.cell;
    expect(
      tester.widget<MdGridView>(grid).startLines * cell.height,
      greaterThanOrEqualTo(whole.height),
    );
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
        const BorderRadius.vertical(bottom: Radius.circular(5)),
        reason: 'round at the bottom, turned to the page',
      );
    }
  });

  // The chosen one of a piece with the line they hang from, on the
  // header's ground as the line is, not on the page's they hang over; in
  // either theme: the dark one went unchecked (the review of the owner's
  // task 225).
  for (final brightness in Brightness.values) {
    testWidgets('the chosen filter and the line under the header are one '
        "colour, on the header's ground (${brightness.name})", (tester) async {
      await show(
        tester,
        const HistoryDrawerPlace(full: true),
        brightness: brightness,
      );
      final line = DrawerChoice.lineOf(
        drawerLineColours(brightness, historyPaint),
        panelGround(brightness),
      );
      expect(tester.widget<HistorySlot>(find.byType(HistorySlot)).rule, line);
      Color? fill(String filter) => tester
          .widget<Container>(
            find.descendant(
              of: find.byKey(Key('history-filter-$filter')),
              matching: find.byType(Container),
            ),
          )
          .color;
      expect(fill('all'), line);
      // The others' fill mixed into the header's ground: the chosen one's,
      // solid, takes nothing of it.
      expect(
        fill('tasks'),
        Color.lerp(panelGround(brightness), line, DrawerChoice.paleFill),
      );
    });
  }

  // The find bar's buttons stand at the same end.
  testWidgets('the find bar open at the top of the page, the filters hang '
      "from under it; over a short page's text, from the top", (tester) async {
    Future<void> finding(List<ConversationEntry>? entries) async {
      await show(
        tester,
        const HistoryDrawerPlace(full: true),
        entries: entries,
      );
      tester.state<MdGridViewState>(find.byType(MdGridView)).openFind();
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump();
      }
    }

    final bar = find.byKey(const ValueKey('markdown-find'));
    final page = find.byKey(const Key('history-drawer'));
    await finding([
      for (var at = 0; at < 60; at++)
        entry(ConversationEntryKind.answer, 'ответ $at', at),
    ]);
    expect(tester.getRect(bar).top, tester.getRect(page).top);
    expect(tester.getRect(filters).top, tester.getRect(bar).bottom);
    // Closed, back to the top.
    await tester.tap(find.byTooltip('Закрыть Esc'));
    await tester.pump();
    await tester.pump();
    expect(bar, findsNothing);
    expect(tester.getRect(filters).top, tester.getRect(page).top);

    // A short page rests on the bottom, its bar over its text.
    await tester.pumpWidget(const SizedBox());
    await finding(null);
    expect(
      tester.getRect(bar).top,
      greaterThan(tester.getRect(filters).bottom),
    );
    expect(tester.getRect(filters).top, tester.getRect(page).top);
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

  // The review of the owner's task 225: the find bar said «1 из 1» for a
  // match the filters hid, its line at the top of the text in sight.
  group('a match found under the filters', () {
    const word = 'мишень';

    /// A long page whose 31st entry ends in [word] after [before] words:
    /// 45 stand it under the filters, at the line's right end, 20 at its
    /// left, clear of them. [apart], on a paragraph of its own under the
    /// entry's first line, clear of the entry's time.
    Future<void> showWith(
      WidgetTester tester,
      int before, {
      bool apart = false,
    }) async {
      await show(
        tester,
        const HistoryDrawerPlace(full: true),
        entries: [
          for (var at = 0; at < 30; at++)
            entry(ConversationEntryKind.answer, 'ответ $at', at),
          entry(
            ConversationEntryKind.answer,
            '${apart ? 'да\n\n' : ''}'
            '${List.filled(before, 'да').join(' ')} $word',
            30,
          ),
          for (var at = 31; at < 60; at++)
            entry(ConversationEntryKind.answer, 'ответ $at', at),
        ],
      );
    }

    /// Where [word] stands on the screen.
    Rect wordRect(WidgetTester tester) {
      final grid = find.byType(MdGridView);
      final state = tester.state<MdGridViewState>(grid);
      final render = mdGridUnder(tester, grid);
      final at = tester.widget<MdGridView>(grid).text.indexOf(word);
      final cell = render.cellSize.height;
      final top =
          render.localToGlobal(Offset.zero).dy +
          render.mdLayout!.lineNear(at) * cell -
          render.viewTop;
      final across = state.wordsAcross(
        Offset(0, top + cell / 2),
        at,
        at + word.length,
      )!;
      return Rect.fromLTRB(across.left, top, across.right, top + cell);
    }

    /// The find bar open, [word]'s line at the top of the text under it,
    /// [word] written in the bar; [before] done before it is written.
    Future<void> seek(
      WidgetTester tester, {
      Future<void> Function()? before,
    }) async {
      final grid = find.byType(MdGridView);
      final state = tester.state<MdGridViewState>(grid)..openFind();
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump();
      }
      final render = mdGridUnder(tester, grid);
      final at = tester.widget<MdGridView>(grid).text.indexOf(word);
      state.scrollTo(render.mdLayout!.lineNear(at) * render.cellSize.height);
      await tester.pump();
      await tester.pump();
      expect(
        wordRect(tester).top,
        render.localToGlobal(Offset.zero).dy,
        reason: "its line at the top of the text's view",
      );
      await before?.call();
      await tester.enterText(
        find.byKey(const ValueKey('markdown-find-field')),
        word,
      );
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump();
      }
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('markdown-find-count')))
            .data,
        '1 из 1',
      );
    }

    testWidgets('at the right end of the top line, under them, the page '
        'brings it out', (tester) async {
      await showWith(tester, 45);
      await seek(tester);
      final shown = wordRect(tester);
      final over = tester.getRect(filters);
      expect(shown.overlaps(over), isFalse, reason: 'out from under them');
      expect(shown.top, greaterThanOrEqualTo(over.bottom));
      expect(
        shown.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(MdGridView)).bottom),
        reason: 'in sight',
      );
    });

    testWidgets('at the left end of the top line, clear of them, the page '
        'stays', (tester) async {
      await showWith(tester, 20);
      await seek(tester);
      final shown = wordRect(tester);
      expect(shown.overlaps(tester.getRect(filters)), isFalse);
      expect(
        shown.top,
        mdGridUnder(
          tester,
          find.byType(MdGridView),
        ).localToGlobal(Offset.zero).dy,
        reason: 'still on the top line',
      );
    });

    // The review of task 225, round 2: the filters went left with the
    // window narrowed, what the grid was told they hide stayed where it
    // was, and a match under them showed «1 из 1» with nothing in sight.
    testWidgets('clear of them, then under them in a narrowed window, the '
        'page brings it out', (tester) async {
      // A line short enough not to wrap in either width: no scroll, no
      // count of the lines tells the page the window changed.
      await showWith(tester, 11, apart: true);
      await seek(
        tester,
        before: () async {
          expect(wordRect(tester).overlaps(tester.getRect(filters)), isFalse);
          // A layout after the scroll, as the page's next frame gives it:
          // the scroll's metrics are told then, not with the narrowing.
          mdGridUnder(tester, find.byType(MdGridView)).markNeedsLayout();
          await tester.pump();
          await tester.pump();
          final top = wordRect(tester).top;
          tester.view.physicalSize = const Size(
            600,
            600 + DrawerLine.thickness,
          );
          for (var frame = 0; frame < 3; frame++) {
            await tester.pump();
          }
          expect(
            wordRect(tester).top,
            top,
            reason: 'neither wrapped nor moved',
          );
          expect(
            wordRect(tester).overlaps(tester.getRect(filters)),
            isTrue,
            reason: 'under them now',
          );
        },
      );
      final shown = wordRect(tester);
      final over = tester.getRect(filters);
      expect(shown.overlaps(over), isFalse, reason: 'out from under them');
      expect(
        shown.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(MdGridView)).bottom),
        reason: 'in sight',
      );
    });

    // The review of task 225, round 3: the match found clear of them, the
    // window narrowed, the filters came over it after the page had laid it
    // out: «1 из 1» with nothing in sight, settled or not.
    testWidgets('found clear of them, then under them as the window '
        'narrows, the page brings it out', (tester) async {
      await showWith(tester, 11, apart: true);
      await seek(tester);
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final top = wordRect(tester).top;
      expect(top, render.localToGlobal(Offset.zero).dy, reason: 'top line');
      expect(wordRect(tester).overlaps(tester.getRect(filters)), isFalse);
      tester.view.physicalSize = const Size(600, 600 + DrawerLine.thickness);
      await tester.pump();
      expect(wordRect(tester).top, top, reason: 'neither wrapped nor moved');
      expect(
        wordRect(tester).overlaps(tester.getRect(filters)),
        isTrue,
        reason: 'under them now',
      );
      await tester.pumpAndSettle();
      final shown = wordRect(tester);
      final over = tester.getRect(filters);
      expect(shown.overlaps(over), isFalse, reason: 'out from under them');
      expect(
        shown.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(MdGridView)).bottom),
        reason: 'in sight',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('markdown-find-count')))
            .data,
        '1 из 1',
      );
    });

    // The review of task 225, round 3: the words written in the frame the
    // window narrowed in, the page looked for the filters where they had
    // stood.
    testWidgets('written as the window narrows, under them, the page brings '
        'it out', (tester) async {
      await showWith(tester, 11, apart: true);
      final grid = find.byType(MdGridView);
      final state = tester.state<MdGridViewState>(grid)..openFind();
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump();
      }
      final render = mdGridUnder(tester, grid);
      final at = tester.widget<MdGridView>(grid).text.indexOf(word);
      state.scrollTo(render.mdLayout!.lineNear(at) * render.cellSize.height);
      await tester.pump();
      // A layout after the scroll, as the page's next frame gives it.
      render.markNeedsLayout();
      await tester.pump();
      await tester.pump();
      final field = find.byKey(const ValueKey('markdown-find-field'));
      await tester.showKeyboard(field);
      final top = wordRect(tester).top;
      expect(top, render.localToGlobal(Offset.zero).dy, reason: 'top line');
      expect(wordRect(tester).overlaps(tester.getRect(filters)), isFalse);
      // The width and the words in one frame.
      tester.view.physicalSize = const Size(600, 600 + DrawerLine.thickness);
      tester.testTextInput.enterText(word);
      await tester.pump();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('markdown-find-count')))
            .data,
        '1 из 1',
      );
      expect(wordRect(tester).top, top, reason: 'neither wrapped nor moved');
      expect(
        wordRect(tester).overlaps(tester.getRect(filters)),
        isTrue,
        reason: 'under them in that frame',
      );
      await tester.pumpAndSettle();
      final shown = wordRect(tester);
      expect(
        shown.overlaps(tester.getRect(filters)),
        isFalse,
        reason: 'out from under them',
      );
      expect(
        shown.bottom,
        lessThanOrEqualTo(tester.getRect(grid).bottom),
        reason: 'in sight',
      );
    });

    // The review of task 225, round 2: a third down a low page, under a
    // raised terminal, was still under them.
    testWidgets('at the right end of the top line of a low page, under '
        'them, the page brings it out', (tester) async {
      await showWith(tester, 45);
      // Two lines of text under the find bar.
      tester.view.physicalSize = const Size(800, 105 + DrawerLine.thickness);
      await tester.pump();
      await tester.pump();
      await seek(tester);
      final render = mdGridUnder(tester, find.byType(MdGridView));
      expect(render.size.height, lessThan(3 * render.cellSize.height));
      final shown = wordRect(tester);
      final over = tester.getRect(filters);
      expect(shown.overlaps(over), isFalse, reason: 'out from under them');
      expect(shown.top, greaterThanOrEqualTo(over.bottom));
      expect(
        shown.bottom,
        lessThanOrEqualTo(
          render.localToGlobal(Offset.zero).dy + render.size.height,
        ),
        reason: 'in sight',
      );
    });
  });

  // The review of the owner's task 225: the filters over the page took the
  // wheel and the trackpad from it, «над вкладками не работает колесо
  // прокрутки». A press stays theirs.
  for (final device in [PointerDeviceKind.mouse, PointerDeviceKind.trackpad]) {
    testWidgets('a ${device.name} over the filters scrolls the page under '
        'them', (tester) async {
      await show(
        tester,
        const HistoryDrawerPlace(full: true),
        entries: [
          for (var at = 0; at < 60; at++)
            entry(ConversationEntryKind.answer, 'ответ $at', at),
        ],
      );
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final was = render.viewTop;
      final at = tester.getCenter(
        find.byKey(const Key('history-filter-tasks')),
      );
      if (device == PointerDeviceKind.mouse) {
        final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
        await tester.sendEventToBinding(wheel.scroll(const Offset(0, -240)));
      } else {
        final pad = TestPointer(2, PointerDeviceKind.trackpad);
        await tester.sendEventToBinding(pad.panZoomStart(at));
        for (var step = 1; step <= 6; step++) {
          await tester.sendEventToBinding(
            pad.panZoomUpdate(at, pan: Offset(0, 40.0 * step)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.sendEventToBinding(pad.panZoomEnd());
      }
      await tester.pumpAndSettle();
      expect(render.viewTop, lessThan(was - 100), reason: 'up the page');
      expect(
        tester
            .widget<Text>(find.byKey(const Key('history-filter-chosen')))
            .data,
        'Всё',
        reason: 'no filter chosen by it',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  // The filters hang over the page's first line: «пусть накладываются на
  // текст беседы» (the owner's task 225, 2026-12-08). An entry brought to
  // the top stands on its second, under them, as the first entry at the
  // page's start.
  group('an entry brought to the top of a long page', () {
    final long = [
      for (var at = 0; at < 30; at++)
        entry(ConversationEntryKind.answer, 'ответ $at', at),
      entry(ConversationEntryKind.task, 'задача', 30),
      for (var at = 31; at < 60; at++)
        entry(ConversationEntryKind.answer, 'ответ $at', at),
      entry(ConversationEntryKind.now, 'сейчас', 60),
    ];
    final whole = conversationPage(long, time: (_) => '');
    final grid = find.byType(MdGridView);

    /// How far down the view the line of [source] stands, in lines.
    double linesDown(WidgetTester tester, int source) {
      final map = tester.state<MdGridViewState>(grid).map([source])!;
      final cell = mdGridUnder(tester, grid).cellSize.height;
      return (map.at.single! - map.top) / cell;
    }

    /// A click on the filtered page's entry starting at [source].
    Future<void> click(WidgetTester tester, int source) async {
      final down = linesDown(tester, source);
      final cell = mdGridUnder(tester, grid).cellSize.height;
      final rect = tester.getRect(grid);
      await tester.tapAt(
        Offset(rect.center.dx, rect.top + (down + 0.5) * cell),
        kind: PointerDeviceKind.mouse,
      );
      // The click waits out a double click's wait, none here; the page
      // brings the entry up a few frames running.
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump();
      }
    }

    testWidgets('from a filtered page: on its second line', (tester) async {
      final (told, _) = await show(
        tester,
        const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
        entries: long,
      );
      final tasks = conversationPage([long[30], long[60]], time: (_) => '');
      await click(tester, tasks.frames.first.start);
      expect(told.last.filter, HistoryFilter.all);
      expect(linesDown(tester, whole.frames[30].start), 1);
    });

    testWidgets("the summary's task: on its second line", (tester) async {
      await show(tester, const HistoryDrawerPlace(full: true), entries: long);
      tester.widget<HistorySlot>(find.byType(HistorySlot)).show!(
        ConversationShow.task,
      );
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump();
      }
      expect(linesDown(tester, whole.frames[30].start), 1);
    });

    // The review of the owner's task 225: the bar's height taken off as
    // well stood it that much lower, the text's view already under the bar.
    testWidgets("the summary's task, the find bar open: on the second line "
        'of the text under the bar, under the filters', (tester) async {
      await show(tester, const HistoryDrawerPlace(full: true), entries: long);
      tester.state<MdGridViewState>(grid).openFind();
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump();
      }
      tester.widget<HistorySlot>(find.byType(HistorySlot)).show!(
        ConversationShow.task,
      );
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump();
      }
      expect(find.byKey(const ValueKey('markdown-find')), findsOneWidget);
      expect(linesDown(tester, whole.frames[30].start), 1);
      final render = mdGridUnder(tester, grid);
      expect(
        tester.getRect(filters).top,
        render.localToGlobal(Offset.zero).dy,
        reason: 'the filters over the line above it, the first in sight',
      );
    });

    testWidgets("one near the page's end: the page at its end, the entry "
        'in sight', (tester) async {
      await show(
        tester,
        const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
        entries: long,
      );
      final tasks = conversationPage([long[30], long[60]], time: (_) => '');
      await click(tester, tasks.frames.last.start);
      final map = tester.state<MdGridViewState>(grid).map([
        whole.frames[60].start,
      ])!;
      expect(map.top, moreOrLessEquals(map.whole - map.view));
      expect(map.at.single!, greaterThan(map.top));
      expect(map.at.single!, lessThan(map.top + map.view));
    });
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

  // The owner's word on the proposal of task 208 (2026-12-08): «продолжи»
  // and «повтори» after an error «и в поле под консолью»: with History's
  // tab not shown no page reads the conversation, the drawer does.
  testWidgets('with its tab not shown, History gives the field under the '
      "console the window's ways under the error the turn ended on, in the "
      "window's language; none once the owner's prompt came, nor on its tab", (
    tester,
  ) async {
    final failed = [
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: 'собери',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.failure,
        text: 'API Error: Overloaded.',
        at: DateTime.utc(2026, 11, 12, 10, 1),
      ),
    ];
    var said = failed;
    WindowWays? given;
    AgentSession row(int length) => AgentSession.fromJson({
      ...agentSessionJson(id: 'drawer-208', state: 'idleInferred'),
      'conversation': {'key': 'claude:failed', 'length': length},
    });
    Future<void> pump(AgentSession session, {bool full = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: HistoryDrawer(
              session: session,
              place: HistoryDrawerPlace(full: full),
              onPlace: (_) {},
              read: (_) async => said,
              links: links,
              child: Builder(
                builder: (context) {
                  given = HistorySlot.maybeOf(context)?.windowWays;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(row(2));
    expect(given?.at, failed[1].at);
    expect(given?.ways, ['продолжи', 'повтори']);
    expect(given?.recommended, ['продолжи']);

    await pump(row(2), full: true);
    expect(given, isNull, reason: 'the page has them on its tab');
    await pump(row(2));
    expect(given?.ways, ['продолжи', 'повтори']);

    said = [
      ...failed,
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: 'продолжи',
        at: DateTime.utc(2026, 11, 12, 10, 2),
      ),
    ];
    await pump(row(3));
    expect(given, isNull);
  });

  // The review of task 208, round 4, finding 1: `/resume` takes the row to
  // another conversation, its id the same, and the ways under the error of
  // the one before stood while the other was read, sent to it at a click.
  testWidgets("the window's ways of a conversation go as the row goes to "
      'another, while it is read and when its read comes back with nothing', (
    tester,
  ) async {
    final failed = [
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: 'собери',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.failure,
        text: 'API Error: Overloaded.',
        at: DateTime.utc(2026, 11, 12, 10, 1),
      ),
    ];
    final reads = <String, Completer<List<ConversationEntry>?>>{};
    WindowWays? given;
    AgentSession row(String key) => AgentSession.fromJson({
      ...agentSessionJson(id: 'drawer-resume', state: 'idleInferred'),
      'conversation': {'key': key, 'length': 2},
    });
    Future<void> pump(AgentSession session) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: HistoryDrawer(
              session: session,
              place: const HistoryDrawerPlace(),
              onPlace: (_) {},
              read: (key) => (reads[key] = Completer()).future,
              links: links,
              child: Builder(
                builder: (context) {
                  given = HistorySlot.maybeOf(context)?.windowWays;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pump(row('claude:failed'));
    reads['claude:failed']!.complete(failed);
    await tester.pumpAndSettle();
    expect(given?.at, failed[1].at);

    await pump(row('claude:resumed'));
    expect(given, isNull, reason: 'the other conversation is being read');
    reads['claude:resumed']!.complete(null);
    await tester.pumpAndSettle();
    expect(given, isNull, reason: 'its read came back with nothing');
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

final class _Offers extends ChangeNotifier implements SessionOffers {
  _Offers(this.offers);

  @override
  final List<SessionOffer> offers;

  @override
  bool get known => true;

  @override
  Object? get session => null;

  @override
  Future<String?> decide(
    SessionOffer offer,
    TrackerOfferDecision decision,
  ) async => null;

  @override
  Future<String?> answer(SessionOffer offer, int? option, String said) async =>
      null;

  @override
  Future<bool>? acceptFirst(
    BuildContext context,
    SessionOffer offer,
    TrackerChange change,
  ) => null;

  @override
  Future<String?> accept(SessionOffer offer, TrackerChange change) async =>
      null;

  @override
  Future<String?> decideEdit(
    SessionOffer offer,
    TrackerEditDecision decision,
  ) async => null;

  @override
  TrackerAnswerTyped typed(SessionOffer offer) =>
      TrackerAnswerTyped(changes: this, read: () => '', keep: (_) {});

  @override
  void open(String project, TrackerRef item) {}
}

/// A PNG of one pixel: a picture pasted.
final _onePixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// A picture of a pixel.
const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00, //
  0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82, //
];
