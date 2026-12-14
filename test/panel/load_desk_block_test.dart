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
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/load_desk_block.dart';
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
  );

  LoadWaiter waiter({
    String token = 'w1',
    int position = 1,
    String? session,
    String? sessionName = 'denary',
    String label = 'tlc Queue',
  }) => LoadWaiter(
    token: token,
    position: position,
    session: session,
    sessionName: sessionName,
    cwd: '/nowhere/denary',
    label: label,
    command: const ['tlc', 'Queue'],
    since: DateTime.utc(2026, 8, 20, 0, 7),
  );

  LoadDesk desk({
    bool held = false,
    bool files = true,
    List<LoadHolder> holders = const [],
    List<LoadWaiter> waiting = const [],
    List<LoadOutsideRow> outside = const [],
  }) => LoadDesk(
    held: held,
    places: 2,
    share: const LoadShare(cpus: 7, memoryMb: 16384),
    files: files,
    holders: holders,
    waiting: waiting,
    outside: outside,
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

    testWidgets('an empty desk is its heading alone, with the hold (R9)', (
      tester,
    ) async {
      await pump(tester, desk());
      expect(find.text('Прогоны'), findsOneWidget);
      expect(find.text('свободно: 2 из 2'), findsOneWidget);
      // Held, it says the count beside «held».
      await pump(tester, desk(held: true));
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
        'Мест: 2. На место: ядер — 7, памяти — 16.0\u00a0ГБ.',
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

  group('cards', () {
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
        inCard('Доля места: ядер — 7, памяти — 16.0\u00a0ГБ'),
        findsOneWidget,
      );
      expect(_row(tester, 'run:t1').lit, isTrue);
      final stop = find.byKey(const Key('load-card-stop-t1'));
      expect(stop, findsOneWidget);
      await tester.tap(stop);
      expect(pressed, ['stop t1 kill false']);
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

  test('keys of rows are unique by kind and token', () {
    final shown = desk(
      holders: [holder(token: '2')],
      waiting: [waiter(token: '3')],
      outside: const [LoadTakenPlace(place: 2)],
    );
    final keys = [
      for (final run in shown.holders) run.key,
      for (final run in shown.waiting) run.key,
      for (final row in shown.outside) row.key,
    ];
    expect(keys.toSet(), hasLength(keys.length));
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
  const _StandIn({super.key, required this.block});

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
          width: 400,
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
