import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart' show QueueProblem;
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/app/outside_queue_answer.dart';
import 'package:saqlume/app/outside_queue_command.dart';
import 'package:saqlume/app/outside_queues.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/outside_queue.dart';
import 'package:saqlume/core/model/project_queue.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/blocks/load_desk_rows.dart' show LoadPlaceMark;
import 'package:saqlume/panel/blocks/outside_queues_block.dart';
import 'package:saqlume/panel/compact_block.dart';

import '../support/snapshot_fixtures.dart';

/// The block of the queues other programs keep (task 604): what their
/// commands said, what went wrong with them, and what sessions ask.
/// The clock reads in the zone of the machine, so the cases pin UTC:
/// `TZ=UTC flutter test`.
void main() {
  final now = DateTime.utc(2026, 12, 29, 14, 20);

  final known = AgentSession.fromJson(
    agentSessionJson(id: 'claude-1', vendor: 'claude', name: 'sq#604')
      ..['conversation_id'] = 'conv-1',
  );

  OutsideQueue queue([String name = 'cluster']) =>
      OutsideQueue.tryFromJson(outsideQueueJson(name: name))!;

  QueueProposal asks({
    String kind = 'make',
    String? outside = 'cluster list --json',
    String? was,
    String project = '',
  }) => QueueProposal.tryFromJson(
    queueProposalJson(
      kind: kind,
      project: project,
      name: 'cluster',
      places: null,
      purpose: null,
      outside: outside,
      outsideWas: was,
      session: 'claude-1',
    ),
  )!;

  OutsideJob job(
    String id, {
    String title = 'flutter test',
    String? place = 'mac2',
    bool anyPlace = false,
    String? folder,
    OutsideSession? session,
  }) => OutsideJob(
    id: id,
    title: title,
    place: place,
    anyPlace: anyPlace,
    sent: DateTime.utc(2026, 12, 29, 14, 2),
    folder: folder,
    session: session,
  );

  OutsideQueueState said(OutsideAnswer answer, [OutsideTrouble? trouble]) =>
      OutsideQueueState(
        answer: answer,
        answeredAt: DateTime.utc(2026, 12, 29, 14, 5),
        trouble: trouble,
      );

  late List<String> pressed;
  setUp(() => pressed = []);

  Future<void> pump(
    WidgetTester tester, {
    List<OutsideQueue>? queues,
    OutsideQueueState? state,
    Map<String, OutsideQueueState>? states,
    AgentSession? session,
    String home = '/nowhere',
    bool folded = false,
    List<QueueProposal> proposals = const [],
    Map<String, QueueProblem> problems = const {},
    bool answered = false,
    double width = 460,
  }) => withClock(
    Clock.fixed(now),
    () => tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ru'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: _StandIn(
              width: width,
              block: (cardFor, onHover, onCardChanged, onCloseCard) =>
                  BlockFold(
                    folded: folded,
                    onFold: ({required folded}) {},
                    child: OutsideQueuesBlock(
                      queues: queues ?? [queue()],
                      stateOf: (name) => states == null ? state : states[name],
                      proposals: proposals,
                      problems: problems,
                      agents: [session ?? known],
                      sessionOf: (id) =>
                          id == known.id ? session ?? known : null,
                      link: (
                        markOf: (context, id) => null,
                        open: (id) => pressed.add('open $id'),
                      ),
                      home: home,
                      answered: (_) => answered,
                      onAnswer: (proposal, {required allow}) =>
                          pressed.add('$allow ${proposal.id}'),
                      onRemove: (name) => pressed.add('remove $name'),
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
    ),
  );

  Future<void> mouseOn(WidgetTester tester, Finder target) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await withClock(Clock.fixed(now), () async {
      await mouse.moveTo(tester.getCenter(target));
      await tester.pump();
    });
  }

  Finder says(String words) => find.textContaining(words, findRichText: true);
  Finder row(String key) => find.byKey(ValueKey('outside:cluster/$key'));
  Finder inRow(String key, String words) =>
      find.descendant(of: row(key), matching: says(words));
  double top(WidgetTester tester, Finder what) => tester.getTopLeft(what).dy;

  testWidgets('a job that runs stands over those that wait, each with whose '
      'it is and where', (tester) async {
    await pump(
      tester,
      state: said(
        OutsideAnswer(
          running: [
            job(
              '91',
              session: const OutsideSession(agent: 'claude', id: 'conv-1'),
            ),
          ],
          waiting: [
            job('92', folder: '/work/app'),
            job('93', place: null, anyPlace: true),
          ],
        ),
      ),
    );
    expect(says('идёт 1 · ждут 2'), findsOneWidget);
    expect(inRow('job/91', 'sq#604'), findsOneWidget);
    expect(inRow('job/91', 'mac2'), findsOneWidget);
    expect(inRow('job/92', 'терминал'), findsOneWidget);
    expect(inRow('job/92', 'на mac2'), findsOneWidget);
    expect(inRow('job/93', 'на любой'), findsOneWidget);
    expect(top(tester, row('job/91')), lessThan(top(tester, row('job/92'))));
    expect(top(tester, row('job/92')), lessThan(top(tester, row('job/93'))));

    await tester.tap(row('job/91'));
    expect(pressed, ['open claude-1']);
  });

  testWidgets('the project of a session in the main checkout is told by its '
      'folder', (tester) async {
    final home = Directory.systemTemp.createTempSync('outside-block');
    addTearDown(() => home.deleteSync(recursive: true));
    Directory('${home.path}/d/tez/.git').createSync(recursive: true);
    Directory('${home.path}/d/tez/lib').createSync();
    await pump(
      tester,
      home: home.path,
      session: AgentSession.fromJson(
        agentSessionJson(
          id: 'claude-1',
          vendor: 'claude',
          name: 'sq#604',
          cwd: '~/d/tez/lib',
          cwdBasename: 'lib',
        )..['conversation_id'] = 'conv-1',
      ),
      state: said(
        OutsideAnswer(
          running: [
            job(
              '91',
              session: const OutsideSession(agent: 'claude', id: 'conv-1'),
            ),
          ],
        ),
      ),
    );
    await mouseOn(tester, row('job/91'));
    expect(find.text('tez'), findsOneWidget);
  });

  testWidgets('folded, its heading says the numbers', (tester) async {
    final busy = said(
      OutsideAnswer(running: [job('1')], waiting: [job('2'), job('3')]),
    );
    await pump(tester, state: busy, folded: true);
    expect(row('job/1'), findsNothing);
    expect(says('· идёт 1 · ждут 2'), findsOneWidget);
    // Open, the queue's own heading says them, and the block's does not.
    await pump(tester, state: busy);
    expect(says('идёт 1 · ждут 2'), findsOneWidget);
    expect(says('· идёт 1 · ждут 2'), findsNothing);

    await pump(tester, state: said(const OutsideAnswer()), folded: true);
    expect(says('· пусто'), findsOneWidget);
    await pump(tester, folded: true);
    expect(says('·'), findsNothing);
  });

  testWidgets('folded, several queues are told together, and what is wrong '
      'with any', (tester) async {
    final queues = [queue(), queue('ci'), queue('far')];
    final states = {
      'cluster': said(OutsideAnswer(running: [job('1')])),
      'ci': said(
        OutsideAnswer(
          running: [job('1')],
          waiting: [job('2')],
          moreWaiting: true,
        ),
      ),
      'far': said(OutsideAnswer(running: [job('7')]), const OutsideAway()),
    };
    await pump(tester, queues: queues, states: states, folded: true);
    expect(says('· идут 2 · ждут 1+ · нет связи'), findsOneWidget);
    await pump(
      tester,
      queues: queues,
      states: {
        ...states,
        'far': said(
          const OutsideAnswer(places: [OutsidePlace(name: 'mac', busy: true)]),
        ),
      },
      folded: true,
    );
    expect(says('· идут 2 · ждут 1+ · занято: mac'), findsOneWidget);
    await pump(
      tester,
      queues: queues,
      states: {
        for (final name in ['cluster', 'ci', 'far'])
          name: said(const OutsideAnswer()),
      },
      folded: true,
    );
    expect(says('· пусто'), findsOneWidget);
  });

  testWidgets('folded, a queue that names none of those waiting still says '
      'there may be more', (tester) async {
    await pump(
      tester,
      queues: [queue(), queue('ci')],
      states: {
        'cluster': said(OutsideAnswer(waiting: [job('1')])),
        'ci': said(const OutsideAnswer(moreWaiting: true)),
      },
      folded: true,
    );
    expect(says('· ждут 1+'), findsOneWidget);
  });

  testWidgets('the numbers count the jobs that are not shown', (tester) async {
    List<Object?> jobs(int count) => [
      for (var at = 0; at < count; at++) {'id': '$at', 'title': 'make'},
    ];
    final long = said(
      OutsideAnswer.read(
        jsonEncode({
          'saqlume_queue': 1,
          'running': jobs(201),
          'waiting': jobs(1),
        }),
      ),
    );
    await pump(tester, state: long, folded: true);
    expect(says('· идёт 201 · ждёт 1'), findsOneWidget);
    await pump(
      tester,
      queues: [queue(), queue('ci')],
      states: {'cluster': long, 'ci': long},
      folded: true,
    );
    expect(says('· идут 402 · ждут 2'), findsOneWidget);
  });

  testWidgets('a session that is gone keeps the name the queue tells, and '
      'one with none is said to be closed', (tester) async {
    await pump(
      tester,
      state: said(
        OutsideAnswer(
          running: [
            job(
              '1',
              session: const OutsideSession(
                agent: 'claude',
                id: 'gone',
                name: 'hb#12',
              ),
            ),
            job(
              '2',
              session: const OutsideSession(agent: 'claude', id: 'x'),
            ),
            // The same id of another agent's is another session.
            job(
              '3',
              session: const OutsideSession(agent: 'codex', id: 'conv-1'),
            ),
          ],
        ),
      ),
    );
    expect(inRow('job/1', 'hb#12'), findsOneWidget);
    expect(inRow('job/2', 'закрытая сессия'), findsOneWidget);
    expect(inRow('job/3', 'закрытая сессия'), findsOneWidget);
  });

  testWidgets('a queue with nothing in it stands and says so', (tester) async {
    await pump(tester, state: said(const OutsideAnswer()));
    expect(find.text('cluster'), findsOneWidget);
    expect(find.text('пусто'), findsOneWidget);
  });

  testWidgets('before the first answer it says nothing, then that it waits', (
    tester,
  ) async {
    await pump(tester, state: const OutsideQueueState());
    expect(find.text('cluster'), findsOneWidget);
    expect(find.text('пусто'), findsNothing);
    await pump(tester, state: const OutsideQueueState(slow: true));
    expect(find.text('жду ответа'), findsOneWidget);
  });

  testWidgets('a place taken by something not named is said, with jobs beside '
      'it or none', (tester) async {
    const taken = OutsidePlace(name: 'mac2', busy: true);
    await pump(tester, state: said(const OutsideAnswer(places: [taken])));
    expect(find.text('занято: mac2'), findsOneWidget);
    expect(find.text('пусто'), findsNothing);
    await pump(
      tester,
      state: said(
        OutsideAnswer(
          places: [taken],
          running: [job('1', place: 'mac')],
        ),
      ),
    );
    expect(row('taken'), findsOneWidget);
    expect(inRow('taken', 'mac2'), findsOneWidget);
  });

  testWidgets('jobs whose number is not known have none', (tester) async {
    await pump(
      tester,
      state: said(OutsideAnswer(waiting: [job('7')], moreWaiting: true)),
    );
    expect(find.text('ждут 1+'), findsOneWidget);
    expect(row('more'), findsOneWidget);
    expect(
      find.descendant(of: row('job/7'), matching: find.text('1')),
      findsNothing,
    );
    await mouseOn(tester, row('job/7'));
    expect(says('Ждёт, задача 7'), findsOneWidget);
  });

  testWidgets('jobs whose order is not promised have no number, and none are '
      'said to stand before them', (tester) async {
    await pump(
      tester,
      state: said(OutsideAnswer(waiting: [job('7'), job('8')], inOrder: false)),
    );
    expect(find.text('ждут 2'), findsOneWidget);
    expect(row('more'), findsNothing);
    expect(find.text('ждут'), findsOneWidget);
    for (final (id, number) in [('7', '1'), ('8', '2')]) {
      expect(
        find.descendant(of: row('job/$id'), matching: find.text(number)),
        findsNothing,
      );
    }
    await mouseOn(tester, row('job/7'));
    expect(says('Ждёт, задача 7'), findsOneWidget);
  });

  testWidgets('away, what was there stays under the time it was so', (
    tester,
  ) async {
    await pump(
      tester,
      state: said(OutsideAnswer(running: [job('1')]), const OutsideAway()),
    );
    expect(find.text('нет связи'), findsOneWidget);
    expect(
      find.text('Нет связи с 14:05. Ниже — то, что было тогда'),
      findsOneWidget,
    );
    expect(row('job/1'), findsOneWidget);

    await pump(tester, state: said(const OutsideAnswer(), const OutsideAway()));
    expect(find.text('Нет связи с 14:05'), findsOneWidget);
    expect(find.text('пусто'), findsNothing);

    await pump(
      tester,
      state: said(
        OutsideAnswer(running: [job('1')]),
        const OutsideBroken(OutsideLate()),
      ),
    );
    expect(inRow('then', 'Ниже — то, что было в 14:05'), findsOneWidget);

    await pump(tester, state: const OutsideQueueState(trouble: OutsideAway()));
    expect(find.text('Нет связи'), findsOneWidget);
    expect(row('then'), findsNothing);
  });

  testWidgets('what is wrong with the command is told in words', (
    tester,
  ) async {
    final troubles = <OutsideTrouble, String>{
      const OutsideBroken(
        OutsideEnded(code: 3, output: '', trouble: 'no such host'),
      ): 'с кодом 3: no such host',
      const OutsideBroken(OutsideEnded(code: 3, output: '')):
          'с кодом 3 и ничего не сказала',
      const OutsideBroken(OutsideLate()): 'не ответила за 20 с',
      const OutsideBroken(OutsideTooLong()): 'длиннее 256 КиБ',
      const OutsideBroken(OutsideNotStarted('no sh')): 'не запустилась: no sh',
      const OutsideMisread(OutsideShapeFault.notJson(2)): 'не JSON: строка 2',
      const OutsideMisread(
        OutsideShapeFault('running[0].sent', OutsideNeed.time),
      ): 'running[0].sent: нужно время с поясом',
      const OutsideMisread(OutsideShapeFault('', OutsideNeed.object)):
          'целиком: нужен объект',
      const OutsideMisread(
        OutsideShapeFault('saqlume_queue', OutsideNeed.version),
      ): 'saqlume_queue: нужно число 1',
    };
    for (final MapEntry(key: trouble, value: words) in troubles.entries) {
      await pump(tester, state: OutsideQueueState(trouble: trouble));
      expect(find.text('ошибка'), findsOneWidget, reason: words);
      expect(inRow('trouble', words), findsOneWidget, reason: words);
    }
  });

  testWidgets('on a narrow panel the name keeps its room, and what stands '
      'beside it is cut down', (tester) async {
    final state = said(
      OutsideAnswer(running: [job('1')], waiting: [job('2'), job('3')]),
    );
    await pump(tester, state: state, width: 190);
    expect(find.text('идёт 1 · ждут 2'), findsNothing);
    expect(find.text('идёт 1'), findsOneWidget);
    await pump(tester, state: state, width: 110);
    expect(find.text('идёт 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('two jobs of one id stand both', (tester) async {
    await pump(
      tester,
      state: said(
        OutsideAnswer(
          running: [job('1')],
          waiting: [job('1', title: 'b')],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(says('flutter test'), findsOneWidget);
    expect(find.byType(LoadPlaceMark), findsNWidgets(2));
  });

  testWidgets('the card of a job stays as it goes from waiting to running, and '
      'closes with it', (tester) async {
    await pump(
      tester,
      state: said(OutsideAnswer(waiting: [job('5', folder: '/work/app')])),
    );
    await mouseOn(tester, row('job/5'));
    expect(find.byType(OutsideJobHoverCard), findsOneWidget);
    expect(says('1-я в очереди, задача 5'), findsOneWidget);
    expect(says('Просит место mac2'), findsOneWidget);
    expect(says('Отправлена: 14:02'), findsOneWidget);

    await pump(tester, state: said(OutsideAnswer(running: [job('5')])));
    await tester.pump();
    expect(says('Идёт на mac2, задача 5'), findsOneWidget);
    expect(says('Кто отправил, очередь не говорит'), findsOneWidget);

    await pump(tester, state: said(const OutsideAnswer()));
    await tester.pump();
    await tester.pump();
    expect(find.byType(OutsideJobHoverCard), findsNothing);
  });

  testWidgets(
    'the card of a queue tells its command, and takes the queue off',
    (tester) async {
      await pump(tester, state: said(const OutsideAnswer()));
      await mouseOn(tester, find.text('cluster'));
      expect(find.byType(OutsideQueueHoverCard), findsOneWidget);
      expect(find.text('cluster list --json'), findsOneWidget);
      await tester.tap(find.byKey(const Key('outside-remove-cluster')));
      expect(pressed, ['remove cluster']);
    },
  );

  testWidgets('a request tells the whole command, and the one before it', (
    tester,
  ) async {
    final long = "ssh mac2 'cluster list --json' | ${'x' * 300}";
    await pump(
      tester,
      queues: const [],
      proposals: [asks(kind: 'change', outside: long, was: 'old')],
    );
    expect(find.text('Изменить показ очереди cluster'), findsOneWidget);
    final command = tester.widget<Text>(find.text(long));
    expect(command.maxLines, isNull);
    expect(find.text('Сейчас запускается: old'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.tap(find.text('Разрешить'));
    expect(pressed, ['true ask-1']);
  });

  testWidgets('a request about a project\'s queue is none of this block\'s', (
    tester,
  ) async {
    await pump(
      tester,
      queues: const [],
      proposals: [
        QueueProposal.tryFromJson(queueProposalJson(name: 'landing'))!,
      ],
    );
    expect(says('landing'), findsNothing);
  });

  testWidgets('what a press could not do stands by its queue, or at the top '
      'once that is gone', (tester) async {
    final problems = {
      queueId('', 'cluster'): (project: '', said: 'Не вышло'),
      queueId('/p/app', 'landing'): (project: '/p/app', said: 'Чужое'),
    };
    await pump(tester, problems: problems);
    expect(
      top(tester, find.text('Не вышло')),
      greaterThan(top(tester, find.text('cluster'))),
    );
    await pump(tester, queues: const [], problems: problems);
    expect(find.text('Не вышло'), findsOneWidget);
    expect(find.text('Чужое'), findsNothing);
    await tester.tap(
      find.byKey(Key('queue-problem-dismiss-${queueId('', 'cluster')}')),
    );
    expect(pressed, ['dismiss ${queueId('', 'cluster')}']);
  });
}

class _StandIn extends StatefulWidget {
  const _StandIn({required this.block, required this.width});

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

  /// Leaving a row keeps its card, as the panel's does while the pointer
  /// walks to it.
  void _hover(String? key, Rect row, WidgetBuilder? card, RowCardActions? a) {
    if (key == null) return;
    setState(() {
      _key = key;
      _card = card;
      _actions = a;
    });
  }

  /// As the panel's: said from the block's `didUpdateWidget`, inside a build,
  /// the card is drawn again after that frame.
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
