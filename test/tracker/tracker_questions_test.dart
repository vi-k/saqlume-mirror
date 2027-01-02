import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_feed.dart';
import 'package:saqlume/tracker/tracker_folds.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_page.dart';
import 'package:saqlume/tracker/tracker_questions.dart';
import 'package:saqlume/tracker/tracker_row_entries.dart';
import 'package:saqlume/tracker/tracker_stage_actions.dart';
import 'package:saqlume/tracker/tracker_task_view.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';

// A session's questions to the owner (task 267): their cards in the feed,
// the answers pressed and typed, and what an unanswered one holds.

const _project = '/Users/owner/dev/app';

const _question =
    'question 2 by claude app: How to show the list?\n'
    'option: Tabs\n'
    'option: One long list that shows everything at once\n'
    'recommend: 1: The findings are in tabs already.\n'
    '\n'
    'A long list is longer, but shows all.';

const _show =
    'question 3 by claude app: Show it in the window?\n'
    'option: Show it\n'
    'option: Not now';

/// A session's proposal of a new title (task 669).
const _retitle =
    'question 4 by claude app: Переименовать задачу в «Все двери»?\n'
    'option: Переименовать\n'
    'option: Оставить\n'
    'title from: Вход_\n'
    'title to: Все двери\n'
    '\n'
    'Дверей стало больше.';

const _workflow = <String, Object?>{
  'origin': 'standard',
  'problems': <Object?>[],
  'cycles': {
    'task': [
      {'id': 'design', 'name': 'Design', 'gate': true},
      {'id': 'plan', 'name': 'Plan', 'optional': true},
      {'id': 'build', 'name': 'Build'},
      {'id': 'trial', 'name': 'Trial', 'gate': true},
      {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
    ],
    'epic': [
      {'id': 'plan', 'name': 'Plan', 'gate': true},
    ],
    'release': [
      {'id': 'changes', 'name': 'Changes'},
    ],
  },
};

final _ref = TrackerWorkflowRef.fromJson(_workflow);

Map<String, Object?> _item(
  int number, {
  String? status = 'review',
  String stage = 'design',
  List<(int, String)> offers = const [(2, 'ask')],
  Map<String, Object?> more = const {},
}) => {
  'number': number,
  'folder': '$number-task',
  'is_epic': false,
  'epic': null,
  'title': 'Task $number',
  'status': status,
  'order': 1024 * number,
  'created': '2026-12-12T10:00:00+05:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'stage': stage,
  'entered': [stage],
  'marked': true,
  'wait_since': 4,
  'offers': [
    for (final (number, state) in offers) {'number': number, 'state': state},
  ],
  ...more,
};

TrackerItem _of(Map<String, Object?> json) => TrackerItem.fromJson(json);

Map<String, Object?> _list(List<Map<String, Object?>> items, {int rev = 1}) => {
  'project': _project,
  'exists': true,
  'revision': rev,
  'items': items,
  'aliases': <String, Object?>{},
  'notes': null,
  'workflow': _workflow,
};

Map<String, Object?> _note(String text) => {
  'at': '2026-12-12 10:10',
  'author': 'note',
  'text': text,
};

TrackerTask _task(Map<String, Object?> item, List<String> notes) =>
    TrackerTask.fromJson({
      'item': item,
      'folder': '/tmp/13-task',
      'body': 'The request.',
      'entries': [for (final text in notes) _note(text)],
      'files': <Object?>[],
    });

final _links = ConsoleLinks(
  opener: _Opener(),
  home: '/tmp',
  hostNames: const {},
  note: (_) {},
  beep: () {},
);

final class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ru = lookupAppLocalizations(const Locale('ru'));

  group('reading', () {
    test('a question with its options, recommendation and text', () {
      final question = trackerQuestionOf('$_question\n')!;
      expect(question.number, 2);
      expect(question.by, 'claude app');
      expect(question.title, 'How to show the list?');
      expect(question.options, [
        'Tabs',
        'One long list that shows everything at once',
      ]);
      expect(question.recommended, 1);
      expect(question.reason, 'The findings are in tabs already.');
      expect(question.text, 'A long list is longer, but shows all.');
    });

    test('a proposal of a title with both titles, a body that opens as '
        'their lines being the body', () {
      final question = trackerQuestionOf('$_retitle\n')!;
      expect(question.retitle, (from: 'Вход_', to: 'Все двери'));
      expect(question.options, ['Переименовать', 'Оставить']);
      expect(question.text, 'Дверей стало больше.');
      final bare = trackerQuestionOf(
        'question 1 by a: Q\n\ntitle from: A\ntitle to: B',
      )!;
      expect(bare.retitle, isNull);
      expect(bare.text, 'title from: A\ntitle to: B');
    });

    test('a proposal of a title waits and holds nothing', () {
      final item = _of(_item(13, offers: [(4, 'title')]));
      expect(item.offers.single.state, TrackerOfferState.title);
      expect(item.askedQuestions, [4]);
      expect(item.openQuestions, isEmpty);
      expect(item.openOffers, isEmpty);
    });

    test("a judged question keeps its judge's verdict, and a body that "
        'opens with verdict is the body', () {
      // Task 266.
      final judged = trackerQuestionOf(
        'question 2 by a: Which?\noption: A\noption: B\nrecommend: 2: Why.\n'
        'verdict:  The owner\'s.  \n\nText.',
      )!;
      expect(judged.verdict, "The owner's.");
      expect(judged.recommended, 2);
      expect(judged.text, 'Text.');
      final bare = trackerQuestionOf("question 1 by a: Q\nverdict: V.\n")!;
      expect(bare.verdict, 'V.');
      expect(bare.text, isEmpty);
      final old = trackerQuestionOf('question 1 by a: Q\n\nverdict: mine')!;
      expect(old.verdict, isNull);
      expect(old.text, 'verdict: mine');
      expect(trackerQuestionOf('$_question\n')!.verdict, isNull);
    });

    test("the judge's option is advised in the judge's words, the "
        "session's in its own", () {
      final judged = trackerQuestionOf(
        'question 2 by a: Which?\noption: A\noption: B\nrecommend: 2: Why.\n'
        'verdict: V.\n',
      );
      expect(
        trackerQuestionPressTip(ru, judged, 2),
        ru.trackerOfferJudgeTip('Why.'),
      );
      expect(trackerQuestionPressTip(ru, judged, 1), isNull);
      expect(
        trackerQuestionPressTip(ru, trackerQuestionOf(_question), 1),
        ru.trackerOfferRecommendedTip('The findings are in tabs already.'),
      );
    });

    test('a question of no options, and a recommendation of none of them', () {
      final bare = trackerQuestionOf('question 4 by a: What name?')!;
      expect(bare.options, isEmpty);
      expect(bare.recommended, isNull);
      final past = trackerQuestionOf(
        'question 4 by a: What name?\noption: One\nrecommend: 3: No reason\n\n'
        'Text.',
      )!;
      expect(past.options, ['One']);
      expect(past.recommended, isNull);
      expect(past.reason, isNull);
      expect(past.text, 'Text.');
      expect(trackerQuestionOf('question 2 answered by the owner'), isNull);
      expect(trackerQuestionOf('offer 2 by a: Title'), isNull);
    });

    test('how it ended, and what the window says of it', () {
      String said(AppLocalizations words, String text) => trackerNoted(
        words,
        text,
        epic: false,
        stageName: (key) => key == 'trial' ? 'Проба' : null,
      );
      for (final (text, russian, english) in [
        (
          'question 2 answered by the owner: option 1: Tabs',
          'владелец ответил на вопрос 2: Tabs',
          'the owner answered question 2: Tabs',
        ),
        (
          'question 2 answered by the owner in words:\nTabs, but later',
          'владелец ответил на вопрос 2: Tabs, but later',
          'the owner answered question 2: Tabs, but later',
        ),
        (
          // The owner's words stand by what the session took them for
          // (codex review of task 267, finding 6).
          "question 2 answered by claude app on the owner's word: Tabs\n"
              'only use tabs on narrow screens',
          'сессия claude app закрыла вопрос 2 по словам владельца '
              '«only use tabs on narrow screens»: Tabs',
          "session claude app closed question 2 on the owner's words "
              '“only use tabs on narrow screens”: Tabs',
        ),
        (
          'question 2 withdrawn by claude app: No list any more',
          'сессия claude app отозвала вопрос 2: No list any more',
          'session claude app took back question 2: No list any more',
        ),
        (
          'question 2 lapsed: stage trial accepted',
          'вопрос 2 снят: этап «Проба» принят',
          'question 2 is no longer asked: stage “Проба” accepted',
        ),
        (
          'question 2 lapsed: closed',
          'вопрос 2 снят: закрыто без ответа',
          'question 2 is no longer asked: closed unanswered',
        ),
        (
          'question 2 lapsed: deleted',
          'владелец удалил вопрос 2',
          'the owner deleted question 2',
        ),
        (
          'stage trial may be skipped, by owner',
          'владелец разрешил пропустить этап «Проба»',
          'the owner lets stage “Проба” be skipped',
        ),
      ]) {
        expect(said(ru, text), russian);
        expect(said(en, text), english);
      }
    });

    test('an item tells the questions from the findings', () {
      final item = _of(
        _item(
          13,
          offers: [
            (1, 'open'),
            (2, 'ask'),
            (3, 'may'),
            (4, 'answered'),
            (5, 'withdrawn'),
            (6, 'lapsed'),
            (7, 'drop'),
          ],
        ),
      );
      expect(item.openOffers, [1]);
      expect(item.openQuestions, [2]);
      expect(item.askedQuestions, [2, 3]);
      expect(item.waitingOffers, [1, 2, 3]);
    });
  });

  group('what waits for the owner', () {
    test('a question to be answered makes a task at work wait for them; one '
        'they may leave, and a finding, do not', () {
      bool waits(List<(int, String)> offers, {String status = 'working'}) =>
          trackerWaitsForOwner(
            _of(_item(13, status: status, stage: 'build', offers: offers)),
            _ref,
          );
      expect(waits([(2, 'ask')]), isTrue);
      expect(waits([(2, 'may')]), isFalse);
      expect(waits([(2, 'open')]), isFalse);
      expect(waits([(2, 'answered')]), isFalse);
      expect(waits([(2, 'ask')], status: 'deferred'), isFalse);
      expect(waits([(2, 'ask')], status: 'done'), isFalse);
    });

    test('the pill counts the acceptance beside a question or a finding, '
        'and is none for the acceptance alone', () {
      int count(List<(int, String)> offers, {String status = 'review'}) =>
          trackerToDecide(_of(_item(13, status: status, offers: offers)), _ref);
      expect(count([]), 0);
      expect(count([(2, 'answered')]), 0);
      expect(count([(2, 'ask')]), 2);
      expect(count([(1, 'open'), (2, 'ask'), (3, 'may')]), 4);
      expect(count([(1, 'open'), (3, 'may')], status: 'working'), 2);
    });

    test('a question to be answered holds the acceptance; one they may '
        'leave does not', () {
      final held = trackerStageActions(_of(_item(13)), _ref);
      expect(held.accepts, isTrue);
      expect(held.held, isTrue);
      expect(held.asked, [2]);
      expect(held.accepted, isNull);
      expect(held.acceptedSkipping, isNull);
      expect(trackerStageByWordLine(en, held), isNull);
      final free = trackerStageActions(
        _of(_item(13, offers: [(3, 'may')])),
        _ref,
      );
      expect(free.held, isFalse);
      expect(free.accepted, isNotNull);
    });

    test('«Accept and skip» only before an optional stage', () {
      final design = trackerStageActions(_of(_item(13, offers: [])), _ref);
      expect(design.skip, 'plan');
      expect(design.acceptedSkipping!.toJson(), {
        'kind': 'accept_stage',
        'number': 13,
        'stage': 'design',
        'since': 4,
        'skip': 'plan',
      });
      expect(design.accepted!.toJson(), isNot(contains('skip')));
      final trial = trackerStageActions(
        _of(_item(13, stage: 'trial', offers: [])),
        _ref,
      );
      expect(trial.accepted, isNotNull);
      expect(trial.skip, isNull);
      expect(trial.acceptedSkipping, isNull);
    });

    test('the session\'s advice stars «Accept», the reason over it; «Accept '
        'and skip» is never starred, nor anything not on review', () {
      TrackerStageActions of(Map<String, Object?> advice, {String? status}) =>
          trackerStageActions(
            _of(
              _item(13, status: status ?? 'review', offers: [], more: advice),
            ),
            _ref,
          );
      final accept = of({'advice': 'accept', 'advice_reason': 'as asked'});
      expect(accept.advice, TrackerStageAdvice.accept);
      expect(accept.acceptLabel(en), '★ Accept');
      expect(accept.adviceTip(en), en.trackerOfferRecommendedTip('as asked'));
      expect(accept.acceptLabel(en, skipping: true), 'Accept and skip “Plan”');
      expect(accept.adviceTip(en, skipping: true), isNull);
      for (final other in [
        of({}),
        of({'advice': 'skip', 'advice_reason': 'x'}),
        of({'advice': 'accept', 'advice_reason': 'x'}, status: 'working'),
      ]) {
        expect(other.advice, isNull);
        expect(other.acceptLabel(en), 'Accept');
        expect(other.adviceTip(en), isNull);
      }
    });

    test('the advice stars «Accept» beside «Continue» on a call at a gate, '
        'and nothing on a stage the owner accepted (codex review of task 267, '
        'round 2)', () {
      const advice = {'advice': 'accept', 'advice_reason': 'as asked'};
      final called = trackerStageActions(
        _of(
          _item(
            13,
            offers: [],
            more: {
              ...advice,
              'limits': {'stage': 'design', 'round': 1, 'over': 'stuck'},
            },
          ),
        ),
        _ref,
      );
      expect(called.over, TrackerOverReason.stuck);
      expect(called.acceptStage, isTrue);
      expect(called.acceptLabel(en), '★ Accept');
      expect(called.adviceTip(en), en.trackerOfferRecommendedTip('as asked'));
      // A gate the owner accepted already, stopped for its time after, stars
      // nothing on a handing over again (codex review of task 267, round 3).
      final accepted = trackerStageActions(
        _of(
          _item(
            13,
            offers: [],
            more: {
              ...advice,
              'accepted': 'design',
              'limits': {'stage': 'design', 'round': 1, 'over': 'time'},
            },
          ),
        ),
        _ref,
      );
      expect(accepted.acceptLabel(en), 'Accept');
      expect(accepted.adviceTip(en), isNull);
      final last = trackerStageActions(
        _of(
          _item(
            13,
            stage: 'acceptance',
            offers: [],
            more: {...advice, 'accepted': 'acceptance', 'session': 'claude X'},
          ),
        ),
        _ref,
        heardLive: false,
      );
      expect(last.accept, isTrue);
      expect(last.acceptLabel(en), 'Accept');
      expect(last.adviceTip(en), isNull);
    });

    test('the questions a close takes away: the task\'s own, and an epic\'s '
        'with its tasks on review', () {
      final list = TrackerList.fromJson(
        _list([
          _item(13, offers: [(1, 'open'), (2, 'ask'), (3, 'may')]),
          _item(
            20,
            status: null,
            stage: 'plan',
            offers: [(1, 'ask')],
            more: {'is_epic': true},
          ),
          _item(21, offers: [(1, 'may')], more: {'epic': 20}),
          _item(22, status: 'working', more: {'epic': 20}),
        ]),
      );
      int lapsing(int number, TrackerStatus status) => trackerQuestionsLapsing(
        list,
        TrackerSetStatus(number: number, status: status),
      );
      expect(lapsing(13, TrackerStatus.done), 2);
      expect(lapsing(13, TrackerStatus.dropped), 2);
      expect(lapsing(13, TrackerStatus.deferred), 0);
      expect(lapsing(20, TrackerStatus.done), 2);
    });
  });

  group('the page', () {
    TrackerPage pageOf(
      TrackerTask task, {
      AppLocalizations? words,
      int columns = 60,
      bool readOnly = false,
      bool opened = false,
    }) => trackerPage(
      task,
      opened: {if (opened) ...task.entries.map(trackerFoldKey)},
      words: words ?? ru,
      columns: columns,
      pictureRows: (_, _) => 0,
      when: (at) => '10:10',
      readOnly: readOnly,
      stageName: (key) => key == 'trial' ? 'Проба' : null,
    );
    int blanks(TrackerPage page) =>
        trackerPictureFill.allMatches(page.text).length;

    test('an open question leaves a line for each answer and one for the '
        'owner\'s own', () {
      final page = pageOf(_task(_item(13), [_question]));
      expect(page.text, contains('Вопрос 2 от claude app'));
      expect(page.text, isNot(contains('можно не отвечать')));
      expect(page.text, contains('**How to show the list?**'));
      expect(page.text, contains('A long list is longer, but shows all.'));
      expect(page.text, isNot(contains('option:')));
      expect(page.entries.single.question?.number, 2);
      // The session's words, not a note of the tracker's.
      expect(page.frames.single.mark, trackerSessionSign);
      expect(page.frames.single.ink, 0);
      expect(page.entries.single.offer, isNull);
      expect(blanks(page), 3);
    });

    test('an answer that does not fit takes the lines it wraps to', () {
      final page = pageOf(_task(_item(13), [_question]), columns: 24);
      final laid = trackerQuestionPresses(trackerQuestionOf(_question), 22);
      expect(laid.presses.first.lines, ['★ Tabs']);
      expect(laid.presses.last.lines.length, greaterThan(1));
      expect(
        laid.presses.last.lines.join(' '),
        'One long list that shows everything at once',
      );
      expect(blanks(page), laid.lines);
      expect(laid.lines, 1 + laid.presses.last.lines.length + 1);
    });

    test('one the owner may leave says so while it waits', () {
      final page = pageOf(_task(_item(13, offers: [(3, 'may')]), [_show]));
      expect(page.text, contains('Вопрос 3 от claude app · можно не отвечать'));
    });

    test('a proposal of a title says the title there is while it waits', () {
      final page = pageOf(_task(_item(13, offers: [(4, 'title')]), [_retitle]));
      expect(page.text, contains('Вопрос 4 от claude app · можно не отвечать'));
      expect(page.text, contains('Сейчас: «Вход\\_»'));
      expect(page.text, isNot(contains('title from')));
      expect(blanks(page), 3);
      final done = pageOf(
        _task(_item(13, offers: [(4, 'answered')]), [
          _retitle,
          'question 4 answered by the owner: option 1: Переименовать',
        ]),
        opened: true,
      );
      expect(done.text, isNot(contains('Сейчас:')));
    });

    // The ones nobody answered stand in the row of their stage (task 449).
    test('answered, taken back or no longer asked, it says how, with nothing '
        'to press', () {
      for (final (state, end, said) in [
        (
          'answered',
          'question 2 answered by the owner: option 1: Tabs',
          'Ответ: Tabs',
        ),
        (
          'answered',
          'question 2 answered by the owner in words:\nTo decide',
          'Ответ: To decide',
        ),
        (
          'withdrawn',
          'question 2 withdrawn by claude app: No list',
          'Отозван сессией claude app: No list · 10:10',
        ),
        (
          'lapsed',
          'question 2 lapsed: title changed',
          'Снят: название уже сменили · 10:10',
        ),
        (
          'lapsed',
          'question 2 lapsed: another title proposed',
          'Снят: предложено другое название · 10:10',
        ),
        (
          'lapsed',
          'question 2 lapsed: stage trial accepted',
          'Снят: этап «Проба» принят',
        ),
        ('lapsed', 'question 2 lapsed: closed', 'Снят: закрыто без ответа'),
      ]) {
        final page = pageOf(
          _task(_item(13, offers: [(2, state)]), [_question, end]),
          opened: true,
        );
        final card = page.entry(0)!;
        expect(page.text, contains(said));
        expect(card.question, isNull);
        expect(blanks(page), 0);
      }
    });

    test('archived, an unanswered question offers nothing', () {
      final page = pageOf(_task(_item(13), [_question]), readOnly: true);
      expect(page.entries.single.question, isNull);
      expect(blanks(page), 0);
    });
  });

  group('drafts', () {
    test('an answer typed is kept with the tab\'s draft, over the disk and '
        'over the comment\'s own changes', () {
      const draft = TrackerDraft(text: 'A comment', answers: {2: 'Mine'});
      expect(TrackerDraft.fromJson(draft.toJson()), draft);
      expect(const TrackerDraft(answers: {2: 'Mine'}).isEmpty, isFalse);
      expect(draft.withAnswers(const {}).answers, isEmpty);
      expect(draft.withAnswers(const {}).text, 'A comment');
    });
  });

  group('the tab', () {
    late FakeHelper helper;
    setUp(() => helper = FakeHelper());

    Future<TrackerBook> pumpTab(
      WidgetTester tester, {
      Map<String, Object?>? item,
      List<String> notes = const [_question],
      Locale locale = const Locale('en'),
      Size size = const Size(800, 600),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final row = item ?? _item(13);
      helper.reply('tracker_list', _list([row]));
      helper.reply('tracker_task', {
        'item': row,
        'folder': '/tmp/13-task',
        'body': 'The request.',
        'entries': [for (final text in notes) _note(text)],
        'files': <Object?>[],
      });
      helper.reply('tracker_change', _list([row], rev: 2));
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        ticker: noTicker,
      );
      addTearDown(controller.dispose);
      final book = TrackerBook(controller);
      addTearDown(book.dispose);
      await tester.runAsync(() async {
        await controller.start();
        await book.watch(_project);
        await pumpEventQueue();
      });
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: TrackerTaskView(
              project: _project,
              ref: TrackerNumber(13),
              book: book,
              links: _links,
              pasteFolder: '/tmp/tracker-questions-paste',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return book;
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
    }

    List<Map<String, Object?>> changes() => [
      for (final request in helper.requests)
        if (request.type == 'tracker_change')
          (request.payload['change']! as Map).cast<String, Object?>(),
    ];

    Finder field() => find.descendant(
      of: _key('tracker-question-2-own'),
      matching: find.byType(EditableText),
    );

    testWidgets('an answer pressed goes to the helper by its number, and is '
        'typed whole into the holder\'s console', (tester) async {
      final console = FakeSessionInput();
      final book = await pumpTab(
        tester,
        item: _item(13, more: {'session': 'claude a1'}),
      );
      book.sessions = fakeSessions(inputs: {'claude a1': console});

      expect(find.text('★ Tabs'), findsOneWidget);
      await tester.tap(_key('tracker-question-2-1'));
      await settle(tester);

      expect(changes().single, {
        'kind': 'answer_question',
        'number': 13,
        'offer': 2,
        'option': 1,
      });
      expect(console.sent, [
        '$trackerToldMark'
            '${en.trackerToldAnswer('task', 2, 13, 'Task 13', 'Tabs')} '
            '${en.trackerToldAnswersLeft('2')}',
      ]);
    });

    // Task 435: the answer made the gate's handing over stale, the task
    // back at work on it; the session hears to hand the stage over again.
    testWidgets('an answer that sends the task back to work at its gate asks '
        'the session to hand the stage over again', (tester) async {
      final console = FakeSessionInput();
      final book = await pumpTab(
        tester,
        item: _item(13, more: {'session': 'claude a1'}),
      );
      book.sessions = fakeSessions(inputs: {'claude a1': console});
      helper.reply(
        'tracker_change',
        _list([
          _item(
            13,
            status: 'working',
            offers: const [(2, 'answered')],
            more: {'session': 'claude a1'},
          ),
        ], rev: 2),
      );

      await tester.tap(_key('tracker-question-2-1'));
      await settle(tester);

      expect(console.sent, [
        '$trackerToldMark'
            '${en.trackerToldAnswer('task', 2, 13, 'Task 13', 'Tabs')} '
            '${en.trackerToldAnswersAll} '
            '${en.trackerToldHandoverStale}',
      ]);
    });

    // The same after Continue (the review of task 435, round 1, finding
    // 3): at work already, the task loses the acceptance Continue opened.
    testWidgets('an answer that takes the acceptance Continue opened asks the '
        'session to hand the stage over again', (tester) async {
      final console = FakeSessionInput();
      final book = await pumpTab(
        tester,
        item: _item(
          13,
          status: 'working',
          more: {'session': 'claude a1', 'resumed_wait': 4},
        ),
      );
      book.sessions = fakeSessions(inputs: {'claude a1': console});
      helper.reply(
        'tracker_change',
        _list([
          _item(
            13,
            status: 'working',
            offers: const [(2, 'answered')],
            more: {'session': 'claude a1'},
          ),
        ], rev: 2),
      );

      await tester.tap(_key('tracker-question-2-1'));
      await settle(tester);

      expect(console.sent, [
        '$trackerToldMark'
            '${en.trackerToldAnswer('task', 2, 13, 'Task 13', 'Tabs')} '
            '${en.trackerToldAnswersAll} '
            '${en.trackerToldHandoverStale}',
      ]);
    });

    // The rows of service notes over it are no entries (task 449).
    testWidgets('the answers stand in their card under the rows of a stage', (
      tester,
    ) async {
      await pumpTab(
        tester,
        notes: const [
          'taken by claude a1',
          'stage trial by claude a1',
          'file trial.md by claude a1',
          _question,
        ],
      );
      final feed = tester.state<TrackerFeedState>(find.byType(TrackerFeed));
      expect(feed.page!.entries.where((entry) => entry.fold != null), [
        feed.page!.row(0),
        feed.page!.row(1),
      ]);
      final card = feed.wordsOf(3)!;
      final answer = tester.getRect(_key('tracker-question-2-1'));
      final own = tester.getRect(_key('tracker-question-2-own'));
      expect(answer.top, greaterThan(card.top));
      expect(own.bottom, lessThanOrEqualTo(card.bottom + 1));
      await tester.tap(_key('tracker-question-2-1'));
      await settle(tester);
      expect(changes().single['option'], 1);
    });

    testWidgets('the owner\'s own answer goes with Enter, and its draft '
        'with it', (tester) async {
      final book = await pumpTab(tester);
      final tab = trackerTabPath(_project, TrackerNumber(13));

      await tester.tap(field());
      await tester.pump();
      await tester.enterText(field(), 'To decide');
      expect(book.answerDraft(tab, 2), 'To decide');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      expect(changes().single, {
        'kind': 'answer_question',
        'number': 13,
        'offer': 2,
        'text': 'To decide',
        'delivered': false,
      });
      expect(book.answerDraft(tab, 2), '');
    });

    // Task 390: a question the app asks of a class of cases the bar of
    // findings is silent about takes an option alone; a press with Command
    // answers too, for there is no field to put its words into.
    testWidgets('a question the app asks has no field: a press answers, with '
        'Command too', (tester) async {
      await pumpTab(
        tester,
        notes: const [
          'question 2 by Saqlume: Is it a defect when the list is empty?\n'
              'option: A defect, minor\n'
              'option: Not a defect\n'
              'recommend: 2: An empty list shows nothing to fix.\n'
              'verdict: The bar is silent, and it is the owner\'s to say.\n'
              '\n'
              'The bar of findings says nothing of it.',
        ],
      );
      expect(_key('tracker-question-2-own'), findsNothing);
      expect(
        tester.widget<Text>(_key('tracker-question-2-by-button')).data,
        en.trackerBarQuestionByButton,
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(_key('tracker-question-2-2'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);
      expect(changes().single, {
        'kind': 'answer_question',
        'number': 13,
        'offer': 2,
        'option': 2,
        'delivered': false,
      });
    });

    // A session may bear the app's name (the review of task 669, finding 7).
    testWidgets('a title proposed by a session named Saqlume has its field', (
      tester,
    ) async {
      await pumpTab(
        tester,
        notes: [_retitle.replaceFirst('claude app', 'Saqlume')],
      );
      expect(_key('tracker-question-4-own'), findsOneWidget);
      expect(_key('tracker-question-4-by-button'), findsNothing);
    });

    testWidgets('an empty field sends nothing', (tester) async {
      await pumpTab(tester);
      await tester.tap(field());
      await tester.enterText(field(), '   ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(changes(), isEmpty);
    });

    testWidgets('refused, the words stay in the field and the tab says why', (
      tester,
    ) async {
      final book = await pumpTab(tester);
      helper.refuse(
        'tracker_change',
        code: 'tracker_offer_decided',
        message: 'Question 2 ended.',
      );
      await tester.tap(field());
      await tester.enterText(field(), 'To decide');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(
        tester.widget<Text>(_key('tracker-task-problem')).data,
        en.trackerQuestionEndedRefused,
      );
      expect(tester.widget<EditableText>(field()).controller.text, 'To decide');
      expect(
        book.answerDraft(trackerTabPath(_project, TrackerNumber(13)), 2),
        'To decide',
      );
    });

    // The owner's task 345: «по нажатию Cmd-click вставлять текст ответа в
    // поле своего ответа».
    testWidgets('an answer pressed with Command goes into the field and its '
        'draft, the keys and the caret at its end, and nothing is sent', (
      tester,
    ) async {
      final book = await pumpTab(tester);
      final tab = trackerTabPath(_project, TrackerNumber(13));
      book.keepAnswer(tab, 2, 'my draft');
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(_key('tracker-question-2-1'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);

      expect(changes(), isEmpty);
      final editable = tester.widget<EditableText>(field());
      expect(editable.controller.text, 'Tabs');
      expect(
        editable.controller.selection,
        const TextSelection.collapsed(offset: 'Tabs'.length),
      );
      expect(editable.focusNode.hasFocus, isTrue);
      expect(book.answerDraft(tab, 2), 'Tabs');
    });

    // The review of the design of task 345, finding 3, and of its code,
    // round 1, findings 1 and 2: the answers' layer stands beside the
    // feed's scroll, so the field taking the keys does not scroll it; the
    // feed is long enough here for the scroll to rest where it is put.
    testWidgets('the field under the feed\'s edge comes into sight with the '
        'answer put into it', (tester) async {
      await pumpTab(
        tester,
        size: const Size(800, 400),
        notes: [for (var i = 0; i < 12; i++) 'Before $i.', _question, 'After.'],
      );
      // The feed's own, the first: the field's scrolls aside within it.
      final feed = tester.state<ScrollableState>(
        find
            .descendant(
              of: _key('tracker-feed'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final view = tester.getRect(_key('tracker-feed'));
      final answer = tester.getRect(_key('tracker-question-2-1'));
      final own = tester.getRect(_key('tracker-question-2-own'));
      // The feed scrolled till the edge falls between the first answer and
      // the field: the answer in sight, the field under the edge.
      final edge = (answer.bottom + own.top) / 2;
      feed.position.jumpTo(feed.position.pixels + edge - view.bottom);
      await settle(tester);
      final rest = feed.position.pixels;
      expect(
        rest,
        inInclusiveRange(
          feed.position.minScrollExtent,
          feed.position.maxScrollExtent,
        ),
      );
      expect(
        tester.getRect(_key('tracker-question-2-own')).top,
        greaterThanOrEqualTo(view.bottom),
      );
      expect(
        tester.getRect(_key('tracker-question-2-1')).bottom,
        lessThanOrEqualTo(view.bottom),
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(_key('tracker-question-2-1'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);

      expect(changes(), isEmpty);
      expect(feed.position.pixels, isNot(rest));
      expect(
        tester.getRect(_key('tracker-question-2-own')).bottom,
        lessThanOrEqualTo(view.bottom),
      );
    });

    testWidgets('words typed elsewhere under the same question show here', (
      tester,
    ) async {
      final book = await pumpTab(tester);
      book.keepAnswer(
        trackerTabPath(_project, TrackerNumber(13)),
        2,
        'From the talk',
      );
      await tester.pump();
      expect(
        tester.widget<EditableText>(field()).controller.text,
        'From the talk',
      );
    });

    testWidgets('a comment typed keeps the answer typed, and the other way', (
      tester,
    ) async {
      final book = await pumpTab(tester);
      final tab = trackerTabPath(_project, TrackerNumber(13));
      book
        ..keepAnswer(tab, 2, 'Mine')
        ..putDraft(tab, const TrackerDraft(text: 'A comment'));
      expect(book.draft(tab)?.text, 'A comment');
      expect(book.answerDraft(tab, 2), 'Mine');
      book.putDraft(tab, null);
      expect(book.answerDraft(tab, 2), 'Mine');
      book.keepAnswer(tab, 2, '');
      expect(book.draft(tab), isNull);
    });

    testWidgets('a question that ended takes its typed answer with it', (
      tester,
    ) async {
      final book = await pumpTab(tester);
      final tab = trackerTabPath(_project, TrackerNumber(13));
      book.keepAnswer(tab, 2, 'Mine');
      helper.reply(
        'tracker_change',
        _list([
          _item(13, offers: [(2, 'withdrawn')]),
        ], rev: 3),
      );
      await tester.runAsync(
        () => book.change(
          _project,
          const TrackerComment(ref: TrackerNumber(13), text: 'Anything.'),
        ),
      );
      expect(book.answerDraft(tab, 2), '');
      await settle(tester);
    });

    testWidgets('while a question waits, the stage is not accepted: the '
        'buttons are quiet, and the line over them leads to the question', (
      tester,
    ) async {
      await pumpTab(
        tester,
        notes: [
          _question,
          for (var i = 0; i < 30; i++) 'stage build by claude app',
        ],
      );
      final accept = tester.widget<TrackerActionWord>(
        _key('tracker-tab-stage-accept-stage'),
      );
      expect(accept.word, 'Accept');
      expect(accept.enabled, isFalse);
      expect(
        tester
            .widget<TrackerActionWord>(_key('tracker-tab-stage-accept-skip'))
            .enabled,
        isFalse,
      );
      await tester.tap(_key('tracker-tab-stage-accept-stage'));
      await settle(tester);
      expect(changes(), isEmpty);

      expect(_key('tracker-question-2-1'), findsNothing);
      expect(find.text(en.trackerStageAnswerFirst(2)), findsOneWidget);
      await tester.tap(_key('tracker-tab-stage-answer-first'));
      await tester.pumpAndSettle();
      expect(_key('tracker-question-2-1').hitTestable(), findsOneWidget);
      expect(field().hitTestable(), findsOneWidget);
    });

    testWidgets('a card\'s «Answer first» opens the tab at the question it '
        'names, not at a finding before it (codex review of task 267, '
        'finding 5)', (tester) async {
      final book = await pumpTab(
        tester,
        item: _item(13, offers: const [(1, 'open'), (2, 'ask')]),
        notes: [
          'offer 1 by claude app: The parser drops tabs\n\nNot this task.',
          for (var i = 0; i < 30; i++) 'stage build by claude app',
          _question,
        ],
      );
      final tab = trackerTabPath(_project, TrackerNumber(13));
      book.askOffers(tab, question: 2);
      await settle(tester);
      expect(_key('tracker-question-2-1').hitTestable(), findsOneWidget);
      expect(_key('tracker-offer-task-1').hitTestable(), findsNothing);
      expect(book.offersAsked(tab), isFalse);
    });

    testWidgets('«Accept» the session advises stands starred on the tab, '
        'its reason under the pointer (#245\'s note to task 267)', (
      tester,
    ) async {
      await pumpTab(
        tester,
        item: _item(
          13,
          offers: [],
          more: {'advice': 'accept', 'advice_reason': 'as asked'},
        ),
        notes: const [],
      );
      expect(
        tester
            .widget<TrackerActionWord>(_key('tracker-tab-stage-accept-stage'))
            .word,
        '★ Accept',
      );
      expect(
        tester
            .widget<TrackerActionWord>(_key('tracker-tab-stage-accept-skip'))
            .word,
        'Accept and skip “Plan”',
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message == en.trackerOfferRecommendedTip('as asked'),
        ),
        findsOneWidget,
      );
      await tester.tap(_key('tracker-tab-stage-accept-stage'));
      await settle(tester);
      expect(changes().single['kind'], 'accept_stage');
      expect(changes().single, isNot(contains('skip')));
    });

    testWidgets('«Accept and skip» sends the stage let be skipped', (
      tester,
    ) async {
      await pumpTab(
        tester,
        item: _item(13, offers: []),
        notes: const [],
      );
      expect(find.text('Accept and skip “Plan”'), findsOneWidget);
      await tester.tap(_key('tracker-tab-stage-accept-skip'));
      await settle(tester);
      expect(changes().single['skip'], 'plan');
      expect(changes().single['kind'], 'accept_stage');
    });

    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('a narrow tab holds six long answers, the field and the '
          'stage\'s buttons ($locale)', (tester) async {
        final long = [
          'question 2 by claude app: How to show the list?',
          for (var i = 1; i <= 6; i++)
            'option: $i. An answer of some length, which takes more than one '
                'line of a narrow tab',
          'recommend: 2',
        ].join('\n');
        await pumpTab(
          tester,
          item: _item(13, offers: [(2, 'may')]),
          notes: [long],
          locale: locale,
          size: const Size(360, 900),
        );
        expect(tester.takeException(), isNull);
        Rect? above;
        for (var i = 1; i <= 6; i++) {
          final rect = tester.getRect(_key('tracker-question-2-$i'));
          expect(rect.right, lessThanOrEqualTo(360));
          if (above != null) {
            expect(rect.top, greaterThanOrEqualTo(above.bottom - 0.01));
          }
          above = rect;
        }
        final own = tester.getRect(_key('tracker-question-2-own'));
        expect(own.top, greaterThanOrEqualTo(above!.bottom - 0.01));
        expect(own.right, lessThanOrEqualTo(360));
        expect(
          tester.getRect(_key('tracker-tab-stage-accept-skip')).right,
          lessThanOrEqualTo(360),
        );
      });
    }

    testWidgets('Escape lets the keys of the field go', (tester) async {
      await pumpTab(tester);
      await tester.tap(field());
      await tester.pump();
      final focus = tester.widget<EditableText>(field()).focusNode;
      expect(focus.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(focus.hasFocus, isFalse);
    });
  });
}
