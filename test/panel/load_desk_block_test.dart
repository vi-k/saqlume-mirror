import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/load_desk.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/load_desk_block.dart';
import 'package:saqlume/panel/blocks/load_desk_rows.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/hover_card.dart';

import '../support/snapshot_fixtures.dart';

/// The block of the load desk's runs (task 151, R2–R9, R14–R16): who holds a
/// place, who waits, what holds a place outside the queue, and the owner's
/// hand on it — the hold in its heading, the stop on a holder's row and card.
void main() {
  final now = DateTime.utc(2026, 8, 20, 0, 12);

  LoadHolder holder({
    String token = 't1',
    int place = 1,
    String? session = 'claude-1',
    String? sessionName,
    String cwd = '/nowhere/saqlume',
    String label = 'check.sh --fast',
    List<String> command = const ['scripts/check.sh', '--fast'],
    DateTime? heldSince,
    bool taking = false,
    bool stopping = false,
    bool idle = false,
    LoadRunRoutine? routine,
    String? stoppingBy,
    bool pausable = false,
    bool pausing = false,
    bool extra = false,
    LoadShare? share = const LoadShare(cpus: 7, memoryMb: 16384),
  }) => LoadHolder(
    token: token,
    place: place,
    session: session,
    sessionName: sessionName,
    cwd: cwd,
    label: label,
    command: command,
    since: DateTime.utc(2026, 8, 19, 23, 58),
    heldSince: taking ? null : heldSince ?? DateTime.utc(2026, 8, 20),
    stopping: stopping,
    idle: idle,
    routine: routine,
    stoppingBy: stoppingBy,
    pausable: pausable,
    pausing: pausing,
    extra: extra,
    share: share,
  );

  LoadWaiter waiter({
    String token = 'w1',
    int position = 1,
    String? session,
    String? sessionName = 'denary',
    String label = 'tlc Queue',
    bool idle = false,
    bool passedBy = false,
    LoadRunRoutine? routine,
  }) => LoadWaiter(
    token: token,
    position: position,
    session: session,
    sessionName: sessionName,
    cwd: '/nowhere/denary',
    label: label,
    command: const ['tlc', 'Queue'],
    since: DateTime.utc(2026, 8, 20, 0, 7),
    idle: idle,
    routine: routine,
    passedBy: passedBy,
  );

  const night = LoadRunRoutine(
    project: '/nowhere/saqlume',
    key: 'models-full',
    title: 'Models',
    run: 'models-full-7',
    away: true,
  );

  LoadStanding standing({
    String token = 's1',
    List<LoadPauseBy> by = const [LoadPauseBy.owner],
    DateTime? stoodAt,
    bool stopping = false,
    int? memoryMb = 4301,
    LoadRunRoutine? routine = night,
  }) => LoadStanding(
    token: token,
    cwd: '/nowhere/saqlume',
    label: 'models full',
    command: const ['scripts/models_full.sh'],
    since: DateTime.utc(2026, 8, 19, 23),
    stoodAt: stoodAt ?? DateTime.utc(2026, 8, 20),
    by: by,
    stopping: stopping,
    memoryMb: memoryMb,
    idle: true,
    routine: routine,
  );

  RoutineTaskSummary nightTask({
    bool lowered = false,
    String run = 'models-full-7',
    AwayReturn? onReturn,
  }) => RoutineTaskSummary(
    project: '/nowhere/saqlume',
    key: 'models-full',
    title: 'Models',
    status: RoutineStatus.open,
    runner: RoutineRunner.command,
    run: run,
    lowered: lowered,
    onReturn: onReturn,
  );

  LoadSessionRun bypass({
    String runKey = '6000-1',
    String? session = 'claude-1',
    String? sessionName,
    String cwd = '/nowhere/saqlume',
    List<String> command = const ['flutter', 'test'],
    double cores = 12.4,
    LoadRunWhy why = LoadRunWhy.noWrapper,
    bool told = false,
  }) => LoadSessionRun(
    runKey: runKey,
    session: session,
    sessionName: sessionName,
    cwd: cwd,
    command: command,
    since: DateTime.utc(2026, 8, 20, 0, 3),
    noticedAt: DateTime.utc(2026, 8, 20, 0, 5),
    cores: cores,
    why: why,
    told: told,
  );

  LoadDesk desk({
    bool held = false,
    bool files = true,
    List<LoadHolder> holders = const [],
    List<LoadWaiter> waiting = const [],
    List<LoadOutsideRow> outside = const [],
    List<LoadStanding> standing = const [],
    int? cpus,
    LoadBusy? busy,
    bool reorders = true,
  }) => LoadDesk(
    held: held,
    places: 2,
    share: const LoadShare(cpus: 7, memoryMb: 16384),
    files: files,
    holders: holders,
    waiting: waiting,
    outside: outside,
    standing: standing,
    cpus: cpus,
    busy: busy,
    orders: reorders ? 0 : null,
  );

  final session = AgentSession.fromJson(
    agentSessionJson(id: 'claude-1', vendor: 'claude', name: 'saqlume-149'),
  );

  late List<String> pressed;

  setUp(() {
    pressed = [];
  });

  Future<void> pump(
    WidgetTester tester,
    LoadDesk? shown, {
    Map<String, String> problems = const {},
    bool Function(String key)? underWay,
    int beat = 0,
    String locale = 'ru',
    DateTime? at,
    String home = '',
    double width = 400,
    List<RoutineTaskSummary> tasks = const [],
    AwayReturn awayReturn = AwayReturn.lower,
  }) => withClock(
    Clock.fixed(at ?? now),
    () => tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: Locale(locale),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: _StandIn(
              key: _standKey,
              width: width,
              block: (cardFor, onHover, onCardChanged, onCloseCard) =>
                  LoadDeskBlock(
                    desk: shown,
                    problems: problems,
                    underWay: underWay,
                    beat: beat,
                    home: home,
                    sessionOf: (id) => id == session.id ? session : null,
                    link: (
                      markOf: (context, id) => null,
                      open: (id) => pressed.add('open $id'),
                    ),
                    onHold: (held) => pressed.add('hold $held'),
                    onStop: (holder, {required kill}) =>
                        pressed.add('stop ${holder.token} kill $kill'),
                    onPause: (token, {required paused}) =>
                        pressed.add('pause $token $paused'),
                    onMove: (token, {required up}) =>
                        pressed.add('move $token ${up ? 'up' : 'down'}'),
                    tasks: tasks,
                    awayReturn: awayReturn,
                    onOpenTask: (project, number) =>
                        pressed.add('task $project $number'),
                    onDismissProblem: (key) => pressed.add('dismiss $key'),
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

  Future<TestGesture> mouseOn(WidgetTester tester, Finder target) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    // The card builds as the pointer comes: at the case's hour too.
    await withClock(Clock.fixed(now), () async {
      await mouse.moveTo(tester.getCenter(target));
      await tester.pump();
    });
    return mouse;
  }

  String tooltipOf(WidgetTester tester, Finder button) {
    // A button's tooltip is inside it; words' hint is around them.
    final inside = find.descendant(of: button, matching: find.byType(Tooltip));
    final found = inside.evaluate().isNotEmpty
        ? inside
        : find.ancestor(of: button, matching: find.byType(Tooltip));
    return tester.widget<Tooltip>(found.first).message!;
  }

  Finder row(String key) => find.byKey(ValueKey(key));

  group('the order of the waiting (task 526)', () {
    /// The buttons of the open card, top to bottom, those at rest in
    /// brackets.
    List<String> buttons(WidgetTester tester) => [
      for (final button in tester.widgetList<RowAction>(
        find.descendant(
          of: find.byType(CardActions),
          matching: find.byType(RowAction),
        ),
      ))
        switch ((button.key! as ValueKey<String>).value) {
          final key when button.onPressed == null => '[$key]',
          final key => key,
        },
    ];

    testWidgets('a waiting run is moved from its card, by the way there is', (
      tester,
    ) async {
      final shown = desk(
        waiting: [
          waiter(token: 'a'),
          waiter(token: 'b', position: 2),
          waiter(token: 'i', position: 3, idle: true),
          waiter(token: 'p', position: 4, idle: true, passedBy: true),
        ],
      );
      await pump(tester, shown);
      final mouse = await mouseOn(tester, row('run:a'));
      expect(buttons(tester), ['[load-up-a]', 'load-down-a']);
      final down = find.byKey(const Key('load-down-a'));
      expect(tooltipOf(tester, down), 'Ниже в очереди');
      await tester.tap(down);
      expect(pressed, ['move a down']);

      for (final (token, says) in [
        ('b', ['load-up-b', '[load-down-b]']),
        // Neither a run of another class nor one passed by is a neighbour.
        ('i', ['[load-up-i]', '[load-down-i]']),
        ('p', ['[load-up-p]', '[load-down-p]']),
      ]) {
        await mouse.moveTo(tester.getCenter(row('run:$token')));
        await tester.pump();
        expect(buttons(tester), says);
      }
    });

    testWidgets('one given its place, or put on pause, under its open card '
        'keeps the two at rest over its other buttons', (tester) async {
      await pump(
        tester,
        desk(
          waiting: [
            waiter(),
            waiter(token: 'b'),
          ],
        ),
      );
      await mouseOn(tester, row('run:w1'));
      await pump(tester, desk(holders: [holder(token: 'w1', pausable: true)]));
      await tester.pump();
      expect(buttons(tester), [
        '[load-up-w1]',
        '[load-down-w1]',
        'load-card-pause-w1',
        'load-card-stop-w1',
      ]);
      await pump(tester, desk(standing: [standing(token: 'w1')]));
      await tester.pump();
      expect(buttons(tester), [
        '[load-up-w1]',
        '[load-down-w1]',
        'load-card-go-on-w1',
        'load-card-stop-w1',
      ]);
      await pump(
        tester,
        desk(
          waiting: [
            waiter(),
            waiter(token: 'b'),
          ],
        ),
      );
      await tester.pump();
      expect(buttons(tester).last, 'load-down-w1');
    });

    // The review of task 526: «Stop» became «Down» under a still pointer,
    // and then «Stop» again.
    testWidgets('a card opened on a paused run keeps its own two where they '
        'are, and the order goes under them', (tester) async {
      await pump(tester, desk(standing: [standing(token: 'w1')]));
      await mouseOn(tester, row('run:w1'));
      expect(buttons(tester), ['load-card-go-on-w1', 'load-card-stop-w1']);
      await pump(
        tester,
        desk(
          waiting: [
            waiter(),
            waiter(token: 'b', position: 2),
          ],
        ),
        // The answer to «Go on» may still be on its way.
        underWay: (key) => key == 'w1',
      );
      await tester.pump();
      expect(buttons(tester), [
        '[load-card-pause-w1]',
        '[load-card-stop-w1]',
        '[load-up-w1]',
        'load-down-w1',
      ]);
      await pump(tester, desk(holders: [holder(token: 'w1', pausable: true)]));
      await tester.pump();
      expect(buttons(tester), ['load-card-pause-w1', 'load-card-stop-w1']);
    });

    testWidgets('a card opened on a run with a place has them not', (
      tester,
    ) async {
      await pump(tester, desk(holders: [holder(pausable: true)]));
      await mouseOn(tester, row('run:t1'));
      expect(buttons(tester), ['load-card-pause-t1', 'load-card-stop-t1']);
    });

    testWidgets('a helper that takes no order has no buttons for it', (
      tester,
    ) async {
      await pump(
        tester,
        desk(
          waiting: [
            waiter(),
            waiter(token: 'b'),
          ],
          reorders: false,
        ),
      );
      await mouseOn(tester, row('run:w1'));
      expect(find.byType(LoadRunHoverCard), findsOneWidget);
      expect(buttons(tester), isEmpty);
    });
  });

  group('a run that stands (task 152)', () {
    testWidgets('is under a line of its own between the holders and the '
        'waiting, with why and for how long', (tester) async {
      await pump(
        tester,
        desk(
          holders: [holder()],
          waiting: [waiter()],
          standing: [
            standing(),
            standing(
              token: 's2',
              by: const [LoadPauseBy.hot],
              stoodAt: DateTime.utc(2026, 8, 20, 0, 9),
            ),
            standing(token: 's3', by: const [LoadPauseBy.onBattery]),
            standing(token: 's4', by: const [LoadPauseBy.ownerBack]),
            standing(token: 's5', by: const []),
          ],
        ),
      );
      expect(_rows(tester).map((row) => (row.key! as ValueKey).value), [
        'run:t1',
        'run:s1',
        'run:s2',
        'run:s3',
        'run:s4',
        'run:s5',
        'run:w1',
      ]);
      expect(_row(tester, 'run:s1').groupLabel, 'на паузе');
      expect(_row(tester, 'run:s2').groupLabel, isNull);
      expect(_row(tester, 'run:w1').groupLabel, 'ждут');
      // Neither «idle» nor a place's number: its name stays whole.
      expect(_row(tester, 'run:s1').tag, isNull);
      expect(_row(tester, 'run:s1').lead, '@models-full');
      for (final says in [
        'пауза · 12 мин',
        'перегрев · 3 мин',
        'батарея · 12 мин',
        'ты здесь · 12 мин',
        'ждёт · 12 мин',
      ]) {
        expect(find.text(says), findsOneWidget, reason: says);
      }
      // Standing takes no place.
      expect(find.text('1 из 2 · ждут 1'), findsOneWidget);
    });

    testWidgets('goes on from its row, and is stopped from its card', (
      tester,
    ) async {
      await pump(tester, desk(standing: [standing()]));
      expect(find.byKey(const Key('load-stop-s1')), findsNothing);
      final goOn = find.byKey(const Key('load-go-on-s1'));
      expect(tooltipOf(tester, goOn), startsWith('Продолжить'));
      await tester.tap(goOn);
      expect(pressed, ['pause s1 false']);

      await mouseOn(tester, row('run:s1'));
      expect(
        find.text(
          'На паузе 12 мин, с 00:00: '
          'по твоему решению',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Места не занимает, процессы заморожены, в памяти 4.2\u00a0ГБ',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Сам не продолжит: нажми «Продолжить».'),
        findsOneWidget,
      );
      expect(find.text('Пауза в предел не входит.'), findsOneWidget);
      expect(find.byKey(const Key('load-card-go-on-s1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('load-card-stop-s1')));
      expect(pressed.last, 'stop s1 kill false');
    });

    for (final (by, says) in const [
      (
        [LoadPauseBy.hot, LoadPauseBy.onBattery],
        'Остынет Mac и подключишь питание — продолжит сам.',
      ),
      (
        [LoadPauseBy.hot, LoadPauseBy.ownerBack],
        'Остынет Mac и ты уйдёшь — продолжит сам.',
      ),
      (
        [LoadPauseBy.onBattery, LoadPauseBy.ownerBack],
        'Подключишь питание и уйдёшь — продолжит сам.',
      ),
      (
        [LoadPauseBy.hot, LoadPauseBy.onBattery, LoadPauseBy.ownerBack],
        'Остынет Mac, подключишь питание и уйдёшь — продолжит сам.',
      ),
      // The owner's hand lets go of every reason.
      (
        [LoadPauseBy.owner, LoadPauseBy.hot],
        'Сам не продолжит: нажми «Продолжить».',
      ),
    ]) {
      final names = by.map((why) => why.name).join(', ');
      testWidgets('its card names everything it waits for: $names', (
        tester,
      ) async {
        await pump(tester, desk(standing: [standing(by: by)]));
        await mouseOn(tester, row('run:s1'));
        expect(find.text(says), findsOneWidget);
      });
    }

    testWidgets('paused before its first place, it keeps no memory to name', (
      tester,
    ) async {
      await pump(tester, desk(standing: [standing(memoryMb: null)]));
      expect(find.byKey(const Key('load-go-on-s1')), findsOneWidget);
      await mouseOn(tester, row('run:s1'));
      expect(
        find.text('Места не занимает, процессы заморожены'),
        findsOneWidget,
      );
    });

    testWidgets('waiting for a place alone is paused, not let go', (
      tester,
    ) async {
      await pump(tester, desk(standing: [standing(by: const [])]));
      await tester.tap(find.byKey(const Key('load-pause-s1')));
      expect(pressed, ['pause s1 true']);
    });

    testWidgets('told to stop, it can only be killed', (tester) async {
      await pump(tester, desk(standing: [standing(stopping: true)]));
      expect(find.text('останавливается'), findsOneWidget);
      expect(find.byKey(const Key('load-go-on-s1')), findsNothing);
      await tester.tap(find.byKey(const Key('load-stop-s1')));
      expect(pressed, ['stop s1 kill true']);
    });

    testWidgets('its button turns while its press waits', (tester) async {
      await pump(
        tester,
        desk(standing: [standing()]),
        underWay: (key) => key == 's1',
      );
      expect(find.byKey(const Key('load-busy-s1')), findsOneWidget);
      expect(find.byType(RowAction), findsNothing);
    });
  });

  group('a run that can stand (task 152)', () {
    testWidgets('has the pause on its row and the stop on its card', (
      tester,
    ) async {
      await pump(tester, desk(holders: [holder(pausable: true)]));
      expect(find.byKey(const Key('load-stop-t1')), findsNothing);
      await tester.tap(find.byKey(const Key('load-pause-t1')));
      expect(pressed, ['pause t1 true']);
      await mouseOn(tester, row('run:t1'));
      expect(find.byKey(const Key('load-card-pause-t1')), findsOneWidget);
      expect(find.byKey(const Key('load-card-stop-t1')), findsOneWidget);
    });

    testWidgets('giving its place up, it says so and can go on', (
      tester,
    ) async {
      await pump(
        tester,
        desk(holders: [holder(pausable: true, pausing: true)]),
      );
      expect(find.text('встаёт на паузу'), findsOneWidget);
      await tester.tap(find.byKey(const Key('load-go-on-t1')));
      expect(pressed, ['pause t1 false']);
    });

    testWidgets('a lowered one is quiet, not idle; another run of the task '
        'is not', (tester) async {
      final shown = desk(
        holders: [holder(pausable: true, idle: true, routine: night)],
      );
      await pump(tester, shown, tasks: [nightTask(lowered: true)]);
      expect(_row(tester, 'run:t1').tag, 'тихо');
      await mouseOn(tester, row('run:t1'));
      expect(
        find.text(
          'Ты за машиной: приоритет понижен. Уйдёшь — вернётся обычный.',
        ),
        findsOneWidget,
      );
      expect(find.text('Вернёшься к Mac — прервётся.'), findsNothing);
      await pump(
        tester,
        shown,
        tasks: [nightTask(lowered: true, run: 'models-full-6')],
      );
      expect(_row(tester, 'run:t1').tag, 'простой');
    });

    testWidgets('its card says what a return does: the task\'s word, then '
        'the settings\'', (tester) async {
      final shown = desk(
        holders: [holder(pausable: true, idle: true, routine: night)],
      );
      await pump(tester, shown, tasks: [nightTask()]);
      await mouseOn(tester, row('run:t1'));
      expect(find.text('Вернёшься — приоритет понизится.'), findsOneWidget);
      expect(
        find.text('Понадобится обычному — встанет на паузу и потом продолжит.'),
        findsOneWidget,
      );
      await pump(tester, shown, tasks: [nightTask(onReturn: AwayReturn.ask)]);
      await tester.pump();
      expect(find.text('Вернёшься — спросит уведомлением.'), findsOneWidget);
    });

    testWidgets('one that cannot stand ends where another would pause', (
      tester,
    ) async {
      await pump(
        tester,
        desk(holders: [holder(idle: true, routine: night)]),
        awayReturn: AwayReturn.pause,
      );
      expect(find.byKey(const Key('load-stop-t1')), findsOneWidget);
      await mouseOn(tester, row('run:t1'));
      expect(find.text('Вернёшься к Mac — прервётся.'), findsOneWidget);
    });
  });

  group('what the block shows', () {
    testWidgets('no desk is one line and no buttons (R8)', (tester) async {
      await pump(tester, null);
      expect(find.text('Прогоны'), findsOneWidget);
      // One short line; the whole sentence over it while the pointer rests.
      final line = _row(tester, 'load-no-desk');
      expect(line.label, 'Helper не ведёт очередь');
      expect(line.wraps, isFalse);
      expect(
        line.hint,
        'Helper не ведёт очередь: saqlume-run запускает команды сразу, '
        'проверки встают в файловую очередь',
      );
      expect(
        tooltipOf(tester, find.text('Helper не ведёт очередь')),
        line.hint,
      );
      expect(find.byType(BlockAction), findsNothing);
      expect(find.byType(RowAction), findsNothing);
    });

    testWidgets('before the helper was heard it says nothing of the desk', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ru'),
          home: const Scaffold(
            body: PanelIsWaiting(
              waiting: true,
              child: LoadDeskBlock(desk: null),
            ),
          ),
        ),
      );
      expect(find.text('Прогоны'), findsOneWidget);
      expect(find.text('Helper не ведёт очередь'), findsNothing);
      expect(find.text('Прогонов нет'), findsNothing);
      expect(find.byKey(const ValueKey('block-empty')), findsOneWidget);
    });

    testWidgets('an empty desk says there are no runs under its heading, with '
        'the hold (R9)', (tester) async {
      await pump(tester, desk());
      expect(find.text('Прогоны'), findsOneWidget);
      expect(find.text('свободно: 2 из 2'), findsOneWidget);
      // A heading alone looks like a folded block: the owner's word of
      // 2026-12-28.
      expect(find.text('Прогонов нет'), findsOneWidget);
      await pump(tester, desk(waiting: [waiter()]));
      expect(find.text('Прогонов нет'), findsNothing);
      // Held, it says the count beside «held».
      await pump(tester, desk(held: true));
      expect(find.text('Прогонов нет'), findsOneWidget);
      expect(find.text('0 из 2'), findsOneWidget);
      expect(find.text('свободно: 2 из 2'), findsNothing);
      await pump(tester, desk());
      expect(_rows(tester), isEmpty);
      final hold = find.byType(BlockAction);
      expect(hold, findsOneWidget);
      expect(
        tooltipOf(tester, find.byKey(const Key('load-hold'))),
        startsWith('Придержать очередь'),
      );
      await tester.tap(hold);
      expect(pressed, ['hold true']);
    });

    testWidgets('a holder of a known session: its name, its program, what it '
        'runs, where and how long (R2)', (tester) async {
      await pump(tester, desk(holders: [holder()]));
      expect(find.text('1 из 2'), findsOneWidget);
      final shown = _row(tester, 'run:t1');
      expect(shown.lead, 'saqlume-149');
      expect(shown.leadIsSession, isTrue);
      expect(shown.nameMark, isA<VendorMark>());
      expect(
        shown.label,
        'check.sh --fast · scripts/check.sh --fast · saqlume',
      );
      expect(find.text('12 мин'), findsOneWidget);
      final stop = find.byKey(const Key('load-stop-t1'));
      expect(tooltipOf(tester, stop), 'Остановить прогон');
      await tester.tap(stop);
      expect(pressed, ['stop t1 kill false']);
      // A press on the row is a press on the session's row.
      await tester.tap(find.text('12 мин'));
      expect(pressed.last, 'open claude-1');
    });

    testWidgets('the command stands in the row only when it is not the '
        'label', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(label: 'swift test', command: const ['swift', 'test']),
          ],
        ),
      );
      expect(_row(tester, 'run:t1').label, 'swift test · saqlume');
    });

    testWidgets('a holder of no known session says so, quietly and with no '
        'sign', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(session: null),
            holder(
              token: 't2',
              place: 2,
              session: 'gone',
              sessionName: 'hisbible-tts',
            ),
          ],
        ),
      );
      expect(_row(tester, 'run:t1').lead, 'сессия неизвестна');
      expect(_row(tester, 'run:t1').nameMark, isNull);
      // The helper's name, when the panel has no row of the session.
      expect(_row(tester, 'run:t2').lead, 'hisbible-tts');
      // No row to open.
      await tester.tap(
        find.textContaining('сессия неизвестна', findRichText: true),
      );
      expect(pressed, isEmpty);
    });

    testWidgets('a holder taking its place, and one stopping, whose button '
        'kills (R2, R12)', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(stopping: true),
            holder(token: 't2', place: 2, taking: true),
          ],
        ),
      );
      expect(find.text('останавливается'), findsOneWidget);
      expect(find.text('берёт место'), findsOneWidget);
      final kill = find.byKey(const Key('load-stop-t1'));
      expect(tooltipOf(tester, kill), startsWith('Убить прогон'));
      await tester.tap(kill);
      expect(pressed, ['stop t1 kill true']);
      final marks = tester
          .widgetList<LoadPlaceMark>(find.byType(LoadPlaceMark))
          .toList();
      expect(marks.map((mark) => mark.kind), [
        LoadPlaceKind.stopping,
        LoadPlaceKind.taking,
      ]);
    });

    testWidgets('the waiting stand under their line, by position, with no '
        'button (R3)', (tester) async {
      await pump(
        tester,
        desk(
          holders: [holder()],
          waiting: [
            waiter(token: 'w2', position: 2, label: 'second'),
            waiter(),
          ],
        ),
      );
      expect(find.text('1 из 2 · ждут 2'), findsOneWidget);
      final rows = _rows(tester);
      expect(rows.map((each) => each.key), const [
        ValueKey('run:t1'),
        ValueKey('run:w1'),
        ValueKey('run:w2'),
      ]);
      expect(rows[1].groupLabel, 'ждут');
      expect(rows[1].startsGroup, isTrue);
      expect(rows[2].groupLabel, isNull);
      expect(find.text('5 мин'), findsNWidgets(2));
      expect(find.byType(RowAction), findsOneWidget);
    });

    testWidgets('places outside the queue: the file\'s label, or that it is '
        'taken; no button (R4)', (tester) async {
      await pump(
        tester,
        desk(
          holders: [holder()],
          outside: const [
            LoadTakenPlace(place: 2, label: 'hisbible check.sh'),
            LoadTakenPlace(place: 3),
          ],
        ),
      );
      expect(find.text('2 из 2'), findsNothing);
      expect(find.text('3 из 2'), findsOneWidget);
      expect(_row(tester, 'outside:2').label, 'hisbible check.sh');
      expect(_row(tester, 'outside:2').groupLabel, 'мимо очереди');
      expect(_row(tester, 'outside:3').label, 'занято мимо очереди');
      expect(_row(tester, 'outside:3').groupLabel, isNull);
      expect(find.byType(RowAction), findsOneWidget);
    });

    testWidgets('a session\'s run past the queue: its sign, its session, what '
        'it runs and where, its cores and time, no button (task 150, R9)', (
      tester,
    ) async {
      await pump(
        tester,
        desk(cpus: 14, holders: [holder()], outside: [bypass()]),
      );
      final shown = _row(tester, 'session_run:6000-1');
      expect(shown.lead, 'saqlume-149');
      expect(shown.leadIsSession, isTrue);
      expect(shown.nameMark, isA<VendorMark>());
      expect(shown.label, 'flutter test · saqlume');
      expect(shown.groupLabel, 'мимо очереди · без обёртки');
      expect(shown.startsGroup, isTrue);
      expect(find.text('1240% · 9 мин'), findsOneWidget);
      expect(
        tooltipOf(tester, find.text('1240% · 9 мин')),
        '12.4 ядра из 14 за последние 30 с',
      );
      final sign = find.descendant(
        of: row('session_run:6000-1'),
        matching: find.byWidgetPredicate(
          (widget) => widget is AgentMark && widget.sign == AgentSign.bypass,
        ),
      );
      expect(sign, findsOneWidget);
      expect(tooltipOf(tester, sign), 'Прогон сессии без места в очереди');
      // Only the holder's stop: the run has no button.
      expect(find.byType(RowAction), findsOneWidget);
      // It takes no place.
      expect(find.text('1 из 2 · мимо 1'), findsOneWidget);
      // A press on the row is a press on the session's row.
      await tester.tap(find.text('1240% · 9 мин'));
      expect(pressed, ['open claude-1']);
    });

    testWidgets('runs past the queue stand after the places, by reason, the '
        'heaviest first, each reason under its line (task 150)', (
      tester,
    ) async {
      await pump(
        tester,
        desk(
          cpus: 14,
          outside: [
            const LoadTakenPlace(place: 2),
            bypass(runKey: 'a', why: LoadRunWhy.notQueued, cores: 9),
            bypass(runKey: 'b', cores: 4),
            bypass(runKey: 'c', why: LoadRunWhy.sandbox, cores: 6),
            bypass(runKey: 'd', cores: 8),
          ],
        ),
        width: 640,
      );
      final rows = _rows(tester);
      expect(rows.map((each) => each.key), const [
        ValueKey('outside:2'),
        ValueKey('session_run:d'),
        ValueKey('session_run:b'),
        ValueKey('session_run:c'),
        ValueKey('session_run:a'),
      ]);
      expect(rows.map((each) => each.groupLabel), [
        'мимо очереди',
        'мимо очереди · без обёртки',
        null,
        'мимо очереди · песочница',
        'мимо очереди · helper не ответил',
      ]);
      expect(find.text('1 из 2 · мимо 4'), findsOneWidget);
      expect(
        tooltipOf(tester, find.text('1 из 2 · мимо 4')),
        'Мест: 2. На место: ядер — 7, памяти — 16\u00a0ГБ.\n'
        'Мимо очереди: 4 — прогоны сессий без места',
      );
      // In English, the helper's silence in three words.
      await pump(
        tester,
        desk(outside: [bypass(why: LoadRunWhy.notQueued)]),
        locale: 'en',
        width: 640,
      );
      expect(
        _row(tester, 'session_run:6000-1').groupLabel,
        'outside the queue · no helper reply',
      );
      expect(find.text('free: 2 of 2 · 1 bypassing'), findsOneWidget);
    });

    testWidgets('a run of no known session says so, and its session\'s name '
        'from the helper when the panel has no row', (tester) async {
      await pump(
        tester,
        desk(
          outside: [
            bypass(session: null),
            bypass(runKey: 'b', session: 'gone', sessionName: 'hisbible-tts'),
          ],
        ),
      );
      expect(_row(tester, 'session_run:6000-1').lead, 'сессия неизвестна');
      expect(_row(tester, 'session_run:6000-1').nameMark, isNull);
      expect(_row(tester, 'session_run:b').lead, 'hisbible-tts');
    });

    testWidgets('a holder says what its tree uses when the helper measured it '
        '(task 150, R8)', (tester) async {
      await pump(
        tester,
        desk(
          cpus: 14,
          holders: [
            LoadHolder(
              token: 't1',
              place: 1,
              session: 'claude-1',
              cwd: '/nowhere/saqlume',
              label: 'check.sh',
              command: const ['check.sh'],
              since: DateTime.utc(2026, 8, 19, 23, 58),
              heldSince: DateTime.utc(2026, 8, 20),
              cores: 6.9,
              share: const LoadShare(cpus: 7, memoryMb: 16384),
            ),
            holder(token: 't2', place: 2),
          ],
        ),
      );
      expect(find.text('690% · 12 мин'), findsOneWidget);
      expect(
        tooltipOf(tester, find.text('690% · 12 мин')),
        '6.9 ядра из 14 за последние 30 с',
      );
      // Without a measure, the time alone, as before.
      expect(find.text('12 мин'), findsOneWidget);
    });

    testWidgets('a new reason under the pointer: the row stands under its own '
        'line (R3-7)', (tester) async {
      await pump(tester, desk(outside: [bypass(runKey: 'a')]));
      await mouseOn(tester, row('session_run:a'));
      await pump(
        tester,
        desk(
          outside: [
            bypass(runKey: 'a'),
            bypass(runKey: 'b', why: LoadRunWhy.sandbox, cores: 20),
          ],
        ),
      );
      final rows = _rows(tester);
      expect(rows.map((each) => each.key), const [
        ValueKey('session_run:a'),
        ValueKey('session_run:b'),
      ]);
      expect(rows.last.groupLabel, 'мимо очереди · песочница');
    });

    testWidgets('a held queue says so in the heading; the waiting wear the '
        'pause only while a place is free (R6)', (tester) async {
      await pump(
        tester,
        desk(held: true, holders: [holder()], waiting: [waiter()]),
      );
      expect(find.text('придержана'), findsOneWidget);
      // In the heading's size, as the count beside it, not the rows'.
      final theme = Theme.of(tester.element(find.text('придержана')));
      expect(
        tester.widget<Text>(find.text('придержана')).style?.fontSize,
        theme.textTheme.labelSmall?.fontSize,
      );
      expect(
        tooltipOf(tester, find.text('придержана')),
        startsWith('Очередь придержана тобой'),
      );
      expect(
        tooltipOf(tester, find.byKey(const Key('load-hold'))),
        startsWith('Отпустить очередь'),
      );
      expect(find.byKey(const Key('load-waits-for-hold-w1')), findsOneWidget);
      expect(
        tester
            .widget<Tooltip>(find.byKey(const Key('load-waits-for-hold-w1')))
            .message,
        'Ждёт из-за придержки: место свободно',
      );
      await tester.tap(find.byKey(const Key('load-hold')));
      expect(pressed, ['hold false']);

      await pump(
        tester,
        desk(
          held: true,
          holders: [
            holder(),
            holder(token: 't2', place: 2),
          ],
          waiting: [waiter()],
        ),
      );
      expect(find.byKey(const Key('load-waits-for-hold-w1')), findsNothing);
    });

    testWidgets('a desk that cannot see the file queue says so first (R7)', (
      tester,
    ) async {
      await pump(tester, desk(files: false, holders: [holder()]));
      final rows = _rows(tester);
      expect(rows.first.label, startsWith('Стол не видит файловой очереди'));
      expect(rows.first.wraps, isTrue);
    });

    testWidgets('the share of a place is the count\'s hint (R2)', (
      tester,
    ) async {
      await pump(tester, desk(holders: [holder()]));
      final count = find.text('1 из 2');
      expect(
        tooltipOf(tester, count),
        'Мест: 2. На место: ядер — 7, памяти — 16\u00a0ГБ.',
      );
    });

    testWidgets('the time moves with the beat, with no new desk (R14)', (
      tester,
    ) async {
      final shown = desk(holders: [holder()]);
      await pump(tester, shown);
      expect(find.text('12 мин'), findsOneWidget);
      await pump(
        tester,
        shown,
        beat: 1,
        at: now.add(const Duration(minutes: 5)),
      );
      expect(find.text('17 мин'), findsOneWidget);
    });
  });

  group('places by how busy the computer is (task 570)', () {
    Finder inCard(String text) => find.descendant(
      of: find.byType(LoadRunHoverCard),
      matching: find.text(text),
    );

    testWidgets('why a free place is not given stands under the line of the '
        'waiting, over them all, and on their cards', (tester) async {
      await pump(
        tester,
        desk(
          holders: [holder()],
          waiting: [
            waiter(),
            waiter(token: 'w2', position: 2),
          ],
          cpus: 14,
          busy: const LoadBusyCores(9, 14),
        ),
      );
      const said = 'Машина занята, кроме прогонов: 9 из 14 ядер';
      final rows = _rows(tester);
      expect(rows.map((each) => each.key), const [
        ValueKey('run:t1'),
        ValueKey('load-busy-elsewhere'),
        ValueKey('run:w1'),
        ValueKey('run:w2'),
      ]);
      expect(rows[1].label, said);
      expect(rows[1].groupLabel, 'ждут');
      expect(rows[1].startsGroup, isTrue);
      // One line of the waiting, not another under the reason.
      expect(rows[2].groupLabel, isNull);
      expect(rows[2].startsGroup, isFalse);
      expect(find.text('ждут'), findsOneWidget);

      final mouse = await mouseOn(tester, row('run:w2'));
      expect(inCard(said), findsOneWidget);
      expect(
        inCard(
          'Место свободно, но следующий пойдёт, когда машина освободится '
          'или кончатся идущие прогоны.',
        ),
        findsOneWidget,
      );
      // It is the waiting it keeps: a holder's card has nothing of it.
      await mouse.moveTo(tester.getCenter(row('run:t1')));
      await tester.pumpAndSettle();
      expect(find.byType(LoadRunHoverCard), findsOneWidget);
      expect(inCard(said), findsNothing);
    });

    testWidgets('memory is said in its own words; over the idle class alone '
        'the reason stands under its line', (tester) async {
      await pump(
        tester,
        desk(
          holders: [holder()],
          waiting: [waiter(idle: true)],
          busy: const LoadBusyMemory(),
        ),
      );
      final reason = _rows(tester)[1];
      expect(reason.key, const ValueKey('load-busy-elsewhere'));
      expect(reason.label, 'Машине не хватает памяти');
      expect(reason.groupLabel, 'в простое · после обычных');
      expect(find.text('в простое · после обычных'), findsOneWidget);
      expect(find.text('ждут'), findsNothing);
    });

    testWidgets('a run that stands for a place alone is told it too, and '
        'one something else keeps is not', (tester) async {
      await pump(
        tester,
        desk(
          holders: [holder()],
          standing: [
            standing(),
            standing(token: 's2', by: const []),
          ],
          busy: const LoadBusyCores(9, 14),
        ),
      );
      const said = 'Машина занята, кроме прогонов: 9 из 14 ядер';
      final rows = _rows(tester);
      expect(rows.map((each) => (each.key! as ValueKey).value), [
        'run:t1',
        'run:s1',
        'load-busy-elsewhere',
        'run:s2',
      ]);
      expect(rows[1].groupLabel, 'на паузе');
      expect(rows[2].groupLabel, isNull);
      expect(rows[2].startsGroup, isFalse);

      final mouse = await mouseOn(tester, row('run:s2'));
      expect(inCard(said), findsOneWidget);
      expect(inCard('Освободится место — продолжит сам.'), findsNothing);
      await mouse.moveTo(tester.getCenter(row('run:s1')));
      await tester.pumpAndSettle();
      expect(inCard(said), findsNothing);
      expect(inCard('Сам не продолжит: нажми «Продолжить».'), findsOneWidget);

      // The first of its line gives the line to the reason.
      await pump(
        tester,
        desk(
          standing: [standing(token: 's2', by: const [])],
          busy: const LoadBusyMemory(),
        ),
      );
      expect(_rows(tester).first.label, 'Машине не хватает памяти');
      expect(_rows(tester).first.groupLabel, 'на паузе');
      expect(_row(tester, 'run:s2').groupLabel, isNull);
    });

    testWidgets('with nobody waiting, and from a helper that says nothing of '
        'it, there is no reason', (tester) async {
      await pump(
        tester,
        desk(holders: [holder()], busy: const LoadBusyCores(9, 14)),
      );
      expect(row('load-busy-elsewhere'), findsNothing);
      await pump(tester, desk(holders: [holder()], waiting: [waiter()]));
      expect(row('load-busy-elsewhere'), findsNothing);
      expect(_rows(tester)[1].groupLabel, 'ждут');
      expect(find.text('1 из 2 · ждут 1'), findsOneWidget);
    });

    testWidgets('a run beyond the usual places wears its tag, the heading '
        'counts it apart, and its card says why it went', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(),
            holder(token: 't2', place: 2),
            holder(token: 't3', place: 3, extra: true),
          ],
          waiting: [waiter()],
        ),
      );
      expect(find.text('3 из 2+1 · ждут 1'), findsOneWidget);
      expect(_row(tester, 'run:t1').tag, isNull);
      expect(_row(tester, 'run:t2').tag, isNull);
      expect(_row(tester, 'run:t3').tag, 'сверх');

      const said = 'Сверх обычного числа: машина была свободна';
      final mouse = await mouseOn(tester, row('run:t3'));
      expect(inCard(said), findsOneWidget);
      await mouse.moveTo(tester.getCenter(row('run:t2')));
      await tester.pumpAndSettle();
      expect(find.byType(LoadRunHoverCard), findsOneWidget);
      expect(inCard(said), findsNothing);
    });
  });

  group('refusals and presses under way', () {
    testWidgets('each sentence stands where it was pressed, and its cross '
        'takes it away (R13)', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(),
            holder(token: 't2', place: 2),
          ],
        ),
        problems: const {
          'hold': 'не придержать',
          't2': 'не остановить',
          'gone': 'Прогон уже закончился',
        },
      );
      final rows = _rows(tester).map((each) => each.label).toList();
      expect(rows, [
        'не придержать',
        'Прогон уже закончился',
        'check.sh --fast · scripts/check.sh --fast · saqlume',
        'check.sh --fast · scripts/check.sh --fast · saqlume',
        'не остановить',
      ]);
      expect(_row(tester, 'load-problem-t2').failure, isTrue);
      await tester.tap(find.byKey(const Key('load-problem-dismiss-gone')));
      expect(pressed, ['dismiss gone']);
    });

    testWidgets('a press under way turns where its button was', (tester) async {
      await pump(tester, desk(holders: [holder()]), underWay: (key) => true);
      expect(find.byKey(const Key('load-busy-t1')), findsOneWidget);
      expect(find.byKey(const Key('load-busy-hold')), findsOneWidget);
      expect(find.byKey(const Key('load-stop-t1')), findsNothing);
      expect(find.byKey(const Key('load-hold')), findsNothing);
    });
  });

  group('rows under the pointer (R15)', () {
    // The owner's word of 2026-12-14: «блоку прогонов не особо нужна
    // заморозка». The rows are the newest desk with the pointer on them.
    testWidgets('follow the desk at once: a run gone is gone, one come stands '
        'in its place', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(),
            holder(token: 't2', place: 2),
          ],
          waiting: [waiter()],
        ),
      );
      await mouseOn(tester, row('run:t1'));
      // The first holder's wrapper exits: the first waiter takes its place,
      // and a new run stands in the queue.
      await pump(
        tester,
        desk(
          holders: [
            holder(
              token: 'w1',
              place: 1,
              label: 'tlc Queue',
              command: const ['tlc', 'Queue'],
            ),
            holder(token: 't2', place: 2),
          ],
          waiting: [waiter(token: 'w3', label: 'new')],
        ),
      );
      final rows = _rows(tester);
      expect(rows.map((each) => each.key), const [
        ValueKey('run:w1'),
        ValueKey('run:t2'),
        ValueKey('run:w3'),
      ]);
      expect(rows.any((each) => each.dimmed), isFalse);
      expect(find.byKey(const Key('load-stop-w1')), findsOneWidget);
      // The waiting line goes with the queue: over the new run, the first
      // waiting now.
      expect(rows[0].groupLabel, isNull);
      expect(rows[2].groupLabel, 'ждут');
      expect(
        find.byWidgetPredicate(
          (widget) => widget is CompactBlock && widget.framed,
        ),
        findsNothing,
      );
    });

    testWidgets('a waiter gone under the pointer is gone at once', (
      tester,
    ) async {
      await pump(tester, desk(holders: [holder()], waiting: [waiter()]));
      await mouseOn(tester, row('run:w1'));
      await pump(tester, desk(holders: [holder()]));
      expect(row('run:w1'), findsNothing);
      expect(_rows(tester).map((each) => each.key), const [ValueKey('run:t1')]);
    });
  });

  group('a card under the moving rows', () {
    LoadDesk one() => desk(
      holders: [
        holder(token: 't2', place: 2, label: 'second', command: const ['b']),
      ],
    );
    LoadDesk two() => desk(
      holders: [
        holder(label: 'first', command: const ['a']),
        holder(token: 't2', place: 2, label: 'second', command: const ['b']),
      ],
    );
    Finder card() => find.byType(LoadRunHoverCard);
    Finder inCard(String text) =>
        find.descendant(of: card(), matching: find.text(text));

    /// The pointer on the row of [key] opens its card, and goes on to it.
    Future<void> onCardOf(WidgetTester tester, String key) async {
      final mouse = await mouseOn(tester, row(key));
      expect(card(), findsOneWidget);
      await mouse.moveTo(tester.getCenter(card()));
      await tester.pump();
    }

    testWidgets('follows its row and closes once the row is gone', (
      tester,
    ) async {
      await pump(tester, one());
      await onCardOf(tester, 'run:t2');
      final before = tester.getRect(row('run:t2'));

      await pump(tester, two());
      expect(
        tester.getRect(row('run:t2')).top,
        greaterThan(before.top),
        reason: 'the new holder stands above it at once',
      );
      expect(inCard('second'), findsOneWidget);
      expect(inCard('first'), findsNothing);
      expect(_row(tester, 'run:t2').lit, isTrue);
      expect(_row(tester, 'run:t1').lit, isFalse);

      // Its run ends: the card goes with the row, after the frame.
      await pump(
        tester,
        desk(
          holders: [
            holder(label: 'first', command: const ['a']),
          ],
        ),
      );
      await tester.pump();
      expect(row('run:t2'), findsNothing);
      // Closed, not standing empty with its edge of buttons.
      expect(card(), findsNothing);
      expect(find.byType(CardActions), findsNothing);
    });

    testWidgets('a stop in the card stops its own run after the rows moved', (
      tester,
    ) async {
      await pump(tester, one());
      await onCardOf(tester, 'run:t2');
      await pump(tester, two());
      expect(_rows(tester).map((each) => each.key), const [
        ValueKey('run:t1'),
        ValueKey('run:t2'),
      ]);
      await tester.tap(find.byKey(const Key('load-card-stop-t2')));
      expect(pressed, ['stop t2 kill false']);
    });
  });

  group('the idle class and periodic runs (task 152)', () {
    const models = LoadRunRoutine(
      project: '/nowhere/saqlume',
      key: 'models',
      title: 'Полный уровень моделей',
      run: 'models-19',
      away: true,
    );

    testWidgets('a periodic run is named by its task, tagged idle, and a '
        'run giving its place up says so in red', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(
              session: null,
              sessionName: '@models Полный уровень моделей',
              label: 'models full',
              command: const ['scripts/models_full.sh'],
              idle: true,
              routine: models,
              stopping: true,
              stoppingBy: 'yield',
            ),
            holder(token: 't2', place: 2),
          ],
        ),
      );
      final night = _row(tester, 'run:t1');
      expect(night.lead, '@models');
      expect(night.tag, 'простой');
      expect(night.label, startsWith('Полный уровень моделей · models full'));
      expect(night.nameMark, isA<AgentMark>());
      expect(find.text('уступает место'), findsOneWidget);
      expect(find.text('останавливается'), findsNothing);
      expect(_row(tester, 'run:t2').tag, isNull);
    });

    testWidgets('a press on a periodic run\'s row opens its task\'s tab, '
        'waiting or holding', (tester) async {
      await pump(
        tester,
        desk(
          holders: [holder(session: null, idle: true, routine: models)],
          waiting: [waiter(idle: true, routine: models)],
        ),
      );
      await tester.tap(row('run:t1'));
      await tester.tap(row('run:w1'));
      await tester.pump();
      expect(pressed, [
        'task /nowhere/saqlume @models',
        'task /nowhere/saqlume @models',
      ]);
    });

    testWidgets('the card of a run asking for the idle class by itself '
        'promises no stop as the owner comes back (review of task 152, '
        'finding 12)', (tester) async {
      await pump(tester, desk(holders: [holder(idle: true)]));
      await mouseOn(tester, row('run:t1'));
      final card = find.byType(LoadRunHoverCard);
      expect(
        find.descendant(
          of: card,
          matching: find.text(
            'Придёт обычный прогон, а свободного места нет — этот уступит '
            'ему своё.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('Вернёшься')),
        findsNothing,
      );
    });

    testWidgets('the card of a periodic run not for while the owner is away '
        'promises no stop as he comes back (review of task 152, round 2)', (
      tester,
    ) async {
      const scheduled = LoadRunRoutine(
        project: '/nowhere/saqlume',
        key: 'tools',
        title: 'Ночная сборка',
        run: 'tools-3',
      );
      await pump(
        tester,
        desk(holders: [holder(session: null, idle: true, routine: scheduled)]),
      );
      await mouseOn(tester, row('run:t1'));
      final card = find.byType(LoadRunHoverCard);
      expect(
        find.descendant(of: card, matching: find.textContaining('Вернёшься')),
        findsNothing,
      );
    });

    test('a periodic run reads whether it is for while the owner is away', () {
      expect(
        LoadRunRoutine.tryFromJson(const {
          'project': '/p',
          'key': 'models',
          'title': 'Models',
          'run': 'models-3',
          'away': true,
        })?.away,
        isTrue,
      );
      expect(
        LoadRunRoutine.tryFromJson(const {'key': 'models', 'title': 'Models'})
            ?.away,
        isFalse,
      );
    });

    testWidgets('the idle class waits under its own line after the others', (
      tester,
    ) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(),
            holder(token: 't2', place: 2),
          ],
          waiting: [
            waiter(),
            waiter(token: 'w2', position: 2, idle: true, routine: models),
          ],
        ),
      );
      final rows = _rows(tester);
      expect(rows.map((each) => each.groupLabel), [
        null,
        null,
        'ждут',
        'в простое · после обычных',
      ]);
      // The line says the class: the waiting row wears no tag of it, and
      // its title keeps the room (task 152, scene 8).
      expect(rows[3].tag, isNull);
    });

    testWidgets('the card of a periodic run of the idle class: its task and '
        'run, how long it waited, what the class means', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(
              session: null,
              label: 'models full',
              idle: true,
              routine: models,
            ),
          ],
        ),
      );
      await mouseOn(tester, row('run:t1'));
      final card = find.byType(LoadRunHoverCard);
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(
        inCard(
          'Сценарий: @models «Полный уровень моделей», '
          'запуск models-19',
        ),
        findsOneWidget,
      );
      expect(inCard('Ждал места 2 мин'), findsOneWidget);
      expect(
        inCard('В простое: место — когда обычные прогоны не ждут.'),
        findsOneWidget,
      );
      // What the owner's return does to it, by the settings here.
      expect(inCard('Вернёшься — приоритет понизится.'), findsOneWidget);
      // What idle means stands before what the run uses and its share, as
      // the mock-up has it (scene 9).
      expect(
        tester
            .getTopLeft(
              inCard('В простое: место — когда обычные прогоны не ждут.'),
            )
            .dy,
        lessThan(
          tester
              .getTopLeft(inCard('Доля места: ядер — 7, памяти — 16\u00a0ГБ'))
              .dy,
        ),
      );
    });
  });

  group('cards', () {
    test('a share\'s memory takes a point on any language, with no empty '
        'tenth, its unit never on a line of its own', () {
      final ru = lookupAppLocalizations(const Locale('ru'));
      final en = lookupAppLocalizations(const Locale('en'));
      String memory(AppLocalizations words, int mb) =>
          loadShareMemory(words, LoadShare(cpus: 7, memoryMb: mb));
      expect(memory(ru, 16384), '16\u00a0ГБ');
      expect(memory(en, 16384), '16\u00a0GB');
      expect(memory(ru, 7680), '7.5\u00a0ГБ');
      expect(memory(en, 7680), '7.5\u00a0GB');
      expect(memory(ru, 512), '512\u00a0МБ');
    });

    testWidgets('a holder\'s card: what, whose, where, how long, its share, '
        'and the stop along the edge', (tester) async {
      await pump(
        tester,
        desk(holders: [holder(cwd: '/Users/me/development/my/saqlume')]),
        home: '/Users/me',
      );
      await mouseOn(tester, row('run:t1'));
      final card = find.byType(LoadRunHoverCard);
      expect(card, findsOneWidget);
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(inCard('check.sh --fast'), findsOneWidget);
      expect(inCard('scripts/check.sh --fast'), findsOneWidget);
      expect(inCard('~/development/my/saqlume'), findsOneWidget);
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining(
            'Сессия: saqlume-149',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(inCard('Место 1 из 2 · идёт 12 мин, с 00:00'), findsOneWidget);
      // The number and its unit stay on one line when the line wraps.
      expect(
        inCard('Доля места: ядер — 7, памяти — 16\u00a0ГБ'),
        findsOneWidget,
      );
      expect(_row(tester, 'run:t1').lit, isTrue);
      final stop = find.byKey(const Key('load-card-stop-t1'));
      expect(stop, findsOneWidget);
      await tester.tap(stop);
      expect(pressed, ['stop t1 kill false']);
    });

    testWidgets('a holder\'s card says its own share, not the desk\'s, and a '
        'place past the last one without their number', (tester) async {
      await pump(
        tester,
        desk(
          holders: [
            holder(place: 3, share: const LoadShare(cpus: 4, memoryMb: 8192)),
            holder(token: 't2', place: 2, share: null),
            holder(token: 't3', place: 4, taking: true),
          ],
        ),
      );
      Finder inCard(String text) => find.descendant(
        of: find.byType(LoadRunHoverCard),
        matching: find.textContaining(text),
      );
      final mouse = await mouseOn(tester, row('run:t1'));
      expect(inCard('Место 3 · идёт 12 мин, с 00:00'), findsOneWidget);
      expect(
        inCard('Доля места: ядер — 4, памяти — 8\u00a0ГБ'),
        findsOneWidget,
      );
      // One whose wrapper did not say has no line of a share.
      await mouse.moveTo(tester.getCenter(row('run:t2')));
      await tester.pumpAndSettle();
      expect(inCard('Место 2 из 2'), findsOneWidget);
      expect(inCard('Доля места'), findsNothing);
      await mouse.moveTo(tester.getCenter(row('run:t3')));
      await tester.pumpAndSettle();
      expect(inCard('Место 4 · берёт место'), findsOneWidget);
    });

    testWidgets('a waiter\'s card: its place in the queue, no buttons', (
      tester,
    ) async {
      await pump(tester, desk(held: true, waiting: [waiter()]));
      await mouseOn(tester, row('run:w1'));
      final card = find.byType(LoadRunHoverCard);
      expect(
        find.descendant(
          of: card,
          matching: find.text('1-й в очереди · ждёт 5 мин, с 00:07'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.text('Ждёт из-за придержки: место свободно'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('load-card-stop-w1')), findsNothing);
    });

    testWidgets('a place outside the queue: what it is, and that it cannot '
        'be stopped from here', (tester) async {
      await pump(
        tester,
        desk(outside: const [LoadTakenPlace(place: 2, label: 'hisbible')]),
      );
      await mouseOn(tester, row('outside:2'));
      final card = find.byType(LoadRunHoverCard);
      expect(
        find.descendant(
          of: card,
          matching: find.text('Место 2 занято мимо очереди'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining('Остановить его отсюда нельзя'),
        ),
        findsOneWidget,
      );
    });
  });

  group('cards of runs past the queue (task 150)', () {
    Finder inCard(String text) => find.descendant(
      of: find.byType(LoadRunHoverCard),
      matching: find.text(text),
    );

    testWidgets('a run without the wrapper: its command, whose, where, why, '
        'what it uses, how long, that the session was told, how to stop it; '
        'no buttons', (tester) async {
      await pump(
        tester,
        desk(
          cpus: 14,
          outside: [
            bypass(
              cwd: '/Users/me/development/my/saqlume',
              command: const ['flutter', 'test', 'test/panel'],
              told: true,
            ),
          ],
        ),
        home: '/Users/me',
      );
      await mouseOn(tester, row('session_run:6000-1'));
      final card = find.byType(LoadRunHoverCard);
      expect(card, findsOneWidget);
      expect(inCard('flutter test test/panel'), findsNWidgets(2));
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining(
            'Сессия: saqlume-149',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(inCard('~/development/my/saqlume'), findsOneWidget);
      expect(
        inCard('Мимо очереди: команда запущена без saqlume-run'),
        findsOneWidget,
      );
      expect(
        inCard('Ест 1240%: 12.4 ядра из 14, за последние 30 с'),
        findsOneWidget,
      );
      expect(inCard('Идёт 9 мин, с 00:03; замечен в 00:05'), findsOneWidget);
      expect(inCard('Сессии оставлена записка'), findsOneWidget);
      expect(
        inCard('Остановить его можно в «Процессах» или остановкой сессии'),
        findsOneWidget,
      );
      expect(find.byType(RowAction), findsNothing);
      expect(_row(tester, 'session_run:6000-1').lit, isTrue);
    });

    testWidgets('a run the sandbox kept off the helper says it is the '
        'owner\'s setting; one the helper did not answer says so; an '
        'untold one says nothing of a note', (tester) async {
      await pump(
        tester,
        desk(cpus: 14, outside: [bypass(why: LoadRunWhy.sandbox)]),
      );
      await mouseOn(tester, row('session_run:6000-1'));
      expect(
        inCard(
          'Мимо очереди: saqlume-run был, но песочница не пускает его к helper',
        ),
        findsOneWidget,
      );
      expect(
        inCard('Это настройка песочницы владельца: README, «Heavy runs»'),
        findsOneWidget,
      );
      expect(inCard('Сессии оставлена записка'), findsNothing);

      // Wider: the line of this reason wants more than 400 points in the
      // cases' square glyphs, and 470 beside the card still fits the screen.
      await pump(
        tester,
        desk(cpus: 14, outside: [bypass(why: LoadRunWhy.notQueued)]),
        width: 470,
      );
      expect(
        inCard('Мимо очереди: saqlume-run был, но helper ему не ответил'),
        findsOneWidget,
      );
      expect(
        inCard('Это настройка песочницы владельца: README, «Heavy runs»'),
        findsNothing,
      );
    });

    testWidgets('a holder\'s card says what its tree uses above its share, '
        'and nothing of it with no measure', (tester) async {
      await pump(
        tester,
        desk(
          cpus: 14,
          holders: [
            LoadHolder(
              token: 't1',
              place: 1,
              session: 'claude-1',
              cwd: '/nowhere/saqlume',
              label: 'check.sh',
              command: const ['check.sh'],
              since: DateTime.utc(2026, 8, 19, 23, 58),
              heldSince: DateTime.utc(2026, 8, 20),
              cores: 6.9,
              share: const LoadShare(cpus: 7, memoryMb: 16384),
            ),
            holder(token: 't2', place: 2),
          ],
        ),
      );
      final mouse = await mouseOn(tester, row('run:t1'));
      final uses = inCard('Ест 690%: 6.9 ядра из 14, за последние 30 с');
      expect(uses, findsOneWidget);
      final share = inCard('Доля места: ядер — 7, памяти — 16\u00a0ГБ');
      expect(tester.getTopLeft(uses).dy, lessThan(tester.getTopLeft(share).dy));
      expect(
        inCard(
          'Доля — сколько обёртка отдаёт команде; «ест» — замер всего дерева '
          'прогона и демонов Gradle и Kotlin, которые на него работают',
        ),
        findsOneWidget,
      );
      await withClock(Clock.fixed(now), () async {
        await mouse.moveTo(tester.getCenter(row('run:t2')));
        await tester.pump();
      });
      expect(
        find.descendant(
          of: find.byType(LoadRunHoverCard),
          matching: find.textContaining('Ест '),
        ),
        findsNothing,
      );
    });

    // The space from one line's foot to the next one's top: none inside a
    // group of lines, a gap between groups, as in the mock.
    double space(WidgetTester tester, Finder above, Finder below) =>
        tester.getTopLeft(below).dy - tester.getBottomLeft(above).dy;

    testWidgets('a run past the queue: why stands apart, what it uses and how '
        'long are one group', (tester) async {
      await pump(tester, desk(cpus: 14, outside: [bypass()]));
      await mouseOn(tester, row('session_run:6000-1'));
      final why = inCard('Мимо очереди: команда запущена без saqlume-run');
      final uses = inCard('Ест 1240%: 12.4 ядра из 14, за последние 30 с');
      final time = inCard('Идёт 9 мин, с 00:03; замечен в 00:05');
      expect(space(tester, why, uses), greaterThan(0));
      expect(space(tester, uses, time), 0);
    });

    testWidgets('a holder\'s card: what it uses and its share are one group, '
        'apart from its place', (tester) async {
      await pump(
        tester,
        desk(
          cpus: 14,
          holders: [
            LoadHolder(
              token: 't1',
              place: 1,
              session: 'claude-1',
              cwd: '/nowhere/saqlume',
              label: 'check.sh',
              command: const ['check.sh'],
              since: DateTime.utc(2026, 8, 19, 23, 58),
              heldSince: DateTime.utc(2026, 8, 20),
              cores: 6.9,
              share: const LoadShare(cpus: 7, memoryMb: 16384),
            ),
          ],
        ),
      );
      await mouseOn(tester, row('run:t1'));
      final place = find.descendant(
        of: find.byType(LoadRunHoverCard),
        matching: find.textContaining('Место 1 из'),
      );
      final uses = inCard('Ест 690%: 6.9 ядра из 14, за последние 30 с');
      final share = inCard('Доля места: ядер — 7, памяти — 16 ГБ');
      expect(space(tester, place, uses), greaterThan(0));
      expect(space(tester, uses, share), 0);
    });
  });

  group('the project and the checkout, by git', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('load_desk_block_test');
      addTearDown(() => root.deleteSync(recursive: true));
    });

    testWidgets('a main checkout, a worktree and a folder inside one', (
      tester,
    ) async {
      final main = Directory('${root.path}/saqlume')..createSync();
      Directory('${main.path}/.git/worktrees/load-desk')
          .createSync(recursive: true);
      File('${main.path}/.git/worktrees/load-desk/commondir')
          .writeAsStringSync('../..\n');
      final copy = Directory('${main.path}/.claude/worktrees/load-desk')
        ..createSync(recursive: true);
      File('${copy.path}/.git')
          .writeAsStringSync('gitdir: ${main.path}/.git/worktrees/load-desk\n');
      final inside = Directory('${copy.path}/native')..createSync();
      await pump(
        tester,
        desk(
          holders: [
            holder(cwd: main.path, label: 'a', command: const ['a']),
            holder(
              token: 't2',
              place: 2,
              cwd: inside.path,
              label: 'b',
              command: const ['b'],
            ),
          ],
          waiting: [
            LoadWaiter(
              token: 'w1',
              position: 1,
              cwd: copy.path,
              label: 'c',
              command: const ['c'],
              since: now,
            ),
          ],
        ),
      );
      expect(_row(tester, 'run:t1').label, 'a · saqlume');
      expect(_row(tester, 'run:t2').label, 'b · saqlume · load-desk');
      expect(_row(tester, 'run:w1').label, 'c · saqlume · load-desk');
    });
  });

  /// The words at a row's right end, and the heading's, stand beside a
  /// name and a button, uncut. The sheet of the decision drew them in the
  /// panel's own fonts (`.git/wip/2026-12-14-151-mock-dark.png`): a row
  /// «останавливается» beside a session's name and the stop at 300 points,
  /// and, at 260, the held heading «2 из 4 · ждут 2» beside «придержана» and
  /// the button, the block's name cut. The words are held to those lengths
  /// in either language: characters, as `devices_block_test.dart` holds its
  /// own, since the cases' font is not the panel's. See
  /// `docs/conventions.md`.
  const rowBudget = 15;
  const headingBudget = 25;

  for (final language in ['en', 'ru']) {
    test('the row\'s and the heading\'s end words fit in $language', () {
      final words = lookupAppLocalizations(Locale(language));
      final atRowEnd = <String, String>{
        'loadRunTaking': words.loadRunTaking,
        'loadRunStopping': words.loadRunStopping,
        'cores and time': words.loadRunCores('1240%', '59 мин'),
      };
      for (final entry in atRowEnd.entries) {
        expect(
          entry.value.length,
          lessThanOrEqualTo(rowBudget),
          reason: '${entry.key} in $language: «${entry.value}»',
        );
      }
      final heading = <String, String>{
        'held, taken and waiting':
            words.loadDeskTaken(4, 4) +
            words.loadDeskWaiting(9) +
            words.loadDeskHeld,
        'taken beyond the places, and waiting':
            words.loadDeskTakenExtra(5, 4, 1) + words.loadDeskWaiting(9),
        'free': words.loadDeskFree(4, 4),
        'held and idle': words.loadDeskTaken(0, 4) + words.loadDeskHeld,
        // A line of its own, with the whole row for it: held to no more
        // than the heading's words beside a sign and a button.
        'loadDeskNoDeskShort': words.loadDeskNoDeskShort,
      };
      for (final entry in heading.entries) {
        expect(
          entry.value.length,
          lessThanOrEqualTo(headingBudget),
          reason: '${entry.key} in $language: «${entry.value}»',
        );
      }
    });
  }

  test('keys of rows are unique by kind and token, and the block owns '
      'them all', () {
    final shown = desk(
      holders: [holder(token: '2')],
      waiting: [waiter(token: '3')],
      outside: [
        const LoadTakenPlace(place: 2),
        bypass(runKey: '2'),
      ],
    );
    final keys = [
      for (final run in shown.holders) run.key,
      for (final run in shown.waiting) run.key,
      for (final row in shown.outside) row.key,
    ];
    expect(keys.toSet(), hasLength(keys.length));
    expect(keys.where((key) => !LoadDeskBlock.ownsKey(key)), isEmpty);
  });
}

const _standKey = Key('stand-in');

/// The rows the block hands its [CompactBlock], in order.
List<CompactRow> _rows(WidgetTester tester) => [
  for (final block in tester.widgetList<CompactBlock>(
    find.byType(CompactBlock),
  ))
    ...block.rows.whereType<CompactRow>(),
];

CompactRow _row(WidgetTester tester, String key) =>
    _rows(tester).singleWhere((row) => row.key == ValueKey(key));

/// The panel's side of a block's card, as the panel takes it: the row's key
/// while the pointer is on it, the card it builds and the buttons it hands.
class _StandIn extends StatefulWidget {
  const _StandIn({super.key, required this.block, this.width = 400});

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
