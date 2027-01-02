import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart' show QueueProblem;
import 'package:saqlume/app/load_desk_presses.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/project_queue.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/load_desk_block.dart';
import 'package:saqlume/panel/blocks/queues_block.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/window/kept_queues.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';

/// The block of a project's queues (task 544): the queues of the project
/// whose console the centre shows, the commands in them, the owner's hand on
/// both, and what sessions ask to be done with a queue.
void main() {
  final now = DateTime.parse(fixedCapturedAt);
  const id = '/p/app\u0000landing';

  final session = AgentSession.fromJson(
    agentSessionJson(id: 'claude-1', vendor: 'claude', name: 'app-149'),
  );

  Map<String, Object?> holder({
    String token = 't1',
    String? session,
    String? sessionName,
    bool foreign = false,
    bool stopping = false,
    Map<String, Object?>? share,
  }) => {
    'token': token,
    'place': 1,
    'session': ?session,
    'session_name': ?sessionName,
    if (foreign) 'foreign': true,
    'cwd': '/p/app',
    'label': 'land.sh $token',
    'command': ['scripts/land.sh'],
    'since': fixedCapturedAt,
    'held_since': fixedCapturedAt,
    'stopping': stopping,
    'share': ?share,
  };

  Map<String, Object?> waiter(String token, int position) => {
    'token': token,
    'position': position,
    'cwd': '/p/app',
    'label': 'land.sh $token',
    'command': ['scripts/land.sh'],
    'since': fixedCapturedAt,
  };

  ProjectQueue read(Map<String, Object?> json) =>
      ProjectQueue.tryFromJson(json)!;
  QueueProposal asks(Map<String, Object?> json) =>
      QueueProposal.tryFromJson(json)!;

  late ShownProject shown;
  late WindowController window;
  late List<String> pressed;

  setUp(() {
    shown = ShownProject();
    addTearDown(shown.dispose);
    window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    pressed = [];
  });

  Future<void> pump(
    WidgetTester tester, {
    List<ProjectQueue>? queues = const [],
    List<QueueProposal> proposals = const [],
    Map<String, QueueProblem> problems = const {},
    LoadDeskPresses? presses,
    Set<String> answered = const {},
    String? project = '/p/app',
    double width = 460,
    double above = 0,
    double scale = 1,
    VoidCallback? onShowAll,
    bool sessionShown = true,
    VoidCallback? onAskOutside,
  }) async {
    shown.show(
      project,
      send: sessionShown ? (_, {required send, onDropped}) => true : null,
    );
    await withClock(
      Clock.fixed(now),
      () => tester.pumpWidget(
        MaterialApp(
          theme: saqlumeTheme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ru'),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: scale,
            maxScaleFactor: scale,
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.only(top: above),
              child: _StandIn(
                width: width,
                block: (cardFor, onHover, onCardChanged, onCloseCard) =>
                    QueuesBlock(
                      shown: shown,
                      window: window,
                      panel: PanelTab.queues,
                      onShowAll: onShowAll,
                      onAskOutside: onAskOutside,
                      queues: queues,
                      proposals: proposals,
                      problems: problems,
                      presses: (queue) =>
                          presses ??
                          LoadDeskPresses(
                            shown: () => queue.desk,
                            ask: (type, payload) {
                              pressed.add('${queue.name} $type $payload');
                              return Completer<Map<String, Object?>>().future;
                            },
                            changed: () {},
                            after: (limit, end) => () {},
                            words: () =>
                                lookupAppLocalizations(const Locale('ru')),
                            describe: (error) => '$error',
                          ),
                      sessionOf: (id) => id == session.id ? session : null,
                      link: (
                        markOf: (context, id) => null,
                        open: (id) => pressed.add('open $id'),
                      ),
                      answered: answered.contains,
                      onAnswer: (proposal, {required allow}) =>
                          pressed.add('answer ${proposal.id} $allow'),
                      onStop: (queue, run, {required kill}) => pressed.add(
                        'stop ${queue.name} ${run.token} kill $kill',
                      ),
                      onRemove: (queue) => pressed.add('remove ${queue.name}'),
                      onDismissProblem: (id) => pressed.add('dismiss $id'),
                      onHover: onHover,
                      cardFor: cardFor,
                      onCardChanged: onCardChanged,
                      onCloseCard: onCloseCard,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<TestGesture> mouseOn(WidgetTester tester, Finder target) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await withClock(Clock.fixed(now), () async {
      await mouse.moveTo(tester.getCenter(target));
      await tester.pump();
    });
    return mouse;
  }

  Finder inCard(Finder what) =>
      find.descendant(of: find.byType(CardActions), matching: what);

  group('what stands in the block', () {
    testWidgets('the queues of the console\'s project alone', (tester) async {
      await pump(
        tester,
        queues: [
          read(queueJson()),
          read(queueJson(project: '/p/other', name: 'theirs')),
        ],
        proposals: [
          asks(queueProposalJson(project: '/p/other', name: 'theirs')),
        ],
      );
      expect(find.text('landing'), findsOneWidget);
      expect(find.text('Вливание в main, по одному'), findsOneWidget);
      expect(find.text('свободно: 1 из 1'), findsOneWidget);
      expect(find.textContaining('theirs'), findsNothing);
    });

    testWidgets('nothing but a word where there is no queue', (tester) async {
      await pump(tester);
      expect(find.text('Очередей у проекта нет'), findsOneWidget);
      await pump(tester, queues: null);
      expect(
        find.text('Helper старой версии: очередей он не показывает'),
        findsOneWidget,
      );
      await pump(tester, queues: [read(queueJson())], project: null);
      expect(find.text('Сессия не открыта'), findsOneWidget);
      expect(find.text('landing'), findsNothing);
    });

    /// The way to a queue of another program (task 610).
    group('the row about queues of other programs', () {
      final hint = find.byKey(const ValueKey('queues-outside-hint'));
      void ask() => pressed.add('ask');

      testWidgets('stands last, with queues and with none', (tester) async {
        await pump(tester, queues: [read(queueJson())], onAskOutside: ask);
        expect(
          tester.getTopLeft(hint).dy,
          greaterThan(tester.getTopLeft(find.text('landing')).dy),
        );
        await tester.tap(hint);
        expect(pressed, ['ask']);

        await pump(tester, onAskOutside: ask);
        expect(find.text('Очередей у проекта нет'), findsOneWidget);
        expect(find.text('Показать очередь другой программы…'), findsOneWidget);
        await tester.tap(hint);
        expect(pressed, ['ask', 'ask']);
      });

      testWidgets('without a session says to open one, and takes no press', (
        tester,
      ) async {
        for (final project in ['/p/app', null]) {
          await pump(
            tester,
            project: project,
            sessionShown: false,
            onAskOutside: ask,
          );
          expect(
            find.text(
              'Открой сессию, и она покажет здесь очередь другой программы',
            ),
            findsOneWidget,
          );
          await tester.tap(hint);
          expect(pressed, isEmpty);
        }
        await mouseOn(tester, hint);
        expect(find.byType(OutsideHintCard), findsNothing);
      });

      testWidgets('is not there when it is of no use', (tester) async {
        await pump(tester);
        expect(hint, findsNothing, reason: 'one is shown already');
        await pump(tester, onAskOutside: ask, onShowAll: () {});
        expect(hint, findsNothing, reason: 'another block is tall');
        await pump(tester, queues: null, onAskOutside: ask);
        expect(hint, findsNothing, reason: 'an old helper');
      });

      testWidgets('its card says what a press does, and goes with it', (
        tester,
      ) async {
        final card = find.byType(OutsideHintCard);
        await pump(tester, onAskOutside: ask);
        final mouse = await mouseOn(tester, hint);
        expect(card, findsOneWidget);
        await pump(tester);
        await tester.pump();
        expect(card, findsNothing);

        await mouse.moveTo(Offset.zero);
        await pump(tester, onAskOutside: ask);
        await mouse.moveTo(tester.getCenter(hint));
        await tester.pump();
        expect(card, findsOneWidget);
        await pump(tester, sessionShown: false, onAskOutside: ask);
        await tester.pump();
        expect(card, findsNothing, reason: 'nothing to press');
      });
    });

    testWidgets('who stands: a session, a terminal, someone else\'s', (
      tester,
    ) async {
      Future<void> of(Map<String, Object?> holder) => pump(
        tester,
        queues: [
          read(queueJson(holders: [holder])),
        ],
      );
      await of(holder(session: 'claude-1'));
      expect(find.textContaining('app-149'), findsOneWidget);
      await of(holder());
      expect(find.textContaining('терминал'), findsOneWidget);
      await of(holder(foreign: true));
      expect(find.textContaining('чужая сессия'), findsOneWidget);
    });

    testWidgets('its keys are its own', (tester) async {
      expect(QueuesBlock.ownsKey('queue:$id'), isTrue);
      expect(LoadDeskBlock.ownsKey('queue:$id'), isFalse);
      expect(QueuesBlock.ownsKey('run:t1'), isFalse);
      expect(QueuesBlock.ownsKey(null), isFalse);
    });

    test('the tab counts who waits in the project\'s queues', () {
      final queues = [
        read(queueJson(waiting: [waiter('a', 1), waiter('b', 2)])),
        read(queueJson(name: 'deploy', waiting: [waiter('c', 1)])),
        read(queueJson(project: '/p/other', waiting: [waiter('d', 1)])),
      ];
      expect(commandsWaitingIn(queues, '/p/app'), 3);
      expect(commandsWaitingIn(queues, null), 0);
      expect(commandsWaitingIn(null, '/p/app'), 0);
    });
  });

  group('the owner\'s hand on a queue', () {
    testWidgets('holds the very queue it is pressed on', (tester) async {
      await pump(
        tester,
        queues: [
          read(queueJson(name: 'deploy', held: true)),
          read(queueJson()),
        ],
      );
      expect(find.text('придержана'), findsOneWidget);
      await tester.tap(find.byKey(const Key('queue:$id\u0000load-hold')));
      expect(pressed, ['landing set_load_hold {held: true}']);
    });

    testWidgets('stops the command with a place, not the one that waits', (
      tester,
    ) async {
      await pump(
        tester,
        queues: [
          read(
            queueJson(
              holders: [holder()],
              waiting: [waiter('a', 1), waiter('b', 2)],
            ),
          ),
        ],
      );
      final stops = find.byWidgetPredicate(
        (widget) =>
            widget is RowAction && widget.tooltip == 'Остановить команду',
      );
      expect(stops, findsOneWidget);
      await tester.tap(stops);
      expect(pressed, ['stop landing t1 kill false']);

      // The command is on the card alone: the row says the label and where.
      expect(find.textContaining('scripts/land.sh'), findsNothing);
      await mouseOn(tester, find.textContaining('land.sh a'));
      expect(find.text('scripts/land.sh'), findsOneWidget);
      expect(inCard(find.byType(RowAction)), findsNWidgets(2));
      await tester.tap(inCard(find.byType(RowAction)).last);
      expect(pressed.last, startsWith('landing set_load_order'));
    });

    testWidgets('the card of a command tells of no share: a queue gives none', (
      tester,
    ) async {
      await pump(
        tester,
        queues: [
          read(
            queueJson(
              holders: [
                holder(share: {'cpus': 6, 'memory_mb': 4096}),
              ],
            ),
          ),
        ],
      );
      await mouseOn(tester, find.textContaining('land.sh t1'));
      expect(find.text('scripts/land.sh'), findsOneWidget);
      expect(find.textContaining('Доля'), findsNothing);
    });

    testWidgets('its card says by what it was allowed and removes it', (
      tester,
    ) async {
      await pump(tester, queues: [read(queueJson())]);
      await mouseOn(tester, find.text('landing'));
      final card = find.byType(QueueHoverCard);
      Finder says(String words) =>
          find.descendant(of: card, matching: find.text(words));
      expect(says('Мест: 1, свободно'), findsOneWidget);
      expect(says('«да, заводи»'), findsOneWidget);
      expect(says('Просила сессия app-12'), findsOneWidget);
      await tester.tap(find.byKey(const Key('queue-remove-$id')));
      expect(pressed, ['remove landing']);
    });

    testWidgets('one somebody stands in cannot be removed', (tester) async {
      await pump(
        tester,
        queues: [
          read(queueJson(holders: [holder()])),
        ],
      );
      await mouseOn(tester, find.text('landing'));
      final bin = tester.widget<RowAction>(
        find.byKey(const Key('queue-remove-$id')),
      );
      expect(bin.onPressed, isNull);
      expect(bin.tooltip, 'Убрать очередь можно, когда в ней никто не стоит');
    });

    testWidgets('the card goes with its queue', (tester) async {
      await pump(tester, queues: [read(queueJson())]);
      await mouseOn(tester, find.text('landing'));
      expect(find.byType(QueueHoverCard), findsOneWidget);
      await pump(tester);
      await tester.pump();
      expect(find.byType(QueueHoverCard), findsNothing);
      expect(find.byType(CardActions), findsNothing);
    });
  });

  group('landings', () {
    const main = '/p/app\u0000@main';

    testWidgets(
      'a row is the branch landed, a section the branch it goes into',
      (tester) async {
        await pump(
          tester,
          queues: [
            read(queueJson()),
            read(
              queueJson(
                name: '@epic/checkout',
                holders: [
                  {...holder(sessionName: 'корзина'), 'label': '→ main'},
                ],
              ),
            ),
            read(
              queueJson(
                name: '@main',
                landing: landingJson(),
                waiting: [
                  {...waiter('w1', 1), 'label': 'epic/checkout'},
                ],
              ),
            ),
          ],
        );
        double top(Finder finder) => tester.getTopLeft(finder).dy;
        expect(find.textContaining('@'), findsNothing);
        expect(
          top(find.text('main')),
          lessThan(top(find.text('Вливания в эту ветку'))),
        );
        expect(
          top(find.text('Вливания в эту ветку')),
          lessThan(top(find.text('landing'))),
        );
        expect(
          find.text(
            'Вливания перебазированием, проверка: scripts/quick_check.sh',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('→ main'), findsOneWidget);
        expect(find.textContaining('main · app'), findsNothing);
        expect(find.textContaining('checkout · app'), findsNothing);
      },
    );

    testWidgets('are removed from the default branch alone', (tester) async {
      final dev = read(queueJson(name: '@dev'));
      await pump(
        tester,
        queues: [
          read(queueJson(name: '@main', landing: landingJson())),
          dev,
        ],
      );
      final mouse = await mouseOn(tester, find.text('dev'));
      expect(
        find.text('Очередь появилась сама и уйдёт, когда опустеет'),
        findsOneWidget,
      );
      expect(find.byKey(Key('queue-remove-${dev.id}')), findsNothing);
      await mouse.removePointer();
      await mouseOn(tester, find.text('main'));
      expect(find.text('Сюда вливают, если ветку не назвали'), findsOneWidget);
      await tester.tap(find.byKey(const Key('queue-remove-$main')));
      expect(pressed, ['remove @main']);
    });

    testWidgets('stay while somebody stands in any branch', (tester) async {
      await pump(
        tester,
        queues: [
          read(queueJson(name: '@main', landing: landingJson())),
          read(queueJson(name: '@dev', holders: [holder()])),
        ],
      );
      await mouseOn(tester, find.text('main'));
      final bin = tester.widget<RowAction>(
        find.byKey(const Key('queue-remove-$main')),
      );
      expect(bin.onPressed, isNull);
      expect(
        bin.tooltip,
        'Убрать вливания можно, когда ни в одной ветке никто не стоит',
      );
    });

    testWidgets('a command of the project\'s own does not hold them', (
      tester,
    ) async {
      await pump(
        tester,
        queues: [
          read(queueJson(name: '@main', landing: landingJson())),
          read(queueJson(holders: [holder()])),
        ],
      );
      await mouseOn(tester, find.text('main'));
      final bin = tester.widget<RowAction>(
        find.byKey(const Key('queue-remove-$main')),
      );
      expect(bin.onPressed, isNotNull);
    });

    testWidgets('the owner sees the command they allow', (tester) async {
      QueueProposal of(
        String kind,
        Map<String, Object?>? landing,
        Map<String, Object?>? was,
      ) => asks(
        queueProposalJson(
          id: kind,
          kind: kind,
          name: '@',
          places: null,
          purpose: null,
          landing: landing,
          landingWas: was,
        ),
      );
      await pump(tester, proposals: [of('make', landingJson(), null)]);
      expect(find.text('Разрешить вливания через Saqlume'), findsOneWidget);
      expect(
        find.textContaining('По умолчанию в main, перебазированием'),
        findsOneWidget,
      );
      expect(find.text('Проверка: scripts/quick_check.sh'), findsOneWidget);
      expect(find.text('Очереди других веток появятся сами'), findsOneWidget);

      await pump(
        tester,
        proposals: [
          of('change', landingJson(by: 'merge', check: null), landingJson()),
        ],
      );
      expect(find.text('Изменить вливания'), findsOneWidget);
      expect(find.textContaining('в main, слиянием'), findsOneWidget);
      expect(find.text('Без проверки'), findsOneWidget);
      expect(
        find.text(
          'Было: в main, перебазированием, проверка: scripts/quick_check.sh',
        ),
        findsOneWidget,
      );

      await pump(tester, proposals: [of('remove', null, landingJson())]);
      expect(find.text('Убрать вливания через Saqlume'), findsOneWidget);
      expect(find.text('Проверка: scripts/quick_check.sh'), findsOneWidget);
      expect(find.textContaining('Было:'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('what a session asks', () {
    const allow = Key('queue-allow-ask-1');
    const decline = Key('queue-decline-ask-1');
    const armed = Duration(seconds: 1);

    testWidgets('is allowed or declined by the owner\'s press', (tester) async {
      await pump(tester, proposals: [asks(queueProposalJson())]);
      expect(find.text('Завести landing'), findsOneWidget);
      expect(find.textContaining('app-12'), findsOneWidget);
      expect(
        find.textContaining('1 место · Вливание в main, по одному'),
        findsOneWidget,
      );
      await tester.pump(armed);
      await tester.tap(find.byKey(allow));
      await tester.tap(find.byKey(decline));
      expect(pressed, ['answer ask-1 true', 'answer ask-1 false']);
    });

    testWidgets('takes no press right after it came or moved', (tester) async {
      final alerts = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemSound.play') alerts.add(call.arguments);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final first = asks(queueProposalJson());
      await pump(tester, proposals: [first]);
      await tester.tap(find.byKey(allow));
      expect(pressed, isEmpty);
      expect(alerts, contains('SystemSoundType.alert'));

      await tester.pump(armed);
      // Another comes above: «Allow» of the first is now somewhere else.
      await pump(
        tester,
        proposals: [
          asks(queueProposalJson(id: 'ask-0', name: 'deploy')),
          first,
        ],
      );
      await tester.tap(find.byKey(allow));
      expect(pressed, isEmpty);
      await tester.pump(armed);
      await tester.tap(find.byKey(allow));
      expect(pressed, ['answer ask-1 true']);
    });

    testWidgets('takes no press right after a sentence over it came or went', (
      tester,
    ) async {
      final asked = [
        asks(queueProposalJson(id: 'ask-0', name: 'deploy')),
        asks(queueProposalJson()),
      ];
      const busy = (project: '/p/app', said: 'Очередь занята');
      await pump(tester, proposals: asked);
      await tester.pump(armed);
      // Under the neighbour above, at the top of the block, and gone again.
      for (final problems in [
        {'ask-0': busy},
        {'ask-9': busy},
        <String, QueueProblem>{},
      ]) {
        pressed.clear();
        await pump(tester, proposals: asked, problems: problems);
        await tester.tap(find.byKey(allow));
        expect(pressed, isEmpty, reason: '$problems');
        await tester.pump(armed);
        await tester.tap(find.byKey(allow));
        expect(pressed, ['answer ask-1 true'], reason: '$problems');
      }
    });

    testWidgets('its name is read to the end on a narrow panel', (
      tester,
    ) async {
      const name = 'merge-windows-production-environment-012';
      await pump(
        tester,
        proposals: [asks(queueProposalJson(name: name))],
        // The buttons want more than the panel's least 260 points in the
        // cases' square glyphs.
        width: 320,
      );
      final title = find.text('Завести $name');
      final words = tester.renderObject<RenderParagraph>(title);
      expect(words.didExceedMaxLines, isFalse);
      expect(words.size.height, greaterThan(20));
      // The heading grew with it: nothing is drawn over what stands under.
      final heading = tester.getRect(
        find.byKey(const ValueKey('section-heading-queue-ask-ask-1')),
      );
      expect(tester.getRect(title).bottom, lessThanOrEqualTo(heading.bottom));
      expect(
        tester.getTopLeft(find.textContaining('1 место')).dy,
        greaterThanOrEqualTo(heading.bottom),
      );
      await tester.pump(armed);
    });

    /// Another block of the tab comes over this one, or goes (task 547).
    testWidgets('takes no press right after the block itself moved', (
      tester,
    ) async {
      final proposals = [asks(queueProposalJson())];
      await pump(tester, proposals: proposals);
      await tester.pump(armed);
      for (final above in [60.0, 0.0]) {
        pressed.clear();
        await pump(tester, proposals: proposals, above: above);
        await tester.tap(find.byKey(allow));
        expect(pressed, isEmpty, reason: '$above');
        await tester.pump(armed);
        await tester.tap(find.byKey(allow));
        expect(pressed, ['answer ask-1 true'], reason: '$above');
      }
    });

    /// The button takes a press as the pointer goes up: one begun too soon is
    /// refused however long it is held, and the next one is taken.
    testWidgets('takes no press begun too soon and let go later', (
      tester,
    ) async {
      await pump(tester, proposals: [asks(queueProposalJson())]);
      final press = await tester.startGesture(
        tester.getCenter(find.byKey(allow)),
      );
      await tester.pump(armed);
      await press.up();
      await tester.pump();
      expect(pressed, isEmpty);
      await tester.tap(find.byKey(allow));
      expect(pressed, ['answer ask-1 true']);
    });

    testWidgets('rests while the answer is on its way', (tester) async {
      await pump(
        tester,
        proposals: [asks(queueProposalJson())],
        answered: {'ask-1'},
      );
      await tester.pump(armed);
      expect(tester.widget<FilledButton>(find.byKey(allow)).onPressed, isNull);
      expect(
        tester.widget<OutlinedButton>(find.byKey(decline)).onPressed,
        isNull,
      );
    });

    testWidgets('a change says what it was', (tester) async {
      await pump(
        tester,
        queues: [read(queueJson())],
        proposals: [
          asks(
            queueProposalJson(
              kind: 'change',
              places: 2,
              placesWas: 1,
              purpose: 'Вливания',
              purposeWas: 'Вливание в main, по одному',
            ),
          ),
        ],
      );
      expect(find.text('Изменить landing'), findsOneWidget);
      expect(find.textContaining('мест: 1 → 2 · Вливания'), findsOneWidget);
      expect(find.text('Было: Вливание в main, по одному'), findsOneWidget);
      await tester.pump(armed);
    });

    testWidgets('one of the project\'s file names the file, not a session', (
      tester,
    ) async {
      await pump(
        tester,
        proposals: [asks(queueProposalJson(sessionName: null, fromFile: true))],
      );
      expect(
        find.textContaining('изменено в .saqlume/queues.json'),
        findsOneWidget,
      );
      expect(find.byKey(allow), findsOneWidget);
      await tester.pump(armed);
    });

    testWidgets('one to remove says what it is', (tester) async {
      await pump(
        tester,
        queues: [read(queueJson())],
        proposals: [
          asks(
            queueProposalJson(
              kind: 'remove',
              places: null,
              purpose: null,
              placesWas: 1,
              purposeWas: 'Вливание в main, по одному',
            ),
          ),
        ],
      );
      expect(find.text('Убрать landing'), findsOneWidget);
      expect(find.textContaining('1 место · Вливание'), findsOneWidget);
      expect(find.textContaining('Было:'), findsNothing);
      await tester.pump(armed);
    });
  });

  /// Task 598: «каждая очередь своим блоком с возможностью смены цвета.
  /// перемещение блоков только внутри Очередей».
  group('each queue is a block of its own', () {
    ProjectQueues kept() => window.layout.keptQueues.at('/p/app');
    Finder heading(String name) =>
        find.byKey(ValueKey('section-heading-queue:/p/app\u0000$name'));
    CompactSection section(WidgetTester tester, String name) => tester
        .widget<CompactBlock>(find.byType(CompactBlock))
        .rows
        .whereType<CompactSection>()
        .firstWhere((section) => section.label == name);
    double top(WidgetTester tester, String name) =>
        tester.getTopLeft(heading(name)).dy;

    testWidgets('under a heading that names the project', (tester) async {
      await pump(tester, queues: [read(queueJson())]);
      expect(find.text('Очереди · app'), findsOneWidget);
      await pump(tester, project: null);
      expect(find.text('Очереди'), findsOneWidget);
    });

    testWidgets('a press on its heading folds it, and the rows go with '
        'their card', (tester) async {
      final queues = [
        read(queueJson(holders: [holder()])),
      ];
      await pump(tester, queues: queues);
      await mouseOn(tester, find.textContaining('land.sh t1'));
      expect(find.text('scripts/land.sh'), findsOneWidget);
      await tester.tap(heading('landing'));
      await tester.pumpAndSettle();
      expect(kept().folded, {'landing'});
      expect(find.textContaining('land.sh t1'), findsNothing);
      expect(find.text('Вливание в main, по одному'), findsNothing);
      expect(find.text('scripts/land.sh'), findsNothing);
      expect(find.text('1 из 1'), findsOneWidget);

      await tester.tap(heading('landing'));
      await tester.pumpAndSettle();
      expect(kept().isEmpty, isTrue);
      expect(find.text('Вливание в main, по одному'), findsOneWidget);
    });

    testWidgets('folded, it is held by its button and stays folded', (
      tester,
    ) async {
      window.setQueueFolded(
        '/p/app',
        'landing',
        panel: PanelTab.queues,
        folded: true,
      );
      await pump(tester, queues: [read(queueJson())]);
      await tester.tap(find.byKey(const Key('queue:$id\u0000load-hold')));
      await tester.pump();
      expect(pressed, ['landing set_load_hold {held: true}']);
      expect(kept().folded, {'landing'});
    });

    testWidgets('folded, it says what a press on its heading could not do', (
      tester,
    ) async {
      window.setQueueFolded(
        '/p/app',
        'landing',
        panel: PanelTab.queues,
        folded: true,
      );
      final queue = read(queueJson(holders: [holder()]));
      final presses = LoadDeskPresses(
        shown: () => queue.desk,
        ask: (type, _) => Future.error(type),
        changed: () {},
        after: (limit, end) => () {},
        words: () => lookupAppLocalizations(const Locale('ru')),
        describe: (error) => '$error',
      );
      await presses.setHold(true);
      await presses.stop(queue.desk.holders.single.token, kill: false);
      expect(presses.problems, hasLength(2));
      await pump(
        tester,
        queues: [queue],
        problems: {id: (project: '/p/app', said: 'Очередь занята')},
        presses: presses,
      );
      expect(find.text('Очередь занята'), findsOneWidget);
      expect(find.textContaining('set_load_hold'), findsOneWidget);
      expect(find.textContaining('stop_load_run'), findsNothing);
      expect(find.textContaining('land.sh t1'), findsNothing);
    });

    testWidgets('its card colours it, and gives the grey back', (tester) async {
      final queues = [read(queueJson()), read(queueJson(name: 'deploy'))];
      await pump(tester, queues: queues);
      expect(section(tester, 'landing').byOwner, isFalse);
      final grey = section(tester, 'landing').tint;
      await mouseOn(tester, find.text('landing'));
      const circle = Key('section-colour-queue:$id');
      await tester.tap(find.byKey(circle));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('section-colour-reset-queue:$id')),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('section-colour-queue:$id-green')));
      await tester.pumpAndSettle();
      expect(kept().colours, {'landing': SectionHue.green});
      expect(section(tester, 'landing').byOwner, isTrue);
      expect(
        section(tester, 'landing').tint,
        sectionHueColour(SectionHue.green, Brightness.light),
      );
      expect(section(tester, 'deploy').tint, grey);
      expect(
        find.byKey(const Key('section-colour-queue:$id-green')),
        findsNothing,
      );

      await tester.tap(find.byKey(circle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('section-colour-reset-queue:$id')));
      await tester.pumpAndSettle();
      expect(kept().isEmpty, isTrue);
      expect(section(tester, 'landing').tint, grey);
    });

    /// Takes the heading of [name] and holds it over the upper or the lower
    /// half of [onto].
    Future<TestGesture> carry(
      WidgetTester tester,
      String name,
      String onto, {
      required bool before,
    }) async {
      final mouse = await tester.startGesture(
        tester.getCenter(heading(name)),
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await tester.pump();
      await mouse.moveBy(const Offset(0, 20));
      await tester.pump();
      final target = tester.getRect(
        find.byKey(ValueKey('section-clip-queue:/p/app\u0000$onto')),
      );
      await mouse.moveTo(
        before
            ? target.topCenter + const Offset(0, 4)
            : target.bottomCenter - const Offset(0, 4),
      );
      await tester.pump();
      return mouse;
    }

    testWidgets('is carried by its heading among the others', (tester) async {
      final queues = [
        for (final name in ['a', 'b', 'c']) read(queueJson(name: name)),
      ];
      await pump(tester, queues: queues);
      final mouse = await carry(tester, 'c', 'a', before: true);
      expect(
        find.byKey(const ValueKey('section-drop-queue:/p/app\u0000a')),
        findsOneWidget,
      );
      await mouse.up();
      await tester.pumpAndSettle();
      expect(kept().order, ['c', 'a', 'b']);
      expect(top(tester, 'c'), lessThan(top(tester, 'a')));
      expect(top(tester, 'a'), lessThan(top(tester, 'b')));

      final back = await carry(tester, 'a', 'c', before: false);
      expect(
        find.byKey(const ValueKey('section-drop-queue:/p/app\u0000c')),
        findsNothing,
        reason: 'it stands there already',
      );
      await back.up();
      await tester.pumpAndSettle();
      expect(kept().order, ['c', 'a', 'b']);
    });

    // Review 1 of the task: what came over the target made it anew, and the
    // press let go without another move was lost.
    testWidgets('one come over it while another is carried onto it loses no '
        'carry', (tester) async {
      final queues = [
        for (final name in ['b', 'c']) read(queueJson(name: name)),
      ];
      await pump(tester, queues: queues);
      final mouse = await carry(tester, 'c', 'b', before: true);
      await pump(
        tester,
        queues: [
          read(queueJson(name: '@new')),
          ...queues,
        ],
        proposals: [asks(queueProposalJson(name: 'deploy'))],
      );
      expect(
        find.byKey(const ValueKey('section-drop-queue:/p/app\u0000b')),
        findsOneWidget,
      );
      await mouse.up();
      await tester.pumpAndSettle();
      expect(kept().order, ['@new', 'c', 'b']);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('the others gone while it is carried, it is let go quietly', (
      tester,
    ) async {
      await pump(
        tester,
        queues: [
          read(queueJson(name: 'a')),
          read(queueJson(name: 'b')),
        ],
      );
      final mouse = await carry(tester, 'b', 'a', before: true);
      await pump(tester, queues: [read(queueJson(name: 'a'))]);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(kept().isEmpty, isTrue);
      expect(find.byType(CompactBlock), findsOneWidget);
    });

    testWidgets('one alone is carried nowhere, and so is what a session asks', (
      tester,
    ) async {
      await pump(
        tester,
        queues: [read(queueJson())],
        proposals: [asks(queueProposalJson(name: 'deploy'))],
      );
      expect(section(tester, 'landing').carry, isNull);
      final asked = tester
          .widget<CompactBlock>(find.byType(CompactBlock))
          .rows
          .whereType<CompactSection>()
          .first;
      expect(asked.folds, isFalse);
      expect(asked.carry, isNull);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('while another block has the tab they are headings alone, and '
        'a press opens the one pressed', (tester) async {
      window.setQueueFolded(
        '/p/app',
        'b',
        panel: PanelTab.queues,
        folded: true,
      );
      var asked = 0;
      final queues = [read(queueJson(name: 'a')), read(queueJson(name: 'b'))];
      await pump(tester, queues: queues, onShowAll: () => asked++);
      expect(find.text('Вливание в main, по одному'), findsNothing);
      expect(kept().folded, {'b'});
      await tester.tap(heading('b'));
      expect(asked, 1);
      expect(kept().folded, isEmpty);
      await pump(tester, queues: queues);
      expect(find.text('Вливание в main, по одному'), findsNWidgets(2));
    });

    testWidgets('its card says how many wait', (tester) async {
      await pump(
        tester,
        queues: [
          read(
            queueJson(
              holders: [holder()],
              waiting: [waiter('a', 1), waiter('b', 2)],
            ),
          ),
        ],
      );
      await mouseOn(tester, find.text('landing'));
      expect(find.text('Занято мест: 1 из 1, ждут 2'), findsOneWidget);
    });
  });

  testWidgets('what a press could not do stands with its queue, and at the top '
      'once that is gone', (tester) async {
    final problems = {
      id: (project: '/p/app', said: 'Очередь занята'),
      'ask-9': (project: '/p/app', said: 'Предложения уже нет'),
      'ask-8': (project: '/p/other', said: 'Чужое'),
    };
    await pump(tester, queues: [read(queueJson())], problems: problems);
    double top(String words) => tester.getTopLeft(find.text(words)).dy;
    expect(top('Предложения уже нет'), lessThan(top('landing')));
    expect(top('Очередь занята'), greaterThan(top('landing')));
    expect(find.text('Чужое'), findsNothing);
    await tester.tap(find.byKey(const Key('queue-problem-dismiss-$id')));
    expect(pressed, ['dismiss $id']);

    await pump(tester, problems: problems);
    expect(find.text('Очередь занята'), findsOneWidget);
  });

  test('the project is the one the helper names: through links', () {
    final root = Directory.systemTemp.createTempSync('queues_block_test');
    addTearDown(() => root.deleteSync(recursive: true));
    final real = Directory('${root.path}/real')..createSync();
    Link('${root.path}/link').createSync(real.path);
    shown.show('${root.path}/link');
    expect(shown.queueProject, real.resolveSymbolicLinksSync());
    shown.show('/nowhere/at/all');
    expect(shown.queueProject, '/nowhere/at/all');
    shown.show(null);
    expect(shown.queueProject, isNull);
  });
}

/// The panel's side of a block's card, as the panel takes it: the row's key
/// while the pointer is on it, the card it builds and the buttons it hands.
class _StandIn extends StatefulWidget {
  const _StandIn({required this.block, this.width = 400});

  /// The block's width. The lines of the reasons past the queue want more
  /// than 400 points in the cases' square glyphs; whether they fit the panel
  /// is `load_desk_block_width_test.dart`'s question, in the panel's font.
  final double width;

  final Widget Function(
    String? cardFor,
    void Function(
      String? key,
      Rect row,
      WidgetBuilder? card,
      RowCardActions? actions,
    )
    onHover,
    VoidCallback onCardChanged,
    VoidCallback onCloseCard,
  )
  block;

  @override
  State<_StandIn> createState() => _StandInState();
}

class _StandInState extends State<_StandIn> {
  String? _key;
  WidgetBuilder? _card;
  RowCardActions? _actions;

  void _hover(String? key, Rect row, WidgetBuilder? card, RowCardActions? a) {
    // Leaving a row keeps its card, as the panel's does while the pointer
    // walks to it.
    if (key == null) return;
    setState(() {
      _key = key;
      _card = card;
      _actions = a;
    });
  }

  /// As the panel's: the block says it from its `didUpdateWidget`, inside
  /// a build, and the card is drawn again after that frame.
  void _changed() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
      return;
    }
    if (mounted) setState(() {});
  }

  void _close() => setState(() {
    _key = null;
    _card = null;
    _actions = null;
  });

  @override
  Widget build(BuildContext context) {
    final card = _card;
    final actions = _actions;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Wider than the panel: the cases' glyphs are squares of the point
        // size, wider than the panel's font, and what fits is the budget's
        // question below, not theirs.
        SizedBox(
          width: widget.width,
          child: widget.block(_key, _hover, _changed, _close),
        ),
        if (card != null)
          SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Builder(builder: card),
                if (actions != null)
                  Builder(
                    builder: (context) =>
                        CardActions(children: actions.build(context)),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
