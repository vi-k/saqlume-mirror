import 'dart:async';
import 'dart:io';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_caret.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/picker_card.dart';
import 'package:saqlume/console/picker_drafts.dart';
import 'package:saqlume/console/prompt_rule.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/pending_picker.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_feed.dart'
    show TrackerActionWord, trackerLitGround;
import 'package:saqlume/window/saqlume_window.dart' show SaqlumeWindow;

import '../support/snapshot_fixtures.dart';

void main() {
  final since = DateTime.utc(2026, 12, 2, 11);
  const colour = PickerQuestion(
    question: 'Which colour?',
    header: 'Colour',
    options: [
      PickerOption(label: 'Red', description: 'Warm'),
      PickerOption(label: 'Green'),
      PickerOption(label: 'Blue'),
    ],
  );
  const size = PickerQuestion(
    question: 'Which size?',
    options: [
      PickerOption(label: 'S'),
      PickerOption(label: 'L'),
    ],
  );

  Future<List<List<String>>> show(
    WidgetTester tester,
    List<PickerQuestion> questions, {
    bool? taken = true,
    Future<bool?>? answered,
    PickerDrafts? drafts,
    String id = 'p1',
    Widget? beside,
    PickerKeys? keys,
  }) async {
    final sent = <List<String>>[];
    // Keyed by the picker, as the Conversation keys it.
    final card = PickerCard(
      key: ValueKey(id),
      picker: PendingPicker(
        id: id,
        sessionId: 's1',
        since: since,
        questions: questions,
      ),
      drafts: drafts,
      keys: keys,
      onAnswer: (answers) async {
        sent.add(answers);
        if (answered != null) return answered;
        return taken;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Column(
            children: [
              Expanded(child: SingleChildScrollView(child: card)),
              ?beside,
            ],
          ),
        ),
      ),
    );
    return sent;
  }

  Finder option(int question, int at) =>
      find.byKey(ValueKey('picker-option-$question-$at'));
  final answer = find.byKey(const ValueKey('picker-answer'));
  Finder tab(Object at) => find.byKey(ValueKey('picker-tab-$at'));
  bool answerable(WidgetTester tester) =>
      tester.widget<TrackerActionWord>(answer).onPressed != null;

  testWidgets('one question of one option: a click answers it', (tester) async {
    final sent = await show(tester, [colour]);
    expect(find.text('Colour'), findsOneWidget);
    expect(find.text('Warm'), findsOneWidget);
    expect(answer, findsNothing);
    await tester.tap(option(0, 2));
    await tester.pump();
    expect(sent, [
      ['Blue'],
    ]);
    // Sent, it stands quiet and takes no second answer.
    await tester.tap(option(0, 0), warnIfMissed: false);
    await tester.pump();
    expect(sent, hasLength(1));
    expect(find.byKey(const ValueKey('picker-card')), findsOneWidget);
  });

  // «пикер беседы надо сделать похожим на пикер Claude. сейчас у нас
  // показываются все вопросы сразу, а в claude они идут вкладками» (the
  // owner's task 74, 2026-12-03).
  testWidgets('several questions: a tab each and Send, one question shown, '
      'an option chosen going on to the next', (tester) async {
    final sent = await show(tester, [colour, size]);
    String words(Object at) => tester
        .widgetList<Text>(
          find.descendant(of: tab(at), matching: find.byType(Text)),
        )
        .map((text) => text.data)
        .join();
    expect(words(0), '☐ Colour');
    expect(words(1), '☐ Вопрос 2', reason: 'no header, its number');
    expect(words('send'), '✔ Отправить');
    expect(option(0, 0), findsOneWidget);
    expect(option(1, 0), findsNothing, reason: 'one question at a time');
    expect(answer, findsNothing);

    await tester.tap(option(0, 1));
    await tester.pump();
    expect(words(0), '☒ Colour');
    expect(option(0, 0), findsNothing);
    expect(option(1, 0), findsOneWidget, reason: 'on to the next');
    await tester.tap(tab(0));
    await tester.pump();
    expect(option(0, 0), findsOneWidget, reason: 'back by its tab');
    await tester.tap(tab('send'));
    await tester.pump();
    expect(answerable(tester), isFalse, reason: 'the size has no answer');
    // «краткий вопрос: ответ» a line each (task 209).
    expect(find.text('Colour: Green', findRichText: true), findsOneWidget);
    expect(
      find.text('Which size?: ответа пока нет', findRichText: true),
      findsOneWidget,
    );

    await tester.tap(tab(1));
    await tester.pump();
    await tester.tap(option(1, 1));
    await tester.pump();
    expect(answer, findsOneWidget, reason: 'on to Send, the last');
    expect(find.text('Which size?: L', findRichText: true), findsOneWidget);
    expect(sent, isEmpty);
    await tester.tap(answer);
    await tester.pump();
    expect(sent, [
      ['Green', 'L'],
    ]);
  });

  // As Claude Code's own picker: the keys go on with the questions, and
  // Enter on Send answers.
  testWidgets('of several, the own words of one go on to the next by '
      'Enter, the keys with them, and Enter on Send answers', (tester) async {
    final sent = await show(tester, [colour, size]);
    Finder own(int at) => find.byKey(ValueKey('picker-own-$at'));
    bool keys(int at) =>
        tester.widget<TextField>(own(at)).focusNode!.hasPrimaryFocus;
    await tester.enterText(own(0), 'Teal');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(option(1, 0), findsOneWidget);
    expect(own(0), findsNothing);
    // The keys on the next one's item the pointer is on: its first option.
    expect(_keysOn(), 'picker-list', reason: "the keys on the next one's");

    // Enter with no words in a field stays.
    await tester.tap(own(1));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(option(1, 0), findsOneWidget);
    expect(keys(1), isTrue);

    await tester.enterText(own(1), 'XL');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(answer, findsOneWidget, reason: 'on to Send, the last');
    expect(sent, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sent, [
      ['Teal', 'XL'],
    ]);
  });

  testWidgets('of several, a tab chosen with the keys in a field gives them '
      "to its question's field; Enter on Send with one unanswered goes "
      'there', (tester) async {
    final sent = await show(tester, [colour, size]);
    Finder own(int at) => find.byKey(ValueKey('picker-own-$at'));
    bool keys(int at) =>
        tester.widget<TextField>(own(at)).focusNode!.hasPrimaryFocus;
    await tester.tap(own(0));
    await tester.pump();
    expect(keys(0), isTrue);
    await tester.tap(tab(1));
    await tester.pump();
    // On the item its pointer is on: its first option.
    expect(_keysOn(), 'picker-list', reason: 'the keys with the tab chosen');

    await tester.tap(tab('send'));
    await tester.pump();
    expect(_keysOn(), 'picker-send');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sent, isEmpty, reason: 'no answer to either yet');
    expect(option(0, 0), findsOneWidget, reason: 'the first unanswered');
    // Its pointer stayed on its field.
    expect(keys(0), isTrue);

    // An option chosen goes on, the keys with it.
    await tester.tap(option(0, 2));
    await tester.pump();
    expect(option(1, 0), findsOneWidget);
    expect(_keysOn(), 'picker-list');
  });

  testWidgets('shown again, it opens at the first question with no answer, '
      'at Send with all answered', (tester) async {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    const texts = ['Which colour?', 'Which size?'];
    drafts.keep(
      's1',
      const PickerDraft(
        questions: texts,
        picked: [
          {'Green'},
          {},
        ],
        own: ['', ''],
      ),
    );
    await show(tester, [colour, size], drafts: drafts);
    await tester.pump();
    expect(option(1, 0), findsOneWidget);
    expect(option(0, 0), findsNothing);

    drafts.keep(
      's1',
      const PickerDraft(
        questions: texts,
        picked: [
          {'Green'},
          {'S'},
        ],
        own: ['', ''],
      ),
    );
    await tester.pumpWidget(const SizedBox());
    await show(tester, [colour, size], drafts: drafts, id: 'p2');
    await tester.pump();
    expect(answer, findsOneWidget);
    expect(answerable(tester), isTrue);
  });

  testWidgets('more than one option: joined in their order as the picker '
      'joins them', (tester) async {
    final sent = await show(tester, [
      const PickerQuestion(
        question: 'Which colours?',
        options: [
          PickerOption(label: 'Red'),
          PickerOption(label: 'Green'),
          PickerOption(label: 'Blue'),
        ],
        multiSelect: true,
      ),
    ]);
    await tester.tap(option(0, 2));
    await tester.tap(option(0, 0));
    await tester.tap(option(0, 1));
    await tester.tap(option(0, 1));
    await tester.pump();
    await tester.tap(answer);
    await tester.pump();
    expect(sent, [
      ['Red, Blue'],
    ]);
  });

  testWidgets('an answer of the owner\'s own, sent by Enter', (tester) async {
    final sent = await show(tester, [colour]);
    await tester.enterText(
      find.byKey(const ValueKey('picker-own-0')),
      '  Purple  ',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(sent, [
      ['Purple'],
    ]);
  });

  testWidgets('own words in place of the marks of their question', (
    tester,
  ) async {
    final sent = await show(tester, [colour, size]);
    await tester.tap(option(0, 0));
    await tester.pump();
    await tester.tap(option(1, 0));
    await tester.pump();
    await tester.tap(tab(0));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('picker-own-0')), 'Teal');
    await tester.pump();
    expect(
      find.descendant(of: option(0, 0), matching: find.text('○')),
      findsOneWidget,
      reason: 'its mark let go',
    );
    await tester.tap(tab('send'));
    await tester.pump();
    await tester.tap(answer);
    await tester.pump();
    expect(sent, [
      ['Teal', 'S'],
    ]);
  });

  testWidgets('the field has the console\'s cursor, not its own', (
    tester,
  ) async {
    await show(tester, [colour]);
    expect(find.byType(ConsoleCaret), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('picker-own-0')),
    );
    expect(field.showCursor, isFalse);
  });

  testWidgets('what is marked and typed comes back on the card shown '
      'again, the keys in its field, and goes once sent', (tester) async {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    await show(tester, [colour, size], drafts: drafts);
    await tester.tap(tab(1));
    await tester.pump();
    await tester.tap(option(1, 1));
    await tester.pump();
    await tester.tap(tab(0));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('picker-own-0')), 'Teal');
    await tester.pump();
    // The owner moved the cursor back into the words, selecting two
    // letters: «хорошо бы его вернуть на место, где он был, а не поставить
    // в конец» (2026-12-02).
    tester
        .widget<TextField>(find.byKey(const ValueKey('picker-own-0')))
        .controller!
        .selection = const TextSelection(
      baseOffset: 3,
      extentOffset: 1,
    );
    await tester.pump();

    // The window quits: Cmd-Q lets the keys go from the To Do rows, it
    // stops being the key window, and the app goes away, and Flutter parks
    // the keys on its root for each.
    SaqlumeWindow.letTheKeysGoForQuit();
    await tester.pump();
    tester.binding.handleViewFocusChanged(
      ViewFocusEvent(
        viewId: tester.view.viewId,
        state: ViewFocusState.unfocused,
        direction: ViewFocusDirection.undefined,
      ),
    );
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );

    // The window restarted, and the helper: the guard asked again, under
    // a new id.
    await tester.pumpWidget(const SizedBox());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final sent = await show(tester, [colour, size], drafts: drafts, id: 'p2');
    await tester.pump();
    // On the question whose field has the keys, not the first with no
    // answer.
    expect(find.text('Teal'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('picker-own-0')),
    );
    expect(field.focusNode!.hasFocus, isTrue);
    expect(
      field.controller!.selection,
      const TextSelection(baseOffset: 3, extentOffset: 1),
    );
    await tester.tap(tab('send'));
    await tester.pump();
    expect(answerable(tester), isTrue);
    await tester.tap(answer);
    await tester.pump();
    expect(sent, [
      ['Teal', 'L'],
    ]);
    expect(drafts.of('s1', ['Which colour?', 'Which size?']), isNull);
    // The desktop's: its focus selects all of a one-line field, and is
    // taken from the field while the app is away.
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a card given the keys back keeps them from a console coming '
      'up with it or after it', (tester) async {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    const draft = PickerDraft(
      questions: ['Which colour?'],
      picked: [{}],
      own: ['Teal'],
      focus: 0,
    );
    bool cardHasKeys() => tester
        .widget<TextField>(find.byKey(const ValueKey('picker-own-0')))
        .focusNode!
        .hasFocus;

    // The window's restart: the card and a console that asks for the keys
    // after its first frame, whatever has them, in one frame.
    drafts.keep('s1', draft);
    await show(
      tester,
      [colour],
      drafts: drafts,
      beside: const _Console(key: ValueKey('console-1'), yields: false),
    );
    await tester.pump();
    expect(cardHasKeys(), isTrue);

    // The console coming up later, as a console does over the card's keys.
    await tester.pumpWidget(const SizedBox());
    drafts.keep('s1', draft);
    await show(tester, [colour], drafts: drafts);
    await tester.pump();
    expect(cardHasKeys(), isTrue);
    expect(PickerCard.holdsKeys(), isTrue);
    await show(
      tester,
      [colour],
      drafts: drafts,
      beside: const _Console(key: ValueKey('console-2'), yields: true),
    );
    await tester.pump();
    expect(cardHasKeys(), isTrue);
  });

  test('a draft of another shape, or under a name no path takes, is not '
      'read', () {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    const draft = PickerDraft(
      questions: ['Which?'],
      picked: [
        {'Blue'},
      ],
      own: [''],
    );
    drafts.keep('s1', draft);
    expect(drafts.of('s1', ['Which?'])?.picked, [
      {'Blue'},
    ]);
    expect(drafts.of('s1', ['Which?', 'Why?']), isNull);
    expect(drafts.of('s1', ['What?']), isNull, reason: 'another question');
    drafts.keep('../p2', draft);
    expect(
      directory.parent.listSync().any((f) => f.path.endsWith('p2.json')),
      isFalse,
    );
    drafts.keep(
      's1',
      const PickerDraft(questions: ['Which?'], picked: [{}], own: ['']),
    );
    expect(
      drafts.of('s1', ['Which?']),
      isNull,
      reason: 'an empty one drops it',
    );
    // The keys in an empty field are something to come back to (codex's
    // review of 2026-12-03, finding 12).
    drafts.keep(
      's1',
      const PickerDraft(
        questions: ['Which?'],
        picked: [{}],
        own: [''],
        focus: 0,
      ),
    );
    expect(drafts.of('s1', ['Which?'])?.focus, 0);
    // A draft of marks by their place, as kept before, is no draft.
    File(
      '${directory.path}/s1.json',
    ).writeAsStringSync('{"questions":["Which?"],"picked":[[1]],"own":[""]}');
    expect(drafts.of('s1', ['Which?']), isNull);

    // The cursor in the field with the keys, kept as it was; one beyond
    // the words is no cursor, and the words stay.
    drafts.keep(
      's1',
      const PickerDraft(
        questions: ['Which?'],
        picked: [{}],
        own: ['Teal'],
        focus: 0,
        selection: (base: 4, extent: 1),
      ),
    );
    expect(drafts.of('s1', ['Which?'])?.selection, (base: 4, extent: 1));
    File('${directory.path}/s1.json').writeAsStringSync(
      '{"questions":["Which?"],"focus":0,"selection":[1,5],'
      '"picked":[[]],"own":["Teal"]}',
    );
    final beyond = drafts.of('s1', ['Which?']);
    expect(beyond?.own, ['Teal']);
    expect(beyond?.selection, isNull);
  });

  test('a draft kept more than a day before is not read: its picker is '
      'gone (codex\'s review of 2026-12-03, finding 10)', () {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    final kept = DateTime(2026, 12, 3, 12);
    drafts.keep(
      's1',
      const PickerDraft(questions: ['Which?'], picked: [{}], own: ['Teal']),
    );
    File('${directory.path}/s1.json').setLastModifiedSync(kept);
    final day = kept.add(PickerDrafts.kept);
    expect(drafts.of('s1', ['Which?'], now: day)?.own, ['Teal']);
    expect(
      drafts.of('s1', ['Which?'], now: kept.add(const Duration(hours: 23))),
      isNotNull,
    );
    expect(
      drafts.of('s1', ['Which?'], now: day.add(const Duration(minutes: 1))),
      isNull,
    );
    expect(PickerDrafts.kept, const Duration(days: 1));

    // Another draft kept sweeps it.
    drafts.keep(
      's2',
      const PickerDraft(questions: ['Which?'], picked: [{}], own: ['Red']),
      now: day.add(const Duration(minutes: 1)),
    );
    expect(File('${directory.path}/s1.json').existsSync(), isFalse);
  });

  testWidgets('a draft\'s marks come back on the options of their labels: '
      'the picker asked again may have them in another order (codex\'s '
      'review of 2026-12-03, finding 3)', (tester) async {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    Finder marked(int at, String mark) =>
        find.descendant(of: option(0, at), matching: find.text(mark));
    const reordered = PickerQuestion(
      question: 'Which colour?',
      options: [
        PickerOption(label: 'Blue'),
        PickerOption(label: 'Red'),
        PickerOption(label: 'Purple'),
      ],
    );
    drafts.keep(
      's1',
      const PickerDraft(
        questions: ['Which colour?', 'Which size?'],
        picked: [
          {'Red'},
          {'L'},
        ],
        own: ['', ''],
      ),
    );
    await show(tester, [reordered, size], drafts: drafts);
    // All answered, it opens at Send: the colour's tab shows its marks.
    await tester.tap(tab(0));
    await tester.pump();
    expect(marked(1, '●'), findsOneWidget);
    expect(marked(0, '○'), findsOneWidget);
    expect(marked(2, '○'), findsOneWidget);

    // Several marks on a question that takes one now are none of them; a
    // label no longer there marks nothing.
    await tester.pumpWidget(const SizedBox());
    drafts.keep(
      's1',
      const PickerDraft(
        questions: ['Which colour?', 'Which size?'],
        picked: [
          {'Red', 'Blue'},
          {'XL'},
        ],
        own: ['', ''],
      ),
    );
    await show(tester, [reordered, size], drafts: drafts, id: 'p2');
    await tester.tap(tab(0));
    await tester.pump();
    expect(option(0, 0), findsOneWidget);
    expect(find.text('●'), findsNothing);
    await tester.tap(tab(1));
    await tester.pump();
    expect(option(1, 0), findsOneWidget);
    expect(find.text('●'), findsNothing);
  });

  testWidgets('not sent, the card is back with its draft: no helper, or the '
      'words refused (codex\'s review of 2026-12-03, finding 4)', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    final sent = await show(
      tester,
      [colour, size],
      taken: null,
      drafts: drafts,
    );
    await tester.enterText(
      find.byKey(const ValueKey('picker-own-0')),
      'Спросить 👩‍💻',
    );
    await tester.pump();
    await tester.tap(tab(1));
    await tester.pump();
    // Chosen, on to Send.
    await tester.tap(option(1, 1));
    await tester.pump();
    await tester.tap(answer);
    await tester.pump();
    expect(sent, [
      ['Спросить 👩‍💻', 'L'],
    ]);
    expect(find.byKey(const ValueKey('picker-card')), findsOneWidget);
    expect(answerable(tester), isTrue, reason: 'it can be sent again');
    expect(drafts.of('s1', ['Which colour?', 'Which size?'])?.own, [
      'Спросить 👩‍💻',
      '',
    ]);
  });

  testWidgets('a late word of a card sent leaves the draft of the picker '
      'asked next (codex\'s review of 2026-12-03, finding 5)', (tester) async {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    final late = Completer<bool?>();
    await show(tester, [colour], answered: late.future, drafts: drafts);
    await tester.tap(option(0, 2));
    await tester.pump();
    // The session's next picker, typed into, before the first one's word.
    await show(tester, [colour], drafts: drafts, id: 'p2');
    await tester.enterText(find.byKey(const ValueKey('picker-own-0')), 'Teal');
    await tester.pump();
    late.complete(false);
    await tester.pump();
    expect(drafts.of('s1', ['Which colour?'])?.own, ['Teal']);
  });

  testWidgets('the field takes no more than the helper does', (tester) async {
    await show(tester, [colour]);
    await tester.enterText(
      find.byKey(const ValueKey('picker-own-0')),
      'я' * (PickerQuestion.longestAnswer + 1),
    );
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('picker-own-0')))
          .controller!
          .text
          .length,
      PickerQuestion.longestAnswer,
    );
  });

  testWidgets('refused, the card goes', (tester) async {
    await show(tester, [colour], taken: false);
    await tester.tap(option(0, 0));
    await tester.pump();
    expect(find.byKey(const ValueKey('picker-card')), findsNothing);
  });

  // «пикером можно будет пользоваться с клавиатуры, как пикером Claude
  // Code» (the owner's task 209, 2026-12-08), by the keys' table of its
  // design.
  group('the keys, as Claude Code\'s picker', () {
    const colours = PickerQuestion(
      question: 'Which colours?',
      header: 'Colours',
      options: [
        PickerOption(label: 'Red'),
        PickerOption(label: 'Green'),
      ],
      multiSelect: true,
    );
    Finder own(int at) => find.byKey(ValueKey('picker-own-$at'));
    Finder pointerOn(Finder item) =>
        find.descendant(of: item, matching: find.text('❯'));
    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool shift = false,
      bool meta = false,
    }) async {
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      if (meta) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      if (meta) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await tester.pump();
    }

    Future<List<List<String>>> keyed(
      WidgetTester tester,
      List<PickerQuestion> questions,
    ) async {
      final keys = PickerKeys();
      final sent = await show(tester, questions, keys: keys);
      expect(keys.take(), isTrue);
      await tester.pump();
      return sent;
    }

    testWidgets('↓ goes down the options and on into the field, ↑ back to '
        'the last option; no further than the ends', (tester) async {
      await keyed(tester, [colour, size]);
      expect(_keysOn(), 'picker-list');
      expect(pointerOn(option(0, 0)), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(pointerOn(option(0, 0)), findsOneWidget, reason: 'the first');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(pointerOn(option(0, 1)), findsOneWidget);
      expect(pointerOn(option(0, 0)), findsNothing);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      final field = tester.widget<TextField>(own(0)).focusNode!;
      expect(field.hasPrimaryFocus, isTrue, reason: 'the last option, then');
      expect(
        pointerOn(find.byKey(const ValueKey('picker-own-row-0'))),
        findsOneWidget,
      );
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(field.hasPrimaryFocus, isTrue, reason: 'the last item');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(_keysOn(), 'picker-list');
      expect(pointerOn(option(0, 2)), findsOneWidget);
    });

    testWidgets('←/→ and Tab go over the tabs; in the field only while it '
        'is empty, its words taking them else', (tester) async {
      await keyed(tester, [colour, size]);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(option(1, 0), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(option(0, 0), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(option(0, 0), findsOneWidget, reason: 'the first stays');
      await press(tester, LogicalKeyboardKey.tab);
      expect(option(1, 0), findsOneWidget);
      await press(tester, LogicalKeyboardKey.tab, shift: true);
      expect(option(0, 0), findsOneWidget);

      // The field, empty: the arrows still go over the tabs.
      for (var i = 0; i < 3; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(tester.widget<TextField>(own(0)).focusNode!.hasFocus, isTrue);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(option(1, 0), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(option(0, 0), findsOneWidget);
      // Back on its field, the pointer kept there.
      expect(tester.widget<TextField>(own(0)).focusNode!.hasFocus, isTrue);

      // With words, the arrows move the cursor, and the tab stays.
      await tester.enterText(own(0), 'Teal');
      await tester.pump();
      final text = tester.widget<TextField>(own(0)).controller!;
      text.selection = const TextSelection.collapsed(offset: 4);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(option(0, 0), findsOneWidget);
      expect(text.selection, const TextSelection.collapsed(offset: 3));
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(option(0, 0), findsOneWidget);
      expect(text.selection, const TextSelection.collapsed(offset: 4));
      // Tab leaves it for the next.
      await press(tester, LogicalKeyboardKey.tab);
      expect(option(1, 0), findsOneWidget);
    });

    testWidgets('Enter on an option of one choice marks it and opens the '
        'next tab; on the last, Submit, the keys on it, lit', (tester) async {
      final sent = await keyed(tester, [colour, size]);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(option(1, 0), findsOneWidget, reason: 'the next tab');
      expect(_keysOn(), 'picker-list');
      await press(tester, LogicalKeyboardKey.space);
      expect(answer, findsOneWidget, reason: 'Space as Enter, to Submit');
      expect(_keysOn(), 'picker-send');
      final button = tester.widget<TrackerActionWord>(answer);
      expect(button.lit, isTrue);
      expect(button.enabled, isTrue);
      expect(find.text('↩'), findsOneWidget);
      expect(sent, isEmpty);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sent, [
        ['Green', 'S'],
      ]);
    });

    testWidgets('Space and Enter turn a mark of several; ↓ from the field '
        'of one such question to Submit under it', (tester) async {
      final sent = await keyed(tester, [colours]);
      Finder marked(int at, String mark) =>
          find.descendant(of: option(0, at), matching: find.text(mark));
      await press(tester, LogicalKeyboardKey.space);
      expect(marked(0, '☑'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.enter);
      expect(marked(0, '☐'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(marked(1, '☑'), findsOneWidget);
      expect(_keysOn(), 'picker-list', reason: 'it stays on the question');
      // Submit under the field, not lit till the keys come.
      expect(tester.widget<TrackerActionWord>(answer).lit, isFalse);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(_keysOn(), 'picker-send');
      expect(find.text('❯'), findsNothing, reason: 'no pointer then');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(tester.widget<TextField>(own(0)).focusNode!.hasFocus, isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sent, [
        ['Green'],
      ]);
    });

    testWidgets('Enter answers one question of one choice at once; '
        'Command-Enter sends with all answered', (tester) async {
      final once = await keyed(tester, [colour]);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(once, [
        ['Green'],
      ]);

      await tester.pumpWidget(const SizedBox());
      final sent = await keyed(tester, [colour, size]);
      await press(tester, LogicalKeyboardKey.enter, meta: true);
      expect(sent, isEmpty, reason: 'the size has no answer');
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      // On Submit, all answered: Command-Enter from its tab too.
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.enter, meta: true);
      expect(sent, [
        ['Red', 'L'],
      ]);
    });
  });

  group('its look, as Claude Code\'s picker (task 209)', () {
    Color lit(WidgetTester tester) => trackerLitGround(
      Theme.of(tester.element(find.byType(PickerCard))).brightness,
    );
    bool litLabel(WidgetTester tester, Finder item) => tester
        .widgetList<ColoredBox>(
          find.descendant(of: item, matching: find.byType(ColoredBox)),
        )
        .any((box) => box.color == lit(tester));

    testWidgets('no grey ground: rules in the questions\' teal, the '
        'question after ? in teal and bold, the tab shown filled', (
      tester,
    ) async {
      await show(tester, [colour, size]);
      final card = find.byKey(const ValueKey('picker-card'));
      final teal = drawerLineColours(Brightness.light, questionPaint).line;
      final rules = find.descendant(
        of: card,
        matching: find.byType(PromptRule),
      );
      expect(rules, findsNWidgets(2));
      for (final rule in tester.widgetList<PromptRule>(rules)) {
        expect(rule.colour, teal);
      }
      expect(
        find.descendant(
          of: card,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).color ==
                    promptGround(Brightness.light),
          ),
        ),
        findsNothing,
      );
      final question = tester.widget<Text>(find.text('Which colour?'));
      expect(question.style!.color, teal);
      expect(question.style!.fontWeight, FontWeight.bold);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('picker-question-0')),
          matching: find.text('?'),
        ),
        findsOneWidget,
      );
      final shown = tester.widget<ColoredBox>(
        find.descendant(of: tab(0), matching: find.byType(ColoredBox)),
      );
      expect(shown.color, teal);
      final other = tester.widget<ColoredBox>(
        find.descendant(of: tab(1), matching: find.byType(ColoredBox)),
      );
      expect(other.color.a, 0);
    });

    testWidgets('the item under the pointer lit as Submit with the keys, '
        'the lit going with the pointer; ○ for one choice of one question', (
      tester,
    ) async {
      final keys = PickerKeys();
      await show(tester, [colour], keys: keys);
      keys.take();
      await tester.pump();
      for (var at = 0; at < 3; at++) {
        expect(
          find.descendant(of: option(0, at), matching: find.text('○')),
          findsOneWidget,
        );
      }
      expect(litLabel(tester, option(0, 0)), isTrue);
      expect(litLabel(tester, option(0, 1)), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(litLabel(tester, option(0, 0)), isFalse);
      expect(litLabel(tester, option(0, 1)), isTrue);
      // The field under the pointer: its words lit, its mark on with them.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final row = find.byKey(const ValueKey('picker-own-row-0'));
      expect(litLabel(tester, row), isTrue);
      expect(find.descendant(of: row, matching: find.text('○')), findsOne);
      await tester.enterText(find.byKey(const ValueKey('picker-own-0')), 'Te');
      await tester.pump();
      expect(find.descendant(of: row, matching: find.text('●')), findsOne);
    });

    testWidgets('Submit stands under «question: answer», quieter while one '
        'has none', (tester) async {
      await show(tester, [colour, size]);
      await tester.tap(tab('send'));
      await tester.pump();
      final button = tester.widget<TrackerActionWord>(answer);
      expect(button.word, 'Отправить');
      expect(button.enabled, isFalse);
      expect(
        tester.getTopLeft(answer).dy,
        greaterThan(
          tester
              .getBottomLeft(find.byKey(const ValueKey('picker-together-1')))
              .dy,
        ),
      );
      expect(
        tester.getTopLeft(answer).dx,
        tester
            .getTopLeft(
              find.descendant(
                of: find.byKey(const ValueKey('picker-together-0')),
                matching: find.byType(RichText),
              ),
            )
            .dx,
        reason: 'at the left of the words, not on the right',
      );
    });
  });

  testWidgets('the tab and the pointer come back on the card shown again', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('picker-drafts');
    addTearDown(() => directory.deleteSync(recursive: true));
    final drafts = PickerDrafts(directory.path);
    final keys = PickerKeys();
    await show(tester, [colour, size], drafts: drafts, keys: keys);
    keys.take();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    await show(tester, [colour, size], drafts: drafts, id: 'p2');
    await tester.pump();
    expect(option(1, 0), findsOneWidget, reason: 'the tab it showed');
    expect(
      find.descendant(of: option(1, 1), matching: find.text('❯')),
      findsOneWidget,
    );
    final kept = drafts.of('s1', ['Which colour?', 'Which size?'])!;
    expect(kept.tab, 1);
    expect(kept.at, [0, 1]);
  });

  test('the helper\'s picker is read whole or not at all', () {
    Map<String, Object?> picker({
      Object? questions,
      Object? sessionId = 's1',
    }) => {
      'id': 'p1',
      'session_id': sessionId,
      'since': since.toIso8601String(),
      'questions':
          questions ??
          [
            {
              'question': 'Which colour?',
              'header': 'Colour',
              'multi_select': true,
              'options': [
                {'label': 'Red', 'description': 'Warm'},
                {'label': 'Blue'},
              ],
            },
          ],
    };
    expect(
      PendingPicker.fromJson(picker()),
      PendingPicker(
        id: 'p1',
        sessionId: 's1',
        since: since,
        questions: const [
          PickerQuestion(
            question: 'Which colour?',
            header: 'Colour',
            options: [
              PickerOption(label: 'Red', description: 'Warm'),
              PickerOption(label: 'Blue'),
            ],
            multiSelect: true,
          ),
        ],
      ),
    );
    expect(PendingPicker.fromJson(picker(questions: [])), isNull);
    expect(PendingPicker.fromJson(picker(sessionId: null)), isNull);
    expect(
      PendingPicker.fromJson(
        picker(
          questions: [
            {
              'question': 'Which?',
              'options': [
                {'label': ''},
              ],
            },
          ],
        ),
      ),
      isNull,
    );
    expect(PendingPicker.fromJson(null), isNull);

    final row = AgentSession.fromJson({
      ...agentSessionJson(id: 'session-1', state: 'waitingPermission'),
      'picker': picker(),
    });
    expect(row.picker?.id, 'p1');
    expect(
      AgentSession.fromJson(
        agentSessionJson(id: 'session-1', state: 'waitingPermission'),
      ).picker,
      isNull,
    );
  });
}

/// Where the keys are: `picker-list` on a question's options,
/// `picker-send` on «Submit», else the node's label.
String? _keysOn() => FocusManager.instance.primaryFocus?.debugLabel;

/// A console that takes the keys once it is up, as `ConsoleView` with
/// `takesKeys`; [yields] leaves them in a picker card's field.
class _Console extends StatefulWidget {
  const _Console({super.key, required this.yields});

  final bool yields;

  @override
  State<_Console> createState() => _ConsoleState();
}

class _ConsoleState extends State<_Console> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focus.hasFocus) return;
      if (widget.yields && PickerCard.holdsKeys()) return;
      _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _focus, child: const SizedBox(height: 10));
}
