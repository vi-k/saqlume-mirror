import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/conversation_offers.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/offers_place.dart';
import 'package:saqlume/console/prompt_rule.dart';
import 'package:saqlume/console/session_words.dart' show recommendedSign;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/tracker/tracker_answer.dart';
import 'package:saqlume/tracker/tracker_edits.dart';
import 'package:saqlume/tracker/tracker_feed.dart' show TrackerActionWord;
import 'package:saqlume/tracker/tracker_grid.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_offers.dart';
import 'package:saqlume/tracker/tracker_questions.dart';
import 'package:saqlume/tracker/tracker_session_offers.dart';
import 'package:saqlume/tracker/tracker_stage_actions.dart';
import 'package:saqlume/window/edit_menu.dart';

import '../markdown/md_grid_helpers.dart';

// The offers under the prompt of a session's Conversation (task 219): the
// line, the tabs, the height, the presses and the keys.

const _project = '/Users/owner/dev/app';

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

final class _Offers extends ChangeNotifier implements SessionOffers {
  _Offers(this._offers, {this.session});

  List<SessionOffer> _offers;

  @override
  var known = true;

  @override
  final Object? session;

  final decided = <(SessionOfferKey, TrackerOfferDecision)>[];
  final opened = <(String, TrackerRef)>[];
  final answered = <(SessionOfferKey, int?, String)>[];
  final accepted = <(SessionOfferKey, TrackerChange)>[];
  Completer<String?>? going;

  /// The answers typed, by offer, as the window's book keeps them.
  final answers = <SessionOfferKey, String>{};
  final _typed = ValueNotifier(0);

  @override
  List<SessionOffer> get offers => _offers;

  set offers(List<SessionOffer> offers) {
    _offers = offers;
    notifyListeners();
  }

  @override
  Future<String?> decide(SessionOffer offer, TrackerOfferDecision decision) {
    decided.add((offer.key, decision));
    return going?.future ?? Future.value();
  }

  @override
  Future<String?> answer(SessionOffer offer, int? option, String said) {
    answered.add((offer.key, option, said));
    return going?.future ?? Future.value();
  }

  /// What [acceptFirst] asks, and of whom it was asked.
  Completer<bool>? asking;
  final askedFirst = <SessionOfferKey>[];

  @override
  Future<bool>? acceptFirst(
    BuildContext context,
    SessionOffer offer,
    TrackerChange change,
  ) {
    askedFirst.add(offer.key);
    return asking?.future;
  }

  @override
  Future<String?> accept(SessionOffer offer, TrackerChange change) {
    accepted.add((offer.key, change));
    return going?.future ?? Future.value();
  }

  /// The edits decided, by offer (task 334).
  final editsDecided = <(SessionOfferKey, TrackerEditDecision)>[];

  @override
  Future<String?> decideEdit(SessionOffer offer, TrackerEditDecision decision) {
    editsDecided.add((offer.key, decision));
    return going?.future ?? Future.value();
  }

  @override
  TrackerAnswerTyped typed(SessionOffer offer) => TrackerAnswerTyped(
    changes: _typed,
    read: () => answers[offer.key] ?? '',
    keep: (text) {
      answers[offer.key] = text;
      _typed.value++;
    },
  );

  @override
  void open(String project, TrackerRef item) => opened.add((project, item));
}

SessionOffer _offer(
  int item,
  int number, {
  String text = 'One line of text.',
  TrackerOfferAdvice? advice,
  String? into,
  String? verdict,
  bool read = true,
}) => SessionOffer(
  project: _project,
  item: TrackerNumber(item),
  itemTitle: 'Task $item',
  offer: number,
  note: read
      ? TrackerOffer(
          number: number,
          by: 'saqlume#207',
          title: 'Offer $item/$number',
          text: text,
          project: into,
          advice: advice,
          verdict: verdict,
        )
      : null,
);

const _question = TrackerQuestion(
  number: 2,
  by: 'saqlume#207',
  title: 'How to show the list?',
  text: 'A long list is longer.',
  options: ['Tabs', 'One long list'],
  recommended: 1,
  reason: 'The findings are in tabs.',
);

SessionOffer _asked(
  int item,
  int number, {
  TrackerQuestion? question = _question,
  bool optional = false,
}) => SessionOffer(
  project: _project,
  item: TrackerNumber(item),
  itemTitle: 'Task $item',
  offer: number,
  kind: SessionOfferKind.question,
  question: question,
  optional: optional,
);

/// The acceptance of task [item] at «Design», before the optional «Plan»,
/// the questions [asked] holding it.
SessionOffer _handed(
  int item, {
  List<int> asked = const [],
  String? by,
  Map<String, Object?> advice = const {},
  String stage = 'design',
}) {
  final actions = trackerStageActions(
    TrackerItem.fromJson({
      'number': item,
      'folder': '$item-task',
      'is_epic': false,
      'epic': null,
      'title': 'Task $item',
      'status': 'review',
      'order': 1024,
      'stage': stage,
      'entered': [stage],
      'marked': true,
      'wait_since': 4,
      'offers': [
        for (final number in asked) {'number': number, 'state': 'ask'},
      ],
      ...advice,
    }),
    TrackerWorkflowRef.fromJson({
      'origin': 'standard',
      'problems': <Object?>[],
      'cycles': {
        'task': [
          {
            'id': 'design',
            'name': 'Design',
            'gate': true,
            'accept': 'accept design',
          },
          {'id': 'plan', 'name': 'Plan', 'optional': true},
          {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
        ],
      },
    }),
  );
  return SessionOffer(
    project: _project,
    item: TrackerNumber(item),
    itemTitle: 'Task $item',
    offer: 0,
    kind: SessionOfferKind.acceptance,
    actions: actions,
    by: by,
  );
}

/// An offer its judge has seen: the verdict and the judge's advice (task 266).
SessionOffer _judged({String? reason = 'The model is to fix.'}) => _offer(
  266,
  1,
  verdict: 'A defect: `check.sh` is red on every branch.',
  advice: TrackerOfferAdvice(
    TrackerOfferDecision.task,
    reason: reason,
    judged: true,
  ),
);

final _long = List.filled(14, 'A line of the long text.').join('\n\n');

final _three = [
  _offer(
    209,
    1,
    text: 'Four lines.\n\nOf text.',
    advice: const TrackerOfferAdvice(
      TrackerOfferDecision.task,
      reason: 'Its own task.',
    ),
  ),
  _offer(213, 2),
  _offer(237, 1, into: '/Users/owner/dev/vfs'),
];

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  late _Offers offers;
  late OffersPlace place;
  late List<OffersPlace> told;
  late int keysBack;

  setUp(() {
    told = [];
    keysBack = 0;
    place = const OffersPlace();
  });

  /// The block under a page and a prompt [height] high, [room] the most it
  /// may take, as History's foot lays it.
  Future<void> show(
    WidgetTester tester,
    List<SessionOffer> list, {
    OffersPlace start = const OffersPlace(),
    double room = 300,
    double width = 700,
    bool folded = false,
    VoidCallback? onUnfold,
    Locale locale = const Locale('ru'),
    bool known = true,
    Object? session,
    String? heldFor,
  }) async {
    offers = _Offers(list, session: session)..known = known;
    place = start;
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Center(
            child: SizedBox(
              width: width,
              height: 600,
              child: StatefulBuilder(
                builder: (context, setState) => Column(
                  children: [
                    const Expanded(child: TextField(key: ValueKey('prompt'))),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: room),
                      child: ConversationOffers(
                        offers: offers,
                        heldFor: heldFor,
                        links: _links,
                        place: place,
                        folded: folded,
                        onUnfold: onUnfold,
                        onKeysBack: () => keysBack++,
                        onPlace: (to) {
                          told.add(to);
                          setState(() => place = to);
                        },
                      ),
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
  }

  double lineHeight() => TrackerGrid.of(consoleTextStyle).cell.height;

  Size lineCell(WidgetTester tester) => TrackerGrid.of(consoleTextStyle).cell;

  Rect line(WidgetTester tester) =>
      tester.getRect(_key('conversation-offers-line'));

  testWidgets('no offer: no line, no rule, no room taken', (tester) async {
    await show(tester, const []);
    expect(_key('conversation-offers-line'), findsNothing);
    expect(find.byType(PromptRule), findsNothing);
    expect(tester.getSize(find.byType(ConversationOffers)).height, 0);
  });

  testWidgets('folded: ▸ and «Ждут решения · 3» in the picker\'s teal, a '
      'rule of it under them, nothing else (task 337)', (tester) async {
    await show(tester, _three);
    final sign = tester.widget<Text>(_key('conversation-offers-sign'));
    expect(sign.data, '▸');
    final brightness = Theme.of(tester.element(find.byType(ConversationOffers)))
        .brightness;
    final teal = drawerLineColours(brightness, questionPaint).line;
    expect(sign.style!.color, teal);
    final words = tester.widget<Text>(find.text('Ждут решения · 3'));
    expect(words.style!.color, teal);
    final rule = tester.widget<PromptRule>(find.byType(PromptRule));
    expect(rule.colour, teal);
    expect(_key('conversation-offers-open'), findsNothing);
    expect(
      tester.getSize(find.byType(ConversationOffers)).height,
      2 * lineHeight(),
    );
    // The rule last, under the line.
    expect(tester.getRect(find.byType(PromptRule)).top, line(tester).bottom);
  });

  testWidgets('a press opens them over the line, which stays where it was, '
      '▴; the tabs #209/1 #213/2 #237/1, the one shown filled in the '
      'picker\'s teal', (tester) async {
    await show(tester, _three);
    final folded = line(tester);
    await tester.tap(_key('conversation-offers-line'));
    await tester.pump();
    expect(told, [const OffersPlace(open: true)]);
    expect(line(tester), folded);
    expect(tester.widget<Text>(_key('conversation-offers-sign')).data, '▴');
    expect(tester.getRect(_key('conversation-offers-open')).bottom, folded.top);
    for (final label in ['#209/1', '#213/2', '#237/1']) {
      expect(find.text(label), findsOneWidget);
    }
    final brightness = Theme.of(tester.element(find.byType(ConversationOffers)))
        .brightness;
    final shown = tester.widget<ColoredBox>(
      find.descendant(
        of: _key('conversation-offers-tab-209-1'),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(shown.color, drawerLineColours(brightness, questionPaint).line);
    expect(find.text('Offer 209/1'), findsOneWidget);
    expect(find.text('#209 Task 209 · находка от saqlume#207'), findsOneWidget);
    // A press on it again folds them.
    await tester.tap(_key('conversation-offers-line'));
    await tester.pump();
    expect(told.last, const OffersPlace());
    expect(_key('conversation-offers-open'), findsNothing);
  });

  testWidgets('one offer stands on its tab too: «пусть номер будет всегда» '
      '(task 337)', (tester) async {
    await show(tester, [_three[1]], start: const OffersPlace(open: true));
    expect(find.text('#213/2'), findsOneWidget);
    expect(_key('conversation-offers-tab-213-2'), findsOneWidget);
    expect(find.text('Offer 213/2'), findsOneWidget);
  });

  testWidgets('another project is named on its tab', (tester) async {
    final key = _three[2].key;
    await show(tester, _three, start: OffersPlace(open: true, shown: key));
    expect(find.text('В проект /Users/owner/dev/vfs'), findsOneWidget);
  });

  group('the height (task 337)', () {
    final words = lookupAppLocalizations(const Locale('ru'));

    test('is the tab shown\'s, its tabs\' row over it; a refusal is a line '
        'more of its own', () {
      int height(
        List<SessionOffer> offers,
        SessionOffer shown, {
        Map<SessionOfferKey, String>? no,
      }) => offersHeight(
        offers: offers,
        shown: shown,
        columns: 80,
        textColumns: 76,
        words: words,
        refused: no ?? const {},
      );
      // The tab, title, from, one line of text, the presses.
      expect(height([_three[1]], _three[1]), 5);
      // Of three, each its own: three lines of text; one; another
      // project's line and one of text.
      expect(height(_three, _three[0]), 1 + 1 + 1 + 3 + 1);
      expect(height(_three, _three[1]), 1 + 1 + 1 + 1 + 1);
      expect(height(_three, _three[2]), 1 + 1 + 1 + 1 + 1 + 1);
      expect(
        height(_three, _three[0], no: {_three[1].key: 'Refused.'}),
        1 + 1 + 1 + 3 + 1,
        reason: 'the refused tab is not the one shown',
      );
      expect(height(_three, _three[1], no: {_three[1].key: 'Refused.'}), 6);
      expect(height(const [], _three[0]), 0);
      // Unread: «Находка 1», and no text.
      final unread = _offer(5, 1, read: false);
      expect(height([unread], unread), 4);
    });

    testWidgets('the block is as high as the tab shown: another tab, and it '
        'takes that one\'s height, the line where it was, the prompt moving '
        '(task 337)', (tester) async {
      await show(tester, [
        _three[0],
        _three[1],
      ], start: OffersPlace(open: true, shown: _three[1].key));
      final cell = lineHeight();
      final folded = line(tester);
      expect(
        tester.getSize(find.byType(ConversationOffers)).height,
        (1 + 1 + 1 + 1 + 1 + 2) * cell,
      );
      final presses = tester.getRect(_key('conversation-offer-presses'));
      final prompt = tester.getRect(_key('prompt'));
      expect(presses.bottom, line(tester).top);
      await tester.tap(_key('conversation-offers-tab-209-1'));
      await tester.pump();
      expect(told.last, OffersPlace(open: true, shown: _three[0].key));
      expect(find.text('Offer 209/1'), findsOneWidget);
      expect(
        tester.getSize(find.byType(ConversationOffers)).height,
        (1 + 1 + 1 + 3 + 1 + 2) * cell,
      );
      expect(line(tester), folded);
      expect(tester.getRect(_key('conversation-offer-presses')), presses);
      expect(tester.getRect(_key('prompt')).height, prompt.height - 2 * cell);
    });

    testWidgets('a tab with room for all its text does not scroll: its '
        'tabs\' row stays in sight (task 337)', (tester) async {
      // Its text's own line counted twice, the tab scrolled a line, the
      // tabs' row out over the block: the longest tab so before task 337,
      // each tab with a height of its own.
      for (final shown in _three) {
        await show(
          tester,
          _three,
          start: OffersPlace(open: true, shown: shown.key),
        );
        final block = tester.getRect(_key('conversation-offers-open'));
        final label = offerTabLabel(shown).substring(1).replaceAll('/', '-');
        final tab = _key('conversation-offers-tab-$label');
        expect(tab.hitTestable(), findsOneWidget, reason: label);
        expect(tester.getRect(tab).top, block.top, reason: label);
      }
    });

    testWidgets('no higher than the room under the page: the text scrolls '
        'inside, the presses at the foot', (tester) async {
      final cell = lineHeight();
      await show(
        tester,
        [_offer(209, 1, text: _long), _three[1]],
        start: const OffersPlace(open: true),
        room: 12 * cell,
      );
      expect(tester.getSize(find.byType(ConversationOffers)).height, 12 * cell);
      expect(
        tester.getRect(_key('conversation-offer-presses')).bottom,
        line(tester).top,
      );
      expect(find.byType(MdGridView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a room too low for the title still shows the presses', (
      tester,
    ) async {
      final cell = lineHeight();
      await show(
        tester,
        _three,
        start: const OffersPlace(open: true),
        room: 4 * cell,
      );
      expect(tester.getSize(find.byType(ConversationOffers)).height, 4 * cell);
      expect(
        tester.getRect(_key('conversation-offer-presses')).bottom,
        line(tester).top,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('deciding', () {
    testWidgets('a press decides the offer shown; its presses are quiet and '
        'take no second press till it went', (tester) async {
      await show(tester, _three, start: const OffersPlace(open: true));
      final answer = offers.going = Completer<String?>();
      await tester.tap(_key('conversation-offer-drop'));
      await tester.pump();
      expect(offers.decided, [(_three[0].key, TrackerOfferDecision.drop)]);
      for (final decision in TrackerOfferDecision.values) {
        final press = tester.widget<TrackerActionWord>(
          _key('conversation-offer-${decision.name}'),
        );
        expect(press.enabled, isFalse);
      }
      await tester.tap(_key('conversation-offer-fix'));
      await tester.pump();
      expect(offers.decided, hasLength(1));
      answer.complete(null);
      await tester.pump();
      await tester.pump();
      expect(
        tester
            .widget<TrackerActionWord>(_key('conversation-offer-fix'))
            .enabled,
        isTrue,
      );
    });

    testWidgets('a refusal stays in red under the presses, the tab with it', (
      tester,
    ) async {
      await show(tester, _three, start: const OffersPlace(open: true));
      offers.going = Completer<String?>()..complete('Already decided.');
      await tester.tap(_key('conversation-offer-task'));
      await tester.pump();
      final refusal = tester.widget<Text>(find.text('Already decided.'));
      expect(refusal.style!.color, consoleTheme(Brightness.light).red);
      expect(find.text('Offer 209/1'), findsOneWidget);
      expect(
        tester.getRect(find.text('Already decided.')).top,
        tester.getRect(_key('conversation-offer-presses')).bottom,
      );
      // The next press lets it go.
      offers.going = Completer<String?>();
      await tester.tap(_key('conversation-offer-drop'));
      await tester.pump();
      expect(find.text('Already decided.'), findsNothing);
    });

    testWidgets('«Завести задачу» opens no task; the task\'s number does', (
      tester,
    ) async {
      await show(tester, _three, start: const OffersPlace(open: true));
      await tester.tap(_key('conversation-offer-task'));
      await tester.pump();
      expect(offers.opened, isEmpty);
      final from = tester.getRect(_key('conversation-offer-item'));
      await tester.tapAt(from.topLeft + Offset(4, lineHeight() / 2));
      await tester.pump();
      expect(offers.opened, [(_project, const TrackerNumber(209))]);
    });

    testWidgets('the press recommended wears the star and its reason on '
        'hover', (tester) async {
      await show(tester, _three, start: const OffersPlace(open: true));
      expect(find.text('$recommendedSign Завести задачу'), findsOneWidget);
      expect(
        find.ancestor(
          of: _key('conversation-offer-task'),
          matching: find.byType(Tooltip),
        ),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: _key('conversation-offer-drop'),
          matching: find.byType(Tooltip),
        ),
        findsNothing,
      );
    });

    testWidgets('an offer not read yet is «Находка 1», its presses '
        'work', (tester) async {
      await show(tester, [
        _offer(5, 1, read: false),
      ], start: const OffersPlace(open: true));
      expect(find.text('Находка 1'), findsOneWidget);
      expect(find.text('#5 Task 5'), findsOneWidget);
      await tester.tap(_key('conversation-offer-fix'));
      await tester.pump();
      expect(offers.decided, [
        (
          (project: _project, item: TrackerNumber(5), offer: 1),
          TrackerOfferDecision.fix,
        ),
      ]);
    });
  });

  // «окно держит ... ответ на предложения около 3 секунд, esc в это время
  // возвращает назад: ... предложение возвращает назад» (the owner's task
  // 258).
  group('held a few seconds', () {
    final line = _key('conversation-offers-line');
    bool enabled(WidgetTester tester, TrackerOfferDecision decision) => tester
        .widget<TrackerActionWord>(_key('conversation-offer-${decision.name}'))
        .enabled;
    bool lit(WidgetTester tester, TrackerOfferDecision decision) => tester
        .widget<TrackerActionWord>(_key('conversation-offer-${decision.name}'))
        .lit;
    tearDown(heldSends.forget);

    testWidgets('the right neighbour opens at once and stays through a '
        'refresh and a successful reply', (tester) async {
      await show(
        tester,
        _three,
        start: OffersPlace(open: true, shown: _three[1].key),
        heldFor: 'row',
      );
      offers.going = Completer<String?>();
      await tester.tap(_key('conversation-offer-drop'));
      await tester.pump();
      expect(offers.decided, isEmpty);
      expect(find.text('Offer 237/1'), findsOneWidget);
      expect(find.text('Ждут решения · 2'), findsOneWidget);
      expect(heldSends.of('row').single.said, '✓ Снять · #213 «Offer 213/2»');
      offers.offers = [..._three];
      await tester.pump();
      expect(find.text('Ждут решения · 2'), findsOneWidget);
      await tester.pump(heldSendDelay);
      expect(offers.decided, [(_three[1].key, TrackerOfferDecision.drop)]);
      expect(find.text('Ждут решения · 2'), findsOneWidget);
      offers.going!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('Ждут решения · 2'), findsOneWidget);
      // A snapshot may still list the offer even after the reply.
      offers.offers = [..._three];
      await tester.pump();
      expect(find.text('Offer 237/1'), findsOneWidget);
      expect(find.text('Ждут решения · 2'), findsOneWidget);
      offers.offers = [_three[0], _three[2]];
      offers.offers = _three;
      await tester.pump();
      expect(find.text('Ждут решения · 3'), findsOneWidget);
    });

    testWidgets(
      'at once hides the last tab in flight and hands back the keys',
      (tester) async {
        heldSends.delay = Duration.zero;
        addTearDown(() => heldSends.delay = heldSendDelay);
        await show(
          tester,
          [_three.first],
          start: const OffersPlace(open: true),
          heldFor: 'now',
        );
        offers.going = Completer<String?>();
        await tester.tap(_key('conversation-offer-task'));
        await tester.pump();
        expect(offers.decided, hasLength(1));
        expect(line, findsNothing);
        expect(keysBack, 1);
        expect(heldSends.of('now'), isEmpty);
        offers.offers = [];
        offers.going!.complete('Too late');
        await tester.pump();
        offers.offers = [_three.first];
        await tester.pump();
        expect(find.text('Too late'), findsNothing);
      },
    );

    testWidgets('a refusal at its time stays in red', (tester) async {
      await show(
        tester,
        _three,
        start: const OffersPlace(open: true),
        heldFor: 'row',
      );
      offers.going = Completer<String?>();
      await tester.tap(_key('conversation-offer-task'));
      await tester.pump(heldSendDelay);
      expect(find.text('Offer 209/1'), findsNothing);
      offers.going!.complete('Already decided.');
      await tester.pump();
      final refusal = tester.widget<Text>(find.text('Already decided.'));
      expect(refusal.style!.color, consoleTheme(Brightness.light).red);
    });

    // «первый Esc отменяет отправку, а не закрывает блок» (the owner,
    // 2026-12-14, task 317).
    testWidgets('Escape in the block takes the decision held back first: '
        'the block open on its tab, the keys in it, the press lit that '
        'went; the next Escape folds it', (tester) async {
      await show(
        tester,
        _three,
        start: const OffersPlace(open: true),
        heldFor: 'row',
      );
      await tester.tap(find.text('Offer 209/1'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(lit(tester, TrackerOfferDecision.fix), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.text('Offer 237/1'), findsOneWidget);
      await tester.tap(_key('conversation-offer-task'));
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
      expect(heldSends.of('row'), hasLength(2));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();
      expect(heldSends.holds('row'), isFalse);
      expect(keysBack, 0);
      expect(place, OffersPlace(open: true, shown: _three[1].key));
      expect(find.text('Offer 213/2'), findsOneWidget);
      expect(enabled(tester, TrackerOfferDecision.fix), isTrue);
      expect(lit(tester, TrackerOfferDecision.fix), isTrue);
      await tester.pump(const Duration(seconds: 10));
      expect(offers.decided, isEmpty);

      // Nothing held now: Escape folds the block, as it did.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(keysBack, 1);
      expect(place.open, isFalse);
    });

    // The review of task 572, round 1, finding 7.
    testWidgets('Escape in the block takes back what the console keeps for a '
        'session coming up first, the block open', (tester) async {
      var kept = 1;
      TakePrompt bind() =>
          (text, {required images, required onDropped, onTakenBack, turn}) =>
              true;
      final BindPrompt offered = bind;
      chosenWays.offerPrompt('row', offered, takeBack: ({after}) => kept-- > 0);
      addTearDown(() => chosenWays.withdrawPrompt('row', offered));
      await show(
        tester,
        _three,
        start: const OffersPlace(open: true),
        heldFor: 'row',
      );
      await tester.tap(find.text('Offer 209/1'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(kept, 0);
      expect(place.open, isTrue);
      expect(keysBack, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(place.open, isFalse);
    });

    testWidgets('a block built again still hides the held tab', (tester) async {
      await show(
        tester,
        _three,
        start: const OffersPlace(open: true),
        heldFor: 'row',
      );
      await tester.tap(_key('conversation-offer-drop'));
      await tester.pump();
      final pressed = offers;
      await tester.pumpWidget(const SizedBox());
      await show(
        tester,
        _three,
        start: const OffersPlace(open: true),
        heldFor: 'row',
      );
      expect(find.text('Offer 213/2'), findsOneWidget);
      expect(enabled(tester, TrackerOfferDecision.fix), isTrue);
      await tester.pump(heldSendDelay);
      // The window's offers are one book under every block built.
      expect(pressed.decided, [(_three[0].key, TrackerOfferDecision.drop)]);
      await tester.pump();
      expect(find.text('Offer 213/2'), findsOneWidget);
      offers.offers = [];
    });

    // The review of task 258, round 1: an acceptance sent at once went
    // through every case.
    testWidgets(
      'answer first follows the visible required question and waits when none remain',
      (tester) async {
        await show(
          tester,
          [
            _asked(330, 2),
            _asked(330, 3),
            _handed(330, asked: const [2, 3]),
          ],
          start: const OffersPlace(open: true),
          heldFor: 'questions',
        );
        await tester.tap(_key('tracker-question-2-1'));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        final first = _key('conversation-accept-answerFirst');
        final accept = _key('conversation-accept-accept');
        expect(
          tester.widget<TrackerActionWord>(first).word,
          'Сначала ответь: вопрос 3',
        );
        await tester.tap(first);
        await tester.pump();
        expect(place.shown, offers.offers[1].key);
        await tester.tap(_key('tracker-question-3-1'));
        await tester.pump();
        expect(tester.widget<TrackerActionWord>(first).enabled, isFalse);
        expect(tester.widget<TrackerActionWord>(accept).enabled, isFalse);
        heldSends.returnAll();
        await tester.pump();
        expect(place.shown, offers.offers.first.key);
      },
    );

    testWidgets('an acceptance is held as a decision is', (tester) async {
      await show(
        tester,
        [_handed(267)],
        start: const OffersPlace(open: true),
        heldFor: 'row',
      );
      await tester.tap(_key('conversation-accept-accept'));
      await tester.pump();
      expect(offers.accepted, isEmpty);
      expect(line, findsNothing);
      expect(heldSends.of('row').single.said, '✓ Принять · #267 «Design»');
      await tester.pump(heldSendDelay);
      expect(offers.accepted, hasLength(1));
    });

    testWidgets('what is asked before an acceptance is asked before it is '
        'held (task 382)', (tester) async {
      await show(
        tester,
        [_handed(268)],
        start: const OffersPlace(open: true),
        heldFor: 'row',
      );
      for (final goes in [false, true]) {
        offers.asking = Completer();
        await tester.tap(_key('conversation-accept-accept'));
        await tester.pump();
        expect(heldSends.of('row'), isEmpty);
        offers.asking!.complete(goes);
        await tester.pump();
        expect(heldSends.of('row'), hasLength(goes ? 1 : 0));
      }
      expect(offers.askedFirst, hasLength(2));
      expect(offers.accepted, isEmpty);
      await tester.pump(heldSendDelay);
      expect(offers.accepted, hasLength(1));
    });

    testWidgets('an answer is held as a decision is', (tester) async {
      await show(
        tester,
        [_asked(267, 2)],
        start: const OffersPlace(open: true),
        heldFor: 'row',
      );
      await tester.tap(_key('tracker-question-2-2'));
      await tester.pump();
      expect(offers.answered, isEmpty);
      expect(line, findsNothing);
      expect(
        heldSends.of('row').single.said,
        '? How to show the list? → One long list',
      );
      await tester.pump(heldSendDelay);
      expect(offers.answered, hasLength(1));
    });
  });

  group('decided, the tab goes', () {
    testWidgets('the one right of it is shown, the last\'s the one left; the '
        'count goes down', (tester) async {
      await show(
        tester,
        _three,
        start: OffersPlace(open: true, shown: _three[1].key),
      );
      offers.offers = [_three[0], _three[2]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 237/1'), findsOneWidget);
      expect(find.text('Ждут решения · 2'), findsOneWidget);
      expect(
        told.last,
        OffersPlace(open: true, shown: _three[2].key, chosen: _three[1].key),
      );
      offers.offers = [_three[0]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
      expect(
        told.last,
        OffersPlace(open: true, shown: _three[0].key, chosen: _three[1].key),
      );
    });

    // Task 283: «находился на открытых предложениях на 2-м пункте. в это
    // время извне закрылся первый пункт. пункты в итоге сдвинулись, но я
    // остался на втором, а это стал уже другой пункт» (the owner,
    // 2026-12-13). A stage's acceptance goes as its session takes the
    // handover back and comes again under the same key as it hands it over.
    testWidgets('the one chosen gone for a moment, its neighbour stands in; '
        'back, it is shown again where it stands now', (tester) async {
      await show(
        tester,
        _three,
        start: OffersPlace(open: true, shown: _three[1].key),
      );
      // The first decided elsewhere, the one shown gone for a moment.
      offers.offers = [_three[2]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 237/1'), findsOneWidget);
      offers.offers = [_three[1], _three[2]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 213/2'), findsOneWidget);
      expect(find.text('Offer 237/1'), findsNothing);
    });

    testWidgets('the one standing in, chosen with a press, stays', (
      tester,
    ) async {
      await show(
        tester,
        _three,
        start: OffersPlace(open: true, shown: _three[1].key),
      );
      offers.offers = [_three[0], _three[2]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 237/1'), findsOneWidget);
      await tester.tap(find.text('Offer 237/1'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
      offers.offers = _three;
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
    });

    testWidgets('the one standing in, a press of it lit by the keys, stays', (
      tester,
    ) async {
      await show(
        tester,
        _three,
        start: OffersPlace(open: true, shown: _three[1].key),
      );
      offers.offers = [_three[0], _three[2]];
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Offer 237/1'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      offers.offers = _three;
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 237/1'), findsOneWidget);
      expect(
        tester.widget<TrackerActionWord>(_key('conversation-offer-task')).lit,
        isTrue,
      );
    });

    testWidgets('folded, the one chosen is forgotten', (tester) async {
      await show(
        tester,
        _three,
        start: OffersPlace(open: true, shown: _three[1].key),
      );
      offers.offers = [_three[0], _three[2]];
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('conversation-offers-line')));
      await tester.pump();
      expect(told.last, const OffersPlace());
      await tester.tap(find.byKey(const ValueKey('conversation-offers-line')));
      await tester.pump();
      offers.offers = _three;
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
    });

    // Opened with a press, the place names no tab: one coming before the
    // first shown stood in its place (the comparison of reviewers, N10).
    testWidgets('opened with a press, one coming before the tab shown does '
        'not take its place', (tester) async {
      await show(tester, _three, start: const OffersPlace());
      await tester.tap(find.byKey(const ValueKey('conversation-offers-line')));
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
      offers.offers = [_offer(300, 1), ..._three];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
      expect(find.text('Offer 300/1'), findsNothing);
      expect(told.last, OffersPlace(open: true, shown: _three[0].key));
    });

    // Codex review of task 283, finding 2: every stage's acceptance of a
    // task has the same key.
    testWidgets('the acceptance chosen comes back at its stage, not at the '
        'next one handed over', (tester) async {
      await show(tester, [
        _handed(5),
        _three[1],
        _three[2],
      ], start: OffersPlace(open: true, shown: _handed(5).key));
      offers.offers = [_three[1], _three[2]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 213/2'), findsOneWidget);
      expect(told.last.chosenStage, 'design');
      offers.offers = [_handed(5, stage: 'acceptance'), _three[1], _three[2]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 213/2'), findsOneWidget);
      offers.offers = [_handed(5), _three[1], _three[2]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 213/2'), findsNothing);
      expect(told.last, OffersPlace(open: true, shown: _handed(5).key));
    });

    testWidgets('the owner\'s comments still open are said beside the '
        'acceptance, and hold nothing (task 382)', (tester) async {
      await show(tester, [
        _handed(268),
      ], start: OffersPlace(open: true, shown: _handed(268).key));
      expect(find.textContaining('к изменениям открыт'), findsNothing);
      offers.offers = [
        _handed(268, advice: const {'open_comments': 2}),
      ];
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining('2 комментария к изменениям открыты'),
        findsOneWidget,
      );
      await tester.tap(_key('conversation-accept-accept'));
      await tester.pump();
      expect(offers.accepted, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    // Codex review of task 283, finding 4.
    testWidgets('two gone before the frame: the one right of both is shown', (
      tester,
    ) async {
      final four = [..._three, _offer(250, 1)];
      await show(
        tester,
        four,
        start: OffersPlace(open: true, shown: four[1].key),
      );
      offers.offers = [four[0], four[2], four[3]];
      offers.offers = [four[0], four[3]];
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 250/1'), findsOneWidget);
      expect(told.last.shown, four[3].key);
      expect(told.last.chosen, four[1].key);
    });

    // Codex review of task 283, finding 5: History's drawer hands the block
    // on to another session's, its tab kept gone while it was not shown.
    testWidgets("another session's: its first is shown, from the first "
        "frame, not the one right of its tab in the session's before", (
      tester,
    ) async {
      final gone = _offer(244, 1);
      await show(
        tester,
        [_three[0], gone, _three[2]],
        start: OffersPlace(open: true, shown: gone.key),
        session: 'a',
      );
      expect(find.text('Offer 244/1'), findsOneWidget);
      await tester.pumpWidget(Container());
      told.clear();
      await show(
        tester,
        [_three[0], gone, _three[2]],
        start: OffersPlace(open: true, shown: gone.key),
        session: 'a',
      );
      final before = offers;
      await show(
        tester,
        [_three[0], _three[2]],
        start: OffersPlace(open: true, shown: gone.key),
        session: 'b',
      );
      expect(identical(before, offers), isFalse);
      expect(find.text('Offer 209/1'), findsOneWidget);
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
      expect(told.last, OffersPlace(open: true, shown: _three[0].key));
    });

    testWidgets('the last decided, the whole block goes and folds for the '
        'next (Н-А)', (tester) async {
      await show(tester, [
        _three[0],
      ], start: OffersPlace(open: true, shown: _three[0].key));
      offers.offers = const [];
      await tester.pump();
      await tester.pump();
      expect(find.byType(PromptRule), findsNothing);
      expect(told.last, const OffersPlace());
      offers.offers = [_three[1]];
      await tester.pump();
      expect(find.text('Ждут решения · 1'), findsOneWidget);
      expect(_key('conversation-offers-open'), findsNothing);
    });
  });

  // «Н-А» wherever the last went: not seen going, as with the console's
  // tab shown, or the block of another session's (the review of task 219,
  // round 1, finding 3).
  group('none left as they are read, kept open is forgotten', () {
    testWidgets('as they mount', (tester) async {
      await show(tester, const [], start: const OffersPlace(open: true));
      await tester.pump();
      expect(told, [const OffersPlace()]);
    });

    testWidgets('as they turn to another session\'s, none before', (
      tester,
    ) async {
      await show(tester, const []);
      await tester.pump();
      await show(
        tester,
        const [],
        start: OffersPlace(open: true, shown: _three[0].key),
      );
      await tester.pump();
      expect(told, [const OffersPlace()]);
      offers.offers = [_three[1]];
      await tester.pump();
      expect(_key('conversation-offers-open'), findsNothing);
    });

    // Requirement 13: a window started with them kept open, before the
    // tracker is read.
    testWidgets('not while the lists are not read: they come open', (
      tester,
    ) async {
      await show(
        tester,
        const [],
        start: const OffersPlace(open: true),
        known: false,
      );
      await tester.pump();
      offers.offers = const [];
      await tester.pump();
      expect(told, isEmpty);
      offers
        ..known = true
        ..offers = _three;
      await tester.pump();
      await tester.pump();
      expect(told, isEmpty);
      expect(_key('conversation-offers-open'), findsOneWidget);
    });
  });

  testWidgets('folded under the picker whatever is kept; a press on the line '
      'asks to unfold (П-Б, Ч-А)', (tester) async {
    var unfold = 0;
    await show(
      tester,
      _three,
      start: const OffersPlace(open: true),
      folded: true,
      onUnfold: () => unfold++,
    );
    expect(_key('conversation-offers-open'), findsNothing);
    expect(tester.widget<Text>(_key('conversation-offers-sign')).data, '▸');
    await tester.tap(_key('conversation-offers-line'));
    await tester.pump();
    expect(unfold, 1);
    expect(told, isEmpty);
  });

  group('the keys', () {
    testWidgets('stay where they were till a press in the block', (
      tester,
    ) async {
      await show(tester, _three, start: const OffersPlace(open: true));
      await tester.tap(_key('prompt'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('Offer 209/1'), findsOneWidget);
    });

    testWidgets('come with no hint of them: «убери их» (the owner, '
        '2026-12-10)', (tester) async {
      await show(tester, _three, start: const OffersPlace(open: true));
      await tester.tap(find.text('Offer 209/1'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('Offer 213/2'), findsOneWidget);
      for (final hint in ['←', '↑', '↩', 'esc']) {
        expect(find.textContaining(hint), findsNothing, reason: hint);
      }
    });

    testWidgets('after a press in it: ←/→ go over the tabs, ↓/↑ over the '
        'presses, Enter presses the one lit, Escape gives them back', (
      tester,
    ) async {
      await show(tester, _three, start: const OffersPlace(open: true));
      await tester.tap(find.text('Offer 209/1'));
      await tester.pump();
      // Nothing lit: Enter does nothing.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(offers.decided, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('Offer 213/2'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('Offer 237/1'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(find.text('Offer 213/2'), findsOneWidget);
      bool lit(TrackerOfferDecision decision) => tester
          .widget<TrackerActionWord>(
            _key('conversation-offer-${decision.name}'),
          )
          .lit;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(lit(TrackerOfferDecision.task), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(lit(TrackerOfferDecision.drop), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(lit(TrackerOfferDecision.fix), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(offers.decided, [(_three[1].key, TrackerOfferDecision.fix)]);
      // A tab moved lets the press go.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(lit(TrackerOfferDecision.fix), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(keysBack, 1);
    });

    // The review of task 219, round 1, finding 2.
    testWidgets('a press on their line opens them and leaves them the keys '
        '(requirement 14); the next folds them and gives the keys back, as '
        'Escape does', (tester) async {
      await show(tester, _three);
      await tester.tap(_key('conversation-offers-line'));
      await tester.pump();
      expect(told, [const OffersPlace(open: true)]);
      expect(keysBack, 0);
      await tester.tap(_key('conversation-offers-line'));
      await tester.pump();
      expect(told.last, const OffersPlace());
      expect(keysBack, 1, reason: 'keys back');
    });

    // «пусть Esc сворачивает предложения» (the owner, 2026-12-10).
    testWidgets('Escape in them open folds them, as a press on their line '
        'does, and gives the keys back; folded, it only gives them back', (
      tester,
    ) async {
      await show(tester, _three, start: const OffersPlace(open: true));
      await tester.tap(find.text('Offer 209/1'));
      await tester.pump();
      told.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(told, [const OffersPlace()]);
      expect(_key('conversation-offers-open'), findsNothing);
      expect(tester.widget<Text>(_key('conversation-offers-sign')).data, '▸');
      expect(keysBack, 1);
      // Folded, the keys still in them (the stand's [onKeysBack] only
      // counts): the keys back, nothing told.
      told.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(told, isEmpty);
      expect(keysBack, 2);
    });

    testWidgets('Escape in them folded under the picker tells nothing and '
        'gives the keys back', (tester) async {
      await show(
        tester,
        _three,
        start: const OffersPlace(open: true),
        folded: true,
        onUnfold: () {},
      );
      await tester.tap(_key('conversation-offers-line'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(told, isEmpty);
      expect(keysBack, 1);
    });
  });

  // Task 267: a session's questions and the acceptance of a stage beside
  // the findings.
  group('a question', () {
    Finder field() => find.descendant(
      of: _key('tracker-question-2-own'),
      matching: find.byType(EditableText),
    );
    const open = OffersPlace(open: true);

    testWidgets('its tab says who asks, its text, the answers on lines of '
        'their own, and the field under them', (tester) async {
      await show(tester, [
        _asked(267, 2),
        _asked(267, 3, optional: true),
        _offer(267, 1),
        _handed(267),
      ], start: open);
      expect(find.text('#267/2'), findsOneWidget);
      expect(find.text('#267/3'), findsOneWidget);
      expect(find.text('#267/1'), findsOneWidget);
      expect(find.text('#267'), findsOneWidget);
      expect(find.text('Ждут решения · 4'), findsOneWidget);
      expect(find.text('How to show the list?'), findsOneWidget);
      expect(
        find.text('#267 Task 267 · вопрос от saqlume#207'),
        findsOneWidget,
      );
      final first = tester.getRect(_key('tracker-question-2-1'));
      final second = tester.getRect(_key('tracker-question-2-2'));
      final own = tester.getRect(_key('tracker-question-2-own'));
      expect(find.text('★ Tabs'), findsOneWidget);
      expect(second.top, moreOrLessEquals(first.bottom));
      expect(own.top, moreOrLessEquals(second.bottom));
      expect(own.bottom, moreOrLessEquals(line(tester).top));

      await tester.tap(_key('conversation-offers-tab-267-3'));
      await tester.pump();
      // The line wraps at the block's edge.
      expect(
        tester
            .widgetList<Text>(
              find.descendant(
                of: _key('conversation-offer-from'),
                matching: find.byType(Text),
              ),
            )
            .map((text) => text.data ?? text.textSpan!.toPlainText())
            .join(' '),
        '#267 Task 267 · вопрос от saqlume#207 · можно не отвечать',
      );
    });

    testWidgets('a press answers with its option', (tester) async {
      await show(tester, [_asked(267, 2)], start: open);
      await tester.tap(_key('tracker-question-2-2'));
      await tester.pump();
      expect(offers.answered, [
        (
          (project: _project, item: TrackerNumber(267), offer: 2),
          2,
          'One long list',
        ),
      ]);
    });

    // «в предложениях по нажатию Cmd-click вставлять текст ответа в поле
    // своего ответа, для редактирования» (the owner's task 345).
    group('Command-click on an answer', () {
      const key = (project: _project, item: TrackerNumber(267), offer: 2);
      EditableText editable(WidgetTester tester) =>
          tester.widget<EditableText>(field());

      testWidgets('puts its words into the field in place of the words '
          'there, the keys and the caret at their end, and sends nothing', (
        tester,
      ) async {
        await show(tester, [_asked(267, 2)], start: open);
        offers.typed(_asked(267, 2)).keep('my draft');
        await tester.pump();
        expect(editable(tester).controller.text, 'my draft');

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(_key('tracker-question-2-2'));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();

        expect(offers.answered, isEmpty);
        expect(editable(tester).controller.text, 'One long list');
        expect(
          editable(tester).controller.selection,
          const TextSelection.collapsed(offset: 'One long list'.length),
        );
        expect(editable(tester).focusNode.hasFocus, isTrue);
        expect(offers.answers[key], 'One long list', reason: 'the draft');

        // Corrected there, Enter sends the words as the owner's own.
        await tester.enterText(field(), 'One long list, folded');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(offers.answered, [(key, null, 'One long list, folded')]);
      });

      testWidgets('an answer the same as the words there still takes the '
          'keys and puts the caret at their end', (tester) async {
        await show(tester, [_asked(267, 2)], start: open);
        offers.typed(_asked(267, 2)).keep('Tabs');
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(_key('tracker-question-2-1'));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(offers.answered, isEmpty);
        expect(editable(tester).focusNode.hasFocus, isTrue);
        expect(
          editable(tester).controller.selection,
          const TextSelection.collapsed(offset: 'Tabs'.length),
        );
      });

      // The review of the design of task 345, finding 1: the press goes as
      // the button comes up, Command read then would send the answer.
      testWidgets('Command let go before the button still puts the answer '
          'into the field; Command pressed after the button went down '
          'sends it', (tester) async {
        await show(tester, [_asked(267, 2)], start: open);
        final answer = tester.getCenter(_key('tracker-question-2-1'));

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        final early = await tester.startGesture(answer);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await early.up();
        await tester.pump();
        expect(offers.answered, isEmpty);
        expect(editable(tester).controller.text, 'Tabs');

        final late = await tester.startGesture(answer);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await late.up();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(offers.answered, [(key, 1, 'Tabs')]);
      });

      testWidgets('while an answer is on its way it changes nothing', (
        tester,
      ) async {
        await show(tester, [_asked(267, 2)], start: open);
        final answer = offers.going = Completer<String?>();
        await tester.tap(_key('tracker-question-2-1'));
        await tester.pump();
        expect(offers.answered, hasLength(1));
        offers.typed(_asked(267, 2)).keep('my draft');
        await tester.pump();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(_key('tracker-question-2-2'));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(offers.answered, hasLength(1));
        expect(editable(tester).controller.text, 'my draft');
        answer.complete();
        await tester.pump();
      });

      testWidgets('on a finding, which has no field, decides as a press '
          'does', (tester) async {
        await show(tester, [_offer(267, 1)], start: open);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(_key('conversation-offer-task'));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(offers.decided, [
          (
            (project: _project, item: TrackerNumber(267), offer: 1),
            TrackerOfferDecision.task,
          ),
        ]);
      });
    });

    testWidgets('the arrows go over the answers into the field and out of '
        'it; Enter sends the one lit, or the words typed', (tester) async {
      await show(tester, [_asked(267, 2)], start: open);
      // Its text keeps a line, and the tab, higher than its room, opens at
      // its foot: the title comes into sight by the scroll.
      await tester.ensureVisible(find.text('How to show the list?'));
      await tester.tap(find.text('How to show the list?'));
      await tester.pump();
      bool lit(int option) => tester
          .widget<TrackerActionWord>(_key('tracker-question-2-$option'))
          .lit;
      FocusNode focus() => tester.widget<EditableText>(field()).focusNode;
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }

      await press(LogicalKeyboardKey.arrowDown);
      expect(lit(1), isTrue);
      await press(LogicalKeyboardKey.arrowDown);
      expect(lit(2), isTrue);
      await press(LogicalKeyboardKey.arrowDown);
      expect(lit(2), isFalse);
      expect(focus().hasFocus, isTrue);
      await press(LogicalKeyboardKey.arrowUp);
      expect(focus().hasFocus, isFalse);
      expect(lit(2), isTrue);
      await press(LogicalKeyboardKey.enter);
      expect(offers.answered.single.$2, 2);

      offers.answered.clear();
      await press(LogicalKeyboardKey.arrowDown);
      await tester.enterText(field(), 'To decide');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(offers.answered, [
        (
          (project: _project, item: TrackerNumber(267), offer: 2),
          null,
          'To decide',
        ),
      ]);
      expect(keysBack, 0);
    });

    testWidgets('←, → and the space in the field are the words\' own; Tab '
        'leaves it for the next tab', (tester) async {
      await show(tester, [_asked(267, 2), _offer(267, 1)], start: open);
      await tester.tap(field());
      await tester.pump();
      told.clear();
      await tester.enterText(field(), 'Two words');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(told, isEmpty);
      expect(offers.answered, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(told.last.shown, (
        project: _project,
        item: TrackerNumber(267),
        offer: 1,
      ));
      // The keys are in the list still.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(told.last.shown, (
        project: _project,
        item: TrackerNumber(267),
        offer: 2,
      ));
      expect(tester.widget<EditableText>(field()).controller.text, 'Two words');
    });

    testWidgets('answered, the tab goes and the keys stay in the list', (
      tester,
    ) async {
      await show(tester, [_asked(267, 2), _offer(267, 1)], start: open);
      await tester.tap(field());
      await tester.enterText(field(), 'To decide');
      offers.going = Completer();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      offers.offers = [_offer(267, 1)];
      offers.going!.complete(null);
      await tester.pump();
      await tester.pump();
      expect(find.text('Offer 267/1'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        tester.widget<TrackerActionWord>(_key('conversation-offer-task')).lit,
        isTrue,
      );
    });

    testWidgets('the Enter held past the answer presses nothing of the tab '
        'that comes next (codex review of task 267, finding 1)', (
      tester,
    ) async {
      await show(tester, [
        _asked(267, 2, optional: true),
        _handed(267),
      ], start: open);
      await tester.tap(find.text('How to show the list?'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(offers.answered.single.$2, 1);
      offers.offers = [_handed(267)];
      await tester.pump();
      await tester.pump();
      expect(_key('conversation-accept-accept'), findsOneWidget);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(offers.accepted, isEmpty);
      expect(
        tester
            .widget<TrackerActionWord>(_key('conversation-accept-accept'))
            .lit,
        isFalse,
      );
    });

    testWidgets('an answer sent leaves the field of the next question its '
        'keys (codex review of task 267, finding 4)', (tester) async {
      Finder next() => find.descendant(
        of: _key('tracker-question-3-own'),
        matching: find.byType(EditableText),
      );
      await show(tester, [_asked(267, 2), _asked(267, 3)], start: open);
      await tester.tap(field());
      await tester.enterText(field(), 'Tabs');
      offers.going = Completer();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.tap(next());
      await tester.pump();
      await tester.enterText(next(), 'Half');
      expect(tester.widget<EditableText>(next()).focusNode.hasFocus, isTrue);
      offers.offers = [_asked(267, 3)];
      offers.going!.complete(null);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<EditableText>(next()).focusNode.hasFocus, isTrue);
    });

    testWidgets('refused, the words stay and it says why', (tester) async {
      await show(tester, [_asked(267, 2)], start: open);
      offers.going = Completer();
      await tester.tap(field());
      await tester.enterText(field(), 'To decide');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      offers.going!.complete('На вопрос уже ответили.');
      await tester.pump();
      await tester.pump();
      expect(find.text('На вопрос уже ответили.'), findsOneWidget);
      expect(tester.widget<EditableText>(field()).controller.text, 'To decide');
      expect(tester.widget<EditableText>(field()).focusNode.hasFocus, isTrue);
    });

    testWidgets('its feed not read, it is «Вопрос 2» with the field alone', (
      tester,
    ) async {
      await show(tester, [_asked(267, 2, question: null)], start: open);
      expect(find.text('Вопрос 2'), findsOneWidget);
      expect(_key('tracker-question-2-1'), findsNothing);
      expect(field(), findsOneWidget);
      await tester.tap(find.text('Вопрос 2'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(tester.widget<EditableText>(field()).focusNode.hasFocus, isTrue);
    });

    testWidgets('Escape in the field folds the list, as anywhere in it', (
      tester,
    ) async {
      await show(tester, [_asked(267, 2)], start: open);
      await tester.tap(field());
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(told.last, const OffersPlace());
      expect(keysBack, 1);
    });

    testWidgets('higher than its room, the tab scrolls to its first answer '
        'and its tabs (codex review of task 267, finding 3)', (tester) async {
      await show(
        tester,
        [
          _asked(
            267,
            2,
            question: TrackerQuestion(
              number: 2,
              by: 'saqlume#207',
              title: 'How to show the list?',
              text: _long,
              options: [
                for (var i = 1; i <= 6; i++)
                  '$i. An answer which takes more than one line here',
              ],
            ),
          ),
          _handed(267),
        ],
        start: open,
        width: 300,
        room: 200,
      );
      expect(tester.takeException(), isNull);
      expect(_key('tracker-question-2-own').hitTestable(), findsOneWidget);
      expect(_key('tracker-question-2-1').hitTestable(), findsNothing);
      final scroll = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.key is ValueKey<(String, SessionOfferKey)>,
      );
      for (var i = 0; i < 40; i++) {
        if (_key('tracker-question-2-1').hitTestable().evaluate().isNotEmpty) {
          break;
        }
        await tester.drag(scroll, const Offset(0, 40));
        await tester.pumpAndSettle();
      }
      expect(_key('tracker-question-2-1').hitTestable(), findsOneWidget);
      await tester.tap(_key('tracker-question-2-1'));
      await tester.pump();
      expect(offers.answered.single.$2, 1);
      await tester.drag(scroll, const Offset(0, 5000));
      await tester.pumpAndSettle();
      expect(
        _key('conversation-offers-tab-267-0').hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('scrolled, the tab shows its text, and the press the keys '
        'light on the next tab stands in sight (codex review of task 267, '
        'round 2)', (tester) async {
      await show(
        tester,
        [
          _asked(
            267,
            2,
            question: TrackerQuestion(
              number: 2,
              by: 'saqlume#207',
              title: 'How to show the list?',
              text: _long,
              options: [
                for (var i = 1; i <= 6; i++)
                  '$i. An answer which takes more than one line here',
              ],
            ),
          ),
          _handed(267),
        ],
        start: open,
        width: 300,
        room: 200,
      );
      await tester.drag(_key('tracker-question-2-own'), const Offset(0, 5000));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(MdGridView)).height, greaterThan(0));
      await tester.tap(_key('conversation-offers-tab-267-0'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        tester
            .widget<TrackerActionWord>(_key('conversation-accept-accept'))
            .lit,
        isTrue,
      );
      expect(_key('conversation-accept-accept').hitTestable(), findsOneWidget);
    });

    // The tab scrolls then, not the text in it, and knew nothing of the
    // gesture's axis (the review of task 445's design).
    testWidgets('scrolled, a wide table of its text goes sideways with the '
        'trackpad, the tab still', (tester) async {
      final wide = [
        '| ${[for (var i = 0; i < 30; i++) 'c$i'].join(' | ')} |',
        '|${List.filled(30, '---').join('|')}|',
        for (var r = 0; r < 30; r++)
          '| ${[for (var i = 0; i < 30; i++) 'v$i'].join(' | ')} |',
      ].join('\n');
      await show(
        tester,
        [
          _asked(
            267,
            2,
            question: TrackerQuestion(
              number: 2,
              by: 'saqlume#207',
              title: 'How to show the list?',
              text: wide,
              options: [
                for (var i = 1; i <= 6; i++)
                  '$i. An answer which takes more than one line here',
              ],
            ),
          ),
          _handed(267),
        ],
        start: open,
        width: 300,
        room: 200,
      );
      final scroll = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.key is ValueKey<(String, SessionOfferKey)>,
      );
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(of: scroll, matching: find.byType(Scrollable))
                .first,
          )
          .position;
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pump();
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final over = tester.getCenter(scroll);
      final from = position.pixels;
      var at = Duration.zero;
      Future<void> flick(Offset step) async {
        final pad = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await pad.panZoomStart(over, timeStamp: at);
        for (var i = 1; i <= 6; i++) {
          await pad.panZoomUpdate(
            over,
            pan: step * i.toDouble(),
            timeStamp: at += const Duration(milliseconds: 8),
          );
          await tester.pump(const Duration(milliseconds: 8));
        }
        await pad.panZoomEnd(timeStamp: at += const Duration(milliseconds: 8));
        await tester.pumpAndSettle();
      }

      await flick(const Offset(-12, 6));
      expect(render.sidewaysOf(0), greaterThanOrEqualTo(72));
      expect(position.pixels, from, reason: 'neither moved nor flung');
      await flick(const Offset(0, 6));
      expect(position.pixels, isNot(from), reason: 'the tab takes its own');
    });

    // Task 488.
    testWidgets('Edit → Copy takes the words chosen in the tab', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final offer = _offer(12, 1);
      await show(tester, [
        offer,
      ], start: OffersPlace(open: true, shown: offer.key));
      final grid = find.byType(MdGridView);
      final cell = mdGridUnder(tester, grid).cellSize;
      final line = mdGridDrawn(
        tester,
        grid,
      ).indexWhere((line) => line.contains('One line'));
      final word =
          tester.getTopLeft(grid) +
          Offset(RenderMdGrid.inset, 0) +
          Offset(
            cell.width * (mdGridDrawn(tester, grid)[line].indexOf('One') + 0.5),
            cell.height * (line + 0.5),
          );
      await tester.tapAt(word, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(word, kind: PointerDeviceKind.mouse);
      await tester.pump();

      expect(editFromMenu('copy'), isTrue);
      expect(copied, ['One']);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('each answer the keys light stands in sight, the first high '
        'in a long list as much as the last (codex review of task 267, '
        'round 3)', (tester) async {
      await show(
        tester,
        [
          _asked(
            267,
            2,
            question: TrackerQuestion(
              number: 2,
              by: 'saqlume#207',
              title: 'How to show the list?',
              options: [
                for (var i = 1; i <= 6; i++)
                  '$i. An answer which takes more than one line here',
              ],
            ),
          ),
        ],
        start: open,
        width: 300,
        room: 200,
      );
      final scroll = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.key is ValueKey<(String, SessionOfferKey)>,
      );
      await tester.drag(scroll, const Offset(0, 5000));
      await tester.pumpAndSettle();
      await tester.tap(find.text('How to show the list?'));
      await tester.pump();
      for (var i = 1; i <= 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump();
        final answer = _key('tracker-question-2-$i');
        expect(tester.widget<TrackerActionWord>(answer).lit, isTrue);
        expect(answer.hitTestable(), findsOneWidget, reason: 'answer $i');
      }
      for (var i = 5; i >= 1; i--) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        await tester.pump();
        expect(
          _key('tracker-question-2-$i').hitTestable(),
          findsOneWidget,
          reason: 'answer $i',
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(offers.answered.single.$2, 1);
    });

    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('six long answers stand in a narrow Conversation '
          '($locale)', (tester) async {
        await show(
          tester,
          [
            _asked(
              267,
              2,
              question: TrackerQuestion(
                number: 2,
                by: 'saqlume#207',
                title: 'How to show the list?',
                text: _long,
                options: [
                  for (var i = 1; i <= 6; i++)
                    '$i. An answer which takes more than one line here',
                ],
                recommended: 3,
              ),
            ),
            _handed(267, by: 'saqlume#207'),
          ],
          start: open,
          width: 300,
          locale: locale,
        );
        expect(tester.takeException(), isNull);
        final own = tester.getRect(_key('tracker-question-2-own'));
        expect(own.bottom, moreOrLessEquals(line(tester).top));
        var above = double.negativeInfinity;
        for (var i = 1; i <= 6; i++) {
          final rect = tester.getRect(_key('tracker-question-2-$i'));
          expect(rect.top, greaterThanOrEqualTo(above - 0.01));
          above = rect.bottom;
        }
        expect(own.top, greaterThanOrEqualTo(above - 0.01));
      });
    }
  });

  group('the acceptance of a stage', () {
    const open = OffersPlace(open: true);

    testWidgets('«Accept» the session advises is starred, its reason '
        'under the pointer (#245\'s note to task 267)', (tester) async {
      await show(tester, [
        _handed(267, advice: {'advice': 'accept', 'advice_reason': 'as asked'}),
      ], start: open);
      expect(
        tester
            .widget<TrackerActionWord>(_key('conversation-accept-acceptSkip'))
            .word,
        'Принять и пропустить «Plan»',
      );
      expect(
        tester
            .widget<TrackerActionWord>(_key('conversation-accept-accept'))
            .word,
        '★ Принять',
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip && (widget.message ?? '').contains('as asked'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('says the stage, who handed it over and the words that '
        'accept it; a press accepts, the other lets the next be skipped', (
      tester,
    ) async {
      await show(tester, [_handed(267, by: 'saqlume')], start: open);
      expect(find.text('Принять этап «Design»?'), findsOneWidget);
      expect(
        find.text('#267 Task 267 · приёмка, сдал saqlume'),
        findsOneWidget,
      );
      expect(find.textContaining('или напиши «'), findsOneWidget);
      await tester.tap(_key('conversation-accept-accept'));
      await tester.pump();
      await tester.tap(_key('conversation-accept-acceptSkip'));
      await tester.pump();
      expect(
        [for (final (_, change) in offers.accepted) change.toJson()['skip']],
        [null, 'plan'],
      );
      expect(offers.accepted.first.$1, (
        project: _project,
        item: const TrackerNumber(267),
        offer: 0,
      ));
    });

    testWidgets('held by a question, its presses are quiet and the line over '
        'them shows the question', (tester) async {
      const handed = (project: _project, item: TrackerNumber(267), offer: 0);
      await show(tester, [
        _asked(267, 2),
        _handed(267, asked: const [2]),
      ], start: const OffersPlace(open: true, shown: handed));
      expect(
        tester
            .widget<TrackerActionWord>(_key('conversation-accept-accept'))
            .enabled,
        isFalse,
      );
      await tester.tap(_key('conversation-accept-accept'));
      await tester.pump();
      expect(offers.accepted, isEmpty);
      // The keys go over what can be pressed alone.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(told.last.shown, (
        project: _project,
        item: TrackerNumber(267),
        offer: 2,
      ));
      expect(find.text('How to show the list?'), findsOneWidget);
    });
  });

  group('the judge (task 266)', () {
    final words = lookupAppLocalizations(const Locale('ru'));
    // The panels' lime in the light theme: «слова судьи сделай лаймовым»,
    // «судья остаётся лаймовым» (the owner, task 337, 2026-12-14).
    const lime = Color(0xFF527523);

    test("a question's verdict is a line of its tab too", () {
      const judged = TrackerQuestion(
        number: 2,
        by: 'saqlume#207',
        title: 'How to show the list?',
        options: ['Tabs', 'One long list'],
        recommended: 1,
        verdict: "The owner's: the rules leave it open.",
      );
      expect(offerVerdictLines(words, _asked(5, 2), 76), isEmpty);
      expect(offerVerdictLines(words, _asked(5, 2, question: judged), 76), [
        "${words.trackerOfferJudge} The owner's: the rules leave it open.",
      ]);
    });

    test('its verdict is a line more of the tab, wrapped as the text is', () {
      int height(List<SessionOffer> offers, {int columns = 80}) => offersHeight(
        offers: offers,
        shown: offers.first,
        columns: columns,
        textColumns: columns - 4,
        words: words,
        refused: const {},
      );
      // The tab, title, from, one line of text, the presses; and the
      // verdict.
      expect(height([_judged()]), 5 + 1);
      final lines = offerVerdictLines(words, _judged(), 20);
      expect(lines.length, greaterThan(1));
      expect(height([_judged()], columns: 24), greaterThan(5 + 1));
      expect(offerVerdictLines(words, _three[0], 76), isEmpty);
    });

    testWidgets('a long verdict in a low room scrolls in the lines left to '
        'it: the title and the task\'s link stay seen', (tester) async {
      // The codex review of task 266, finding 1: at 400 by 160 a verdict of
      // 264 characters pushed its own start, the title and the link out.
      final verdict = List.filled(
        6,
        'The judge found this, and more.',
      ).join(' ');
      expect(verdict.length, greaterThan(180));
      final long = _offer(
        266,
        1,
        verdict: verdict,
        advice: const TrackerOfferAdvice(
          TrackerOfferDecision.task,
          judged: true,
        ),
      );
      await show(
        tester,
        [long],
        start: const OffersPlace(open: true),
        room: 160,
        width: 400,
      );
      final block = tester.getRect(
        find.byKey(const ValueKey('conversation-offers-open')),
      );
      for (final part in ['title', 'item', 'presses']) {
        final rect = tester.getRect(_key('conversation-offer-$part'));
        expect(rect.top, greaterThanOrEqualTo(block.top), reason: part);
        expect(rect.bottom, lessThanOrEqualTo(block.bottom), reason: part);
      }
      final scroll = tester.getRect(_key('conversation-offer-verdict-scroll'));
      expect(scroll.top, greaterThanOrEqualTo(block.top));
      expect(scroll.height, greaterThan(0));
      final lines = offerVerdictLines(
        words,
        long,
        (400 / lineCell(tester).width).floor() - 2,
      );
      expect(
        scroll.height,
        lessThan(lines.length * lineHeight()),
        reason: 'the verdict scrolls, it does not stand whole',
      );
      await tester.drag(
        _key('conversation-offer-verdict-scroll'),
        const Offset(0, -400),
      );
      await tester.pump();
      expect(
        tester.getRect(_key('conversation-offer-verdict')).bottom,
        moreOrLessEquals(scroll.bottom, epsilon: 0.5),
        reason: 'its last line comes up into the lines it has',
      );
    });

    testWidgets('in a low room a judged question keeps a line of its text, '
        'and the card scrolls to the rest', (tester) async {
      // The codex review of task 266, round 3: the verdict took the last
      // line of the text, and the owner chose with no word of what about.
      const judged = TrackerQuestion(
        number: 2,
        by: 'saqlume#207',
        title: 'How to show the list?',
        text: 'A long list is longer, but shows all.',
        options: ['Tabs', 'One long list'],
        recommended: 1,
        verdict: "The owner's: the rules leave it open, and both fit.",
      );
      await show(
        tester,
        [_asked(5, 2, question: judged)],
        start: const OffersPlace(open: true),
        room: 120,
        width: 400,
      );
      final text = tester.getRect(
        find.byKey(
          const ValueKey<(String, SessionOfferKey)>((
            'conversation-offer-text',
            (project: _project, item: TrackerNumber(5), offer: 2),
          )),
        ),
      );
      expect(text.height, greaterThanOrEqualTo(lineHeight() - 0.5));
    });

    testWidgets('another tab\'s verdict opens at its start, whatever the '
        'scroll of the one before', (tester) async {
      // The codex review of task 266, round 2: one key for the tabs' scroll
      // opened the next verdict where the last was left.
      final verdict = List.filled(
        6,
        'The judge found this, and more.',
      ).join(' ');
      SessionOffer long(int item) => _offer(
        item,
        1,
        verdict: verdict,
        advice: const TrackerOfferAdvice(
          TrackerOfferDecision.task,
          judged: true,
        ),
      );
      await show(
        tester,
        [long(266), long(267)],
        start: OffersPlace(open: true, shown: long(266).key),
        room: 176,
        width: 400,
      );
      final scroll = tester.getRect(_key('conversation-offer-verdict-scroll'));
      await tester.drag(
        _key('conversation-offer-verdict-scroll'),
        const Offset(0, -400),
      );
      await tester.pump();
      expect(
        tester.getRect(_key('conversation-offer-verdict')).top,
        lessThan(scroll.top),
        reason: 'the first verdict is scrolled',
      );
      await tester.tap(_key('conversation-offers-tab-267-1'));
      await tester.pump();
      expect(told.last.shown, long(267).key);
      expect(
        tester.getRect(_key('conversation-offer-verdict')).top,
        tester.getRect(_key('conversation-offer-verdict-scroll')).top,
      );
    });

    testWidgets('its verdict stands over the text, in lime, with no '
        "code's marks", (tester) async {
      await show(tester, [_judged()], start: const OffersPlace(open: true));
      final line = tester.widget<Text>(
        find.descendant(
          of: _key('conversation-offer-verdict'),
          matching: find.byType(Text),
        ),
      );
      expect(line.data, 'Судья: A defect: check.sh is red on every branch.');
      expect(line.style?.color, lime);
      // Under the title and whose it is, over the text and the presses.
      final verdict = tester.getRect(_key('conversation-offer-verdict'));
      expect(
        verdict.top,
        greaterThanOrEqualTo(
          tester.getRect(_key('conversation-offer-from')).bottom,
        ),
      );
      expect(
        tester.getRect(find.byType(MdGridView)).top,
        greaterThanOrEqualTo(verdict.bottom),
      );
      await show(tester, _three, start: const OffersPlace(open: true));
      expect(_key('conversation-offer-verdict'), findsNothing);
    });

    TextSpan press(WidgetTester tester, String decision) =>
        tester
                .widget<Text>(
                  find.descendant(
                    of: _key('conversation-offer-$decision'),
                    matching: find.byType(Text),
                  ),
                )
                .textSpan!
            as TextSpan;

    testWidgets("the judge's press wears a lime star; a session's own "
        'advice keeps its star in the press\'s colour', (tester) async {
      await show(tester, [_judged()], start: const OffersPlace(open: true));
      final judged = press(tester, 'task');
      expect(judged.toPlainText(), '$recommendedSign Завести задачу');
      final star = judged.children!.first as TextSpan;
      expect(star.text, recommendedSign);
      expect(star.style?.color, lime);
      expect(press(tester, 'drop').children, isNull);
      await show(tester, _three, start: const OffersPlace(open: true));
      final own = press(tester, 'task');
      expect(own.toPlainText(), '$recommendedSign Завести задачу');
      expect(own.children, isNull, reason: 'no star of its own colour');
    });

    testWidgets('its tip says the judge advises, with the reason or '
        'without', (tester) async {
      String? tip() => tester
          .widget<Tooltip>(
            find.ancestor(
              of: _key('conversation-offer-task'),
              matching: find.byType(Tooltip),
            ),
          )
          .message;
      await show(tester, [_judged()], start: const OffersPlace(open: true));
      expect(tip(), 'Судья советует: The model is to fix.');
      await show(tester, [
        _judged(reason: null),
      ], start: const OffersPlace(open: true));
      expect(tip(), 'Судья советует этот вариант');
      await show(tester, _three, start: const OffersPlace(open: true));
      expect(tip(), isNot(startsWith('Судья')));
    });
  });

  // Task 334: an edit a session proposed, under its prompt.
  group('an edit of a periodic task', () {
    SessionOffer edit({String? command, bool stale = false}) => SessionOffer(
      project: _project,
      item: TrackerNumber(40),
      itemTitle: 'Task 40',
      offer: 1,
      kind: SessionOfferKind.edit,
      reason: 'Later',
      editStale: stale,
      edit: TrackerRoutineEdit(
        number: 1,
        by: 'saqlume#319',
        reason: 'Later',
        base: 'b1',
        recommend: TrackerEditDecision.accept,
        settings: {
          'rule': (was: 'every 30m', now: 'daily 09:00'),
          if (command != null) 'command': (was: 'a.sh', now: command),
        },
      ),
    );

    testWidgets('Accept and Reject send their decision', (tester) async {
      await show(tester, [edit()], start: const OffersPlace(open: true));
      expect(
        tester.widget<TrackerActionWord>(_key('conversation-edit-accept')).word,
        startsWith('$recommendedSign '),
      );
      await tester.tap(_key('conversation-edit-accept'));
      await tester.pump();
      await tester.tap(_key('conversation-edit-reject'));
      await tester.pump();
      expect(offers.editsDecided.first, (
        edit().key,
        TrackerEditDecision.accept,
      ));
      expect(_key('conversation-edit-open'), findsNothing);
    });

    testWidgets('one of the command opens the task in place of Accept', (
      tester,
    ) async {
      await show(tester, [
        edit(command: 'b.sh'),
      ], start: const OffersPlace(open: true));
      expect(_key('conversation-edit-accept'), findsNothing);
      await tester.tap(_key('conversation-edit-open'));
      await tester.pump();
      expect(offers.opened, [(_project, const TrackerNumber(40))]);
      expect(offers.editsDecided, isEmpty);
    });

    testWidgets('a stale one has Reject alone', (tester) async {
      await show(tester, [
        edit(stale: true),
      ], start: const OffersPlace(open: true));
      expect(_key('conversation-edit-accept'), findsNothing);
      expect(_key('conversation-edit-open'), findsNothing);
      expect(_key('conversation-edit-reject'), findsOneWidget);
    });
  });
}
