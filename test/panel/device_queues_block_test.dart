import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/core/model/adb_facts.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/device_queues_block.dart';
import 'package:saqlume/panel/blocks/load_desk_block.dart';
import 'package:saqlume/panel/blocks/queues_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/hover_card.dart';

import '../support/snapshot_fixtures.dart';

/// The block of the queues for the devices (task 547): each phone somebody
/// holds, who holds it, who waits for it, and the owner's hand on the lease.
/// The clock reads in the zone of the machine, so the cases pin UTC:
/// `TZ=UTC flutter test`.
void main() {
  final now = DateTime.utc(2026, 8, 20);
  DateTime after(int minutes) => now.add(Duration(minutes: minutes));

  final known = AgentSession.fromJson(
    agentSessionJson(id: 'claude-1', vendor: 'claude', name: 'app-149'),
  );

  SessionHolder session(
    String? name, {
    String? row,
    String? cwd = '~/hisbible',
    bool live = true,
  }) => SessionHolder(
    vendor: 'claude',
    name: name,
    cwd: cwd,
    rowId: row,
    live: live,
  );

  DeviceLease lease(
    String device, {
    String? title,
    LeaseHolderView? holder,
    List<LeaseWaiterView> waiting = const [],
    LeaseHandoverView? handover,
    bool claim = false,
  }) => DeviceLease(
    device: device,
    title: title,
    platform: 'ios',
    holder: holder ?? session('hb#96'),
    until: after(30),
    waiting: waiting,
    handover: handover,
    claim: claim,
  );

  LeaseWaiterView waiter(
    String name,
    int minutes, [
    List<String> among = const [],
  ]) => LeaseWaiterView(
    holder: session(name),
    until: after(minutes),
    among: among,
  );

  late List<String> pressed;
  setUp(() => pressed = []);

  Future<void> pump(
    WidgetTester tester,
    List<DeviceLease> leases, {
    List<DeviceQueue> queues = const [],
    Map<String, ({String name, String said})> problems = const {},
    Map<String, AdbPress> presses = const {},
    Set<String> busy = const {},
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
              block: (cardFor, onHover, onCardChanged, onCloseCard) =>
                  DeviceQueuesBlock(
                    leases: {for (final each in leases) each.device: each},
                    queues: {for (final each in queues) each.device: each},
                    problems: problems,
                    pressOf: (device) => presses[device],
                    leaseUnderWay: (device) =>
                        busy.contains(device) || presses.containsKey(device),
                    sessionOf: (id) => id == known.id ? known : null,
                    link: (
                      markOf: (context, id) => null,
                      open: (id) => pressed.add('open $id'),
                    ),
                    home: '/nowhere',
                    onDrop: (device) => pressed.add('drop $device'),
                    onSeize: (device) => pressed.add('seize $device'),
                    onHandOver: (device, to) =>
                        pressed.add('hand over $device ${to.name}'),
                    onDismissProblem: (device) =>
                        pressed.add('dismiss $device'),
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
    await withClock(Clock.fixed(now), () async {
      await mouse.moveTo(tester.getCenter(target));
      await tester.pump();
    });
    return mouse;
  }

  Finder row(String key) => find.byKey(ValueKey('device-queue:$key'));
  Finder inRow(String key, String words) => find.descendant(
    of: row(key),
    matching: find.textContaining(words, findRichText: true),
  );
  final card = find.byType(DeviceQueueHoverCard);
  Finder inCard(String words) => find.descendant(
    of: card,
    matching: find.textContaining(words, findRichText: true),
  );
  double top(WidgetTester tester, Finder of) => tester.getTopLeft(of).dy;

  group('what stands in the block', () {
    testWidgets('who holds a device until when, and who waits, in order', (
      tester,
    ) async {
      await pump(tester, [
        lease(
          'A-1',
          title: 'HisBible bench',
          waiting: [waiter('hb#103', 45), waiter('tez#41', 60)],
        ),
      ]);
      expect(find.text('Очереди за устройствами'), findsOneWidget);
      expect(find.text('HisBible bench'), findsOneWidget);
      expect(find.text('ждут 2'), findsOneWidget);
      expect(inRow('A-1/holder', 'hb#96'), findsWidgets);
      expect(inRow('A-1/holder', 'hisbible'), findsWidgets);
      expect(inRow('A-1/holder', 'до 00:30'), findsOneWidget);
      expect(find.text('ждут'), findsOneWidget);
      expect(inRow('A-1/0', 'hb#103'), findsWidgets);
      expect(inRow('A-1/1', 'tez#41'), findsWidgets);
      expect(top(tester, row('A-1/0')), lessThan(top(tester, row('A-1/1'))));

      await pump(tester, [
        lease('A-1', waiting: [waiter('hb#103', 45)]),
      ]);
      expect(find.text('ждёт 1'), findsOneWidget);
    });

    testWidgets('the owner\'s own, and what goes on with a device', (
      tester,
    ) async {
      await pump(tester, [
        lease('a', holder: const OwnerHolder()),
        lease(
          'b',
          handover: LeaseHandoverView(
            to: HandoverTarget.queue,
            until: after(5),
          ),
        ),
        lease(
          'c',
          handover: LeaseHandoverView(
            to: HandoverTarget.owner,
            until: after(5),
          ),
        ),
        lease('d', holder: session('tez#41', live: false)),
        lease('e', claim: true),
      ]);
      expect(inRow('a/holder', 'Занят тобой'), findsWidgets);
      expect(row('a/state-0'), findsNothing);
      expect(inRow('b/state-0', 'Отдаёт следующему до 00:05'), findsWidgets);
      expect(inRow('c/state-0', 'Отдаёт тебе до 00:05'), findsWidgets);
      expect(inRow('d/state-0', 'Сессия закончилась'), findsWidgets);
      expect(
        inRow('e/state-0', 'Подошла очередь, сессия ещё не взяла'),
        findsWidgets,
      );
    });

    testWidgets('a session by its row, or as somebody else\'s', (tester) async {
      await pump(tester, [
        lease('a', holder: session('old name', row: 'claude-1')),
        lease('b', holder: session(null, cwd: null)),
        lease('c', holder: session(null, live: false)),
      ]);
      expect(inRow('a/holder', 'app-149'), findsWidgets);
      expect(inRow('a/holder', 'old name'), findsNothing);
      expect(inRow('b/holder', 'чужая сессия'), findsWidgets);
      expect(inRow('c/holder', 'чужая сессия'), findsNothing);
      expect(inRow('c/holder', 'Claude'), findsWidgets);

      await tester.tap(row('a/holder'));
      expect(pressed, ['open claude-1']);
    });

    testWidgets('how many will do for one that waits for any', (tester) async {
      await pump(tester, [
        lease(
          'A-1',
          waiting: [
            waiter('hb#103', 45, ['HisBible bench', 'iPhone 17']),
            waiter('tez#41', 60),
          ],
        ),
      ]);
      expect(inRow('A-1/0', 'любое из 2'), findsOneWidget);
      expect(inRow('A-1/1', 'любое из'), findsNothing);
    });

    /// Nobody holds it, and there is nothing to end: it is waited for until
    /// it is back (task 549).
    testWidgets('one that is not there, with who waits for it', (tester) async {
      DeviceQueue away(String device, String title, {required bool off}) =>
          DeviceQueue(
            device: device,
            title: title,
            platform: 'ios',
            off: off,
            waiting: [
              waiter('hb#103', 45, ['HisBible bench', title]),
            ],
          );
      await pump(
        tester,
        [lease('A-1', title: 'HisBible bench')],
        queues: [
          away('B-2', 'iPhone 17', off: true),
          away('C-3', 'Ann', off: false),
        ],
      );
      expect(inRow('B-2/away', 'выключен'), findsWidgets);
      expect(inRow('C-3/away', 'не подключён'), findsWidgets);
      expect(row('B-2/holder'), findsNothing);
      expect(inRow('B-2/0', 'hb#103'), findsWidgets);
      expect(inRow('B-2/0', 'любое из 2'), findsOneWidget);
      expect(find.text('ждёт 1'), findsNWidgets(2));
      final names = ['Ann', 'HisBible bench', 'iPhone 17'];
      final tops = [for (final name in names) top(tester, find.text(name))];
      expect(tops, [...tops]..sort());

      await mouseOn(tester, row('B-2/away'));
      expect(card, findsOneWidget);
      expect(inCard('B-2'), findsOneWidget);
      expect(inCard('выключен'), findsOneWidget);
      expect(inCard('1. hb#103 · hisbible, до 00:45'), findsOneWidget);
      expect(
        inCard('подойдёт любое: HisBible bench, iPhone 17'),
        findsOneWidget,
      );
      expect(find.byType(RowAction), findsNothing);
    });

    testWidgets('by name, and two of one name told apart', (tester) async {
      await pump(tester, [
        lease('Z-9', title: 'iPhone 17'),
        lease('B-2', title: 'pixel'),
        lease('A-1', title: 'iPhone 17'),
        lease('C-3', title: 'Bench'),
      ]);
      final names = ['Bench', 'iPhone 17 · A-1', 'iPhone 17 · Z-9', 'pixel'];
      final tops = [for (final name in names) top(tester, find.text(name))];
      expect(tops, [...tops]..sort());
    });

    testWidgets('its keys are its own', (tester) async {
      expect(DeviceQueuesBlock.ownsKey('device-queue:A-1'), isTrue);
      expect(DeviceQueuesBlock.ownsKey('device-queue:A-1/holder'), isTrue);
      expect(DeviceQueuesBlock.ownsKey('queue:x'), isFalse);
      expect(DeviceQueuesBlock.ownsKey(null), isFalse);
      expect(LoadDeskBlock.ownsKey('device-queue:A-1'), isFalse);
      expect(QueuesBlock.ownsKey('device-queue:A-1'), isFalse);
    });
  });

  group('the card', () {
    testWidgets('says who waits until when, from the heading and any row', (
      tester,
    ) async {
      await pump(tester, [
        lease(
          'A-1',
          title: 'HisBible bench',
          waiting: [waiter('hb#103', 45), waiter('tez#41', 60)],
        ),
      ]);
      final mouse = await mouseOn(tester, find.text('HisBible bench'));
      for (final key in ['device-queue:A-1', 'device-queue:A-1/1']) {
        if (key.endsWith('/1')) {
          await withClock(Clock.fixed(now), () async {
            await mouse.moveTo(tester.getCenter(row('A-1/1')));
            await tester.pump();
          });
        }
        expect(
          tester
              .widget<DeviceQueuesBlock>(find.byType(DeviceQueuesBlock))
              .cardFor,
          key,
        );
        expect(card, findsOneWidget);
        expect(inCard('A-1'), findsOneWidget);
        expect(inCard('hb#96'), findsWidgets);
        expect(inCard('Ждут:'), findsOneWidget);
        expect(inCard('1. '), findsWidgets);
        expect(inCard(', до 00:45'), findsWidgets);
        expect(inCard(', до 01:00'), findsWidgets);
      }
    });

    testWidgets('opens from what goes on with the device, and not from a '
        'refusal of one nobody holds', (tester) async {
      await pump(
        tester,
        [lease('A-1', holder: session('hb#96', live: false))],
        problems: {
          'A-1': (name: 'A-1', said: 'Не вышло'),
          'B-2': (name: 'B-2', said: 'Не вышло'),
        },
        presses: {'A-1': AdbPress.handOverLease},
      );
      final mouse = await mouseOn(tester, row('B-2/problem'));
      expect(card, findsNothing);
      for (final key in ['A-1/state-0', 'A-1/under-way', 'A-1/problem']) {
        await withClock(Clock.fixed(now), () async {
          await mouse.moveTo(tester.getCenter(row(key)));
          await tester.pump();
        });
        expect(
          tester
              .widget<DeviceQueuesBlock>(find.byType(DeviceQueuesBlock))
              .cardFor,
          'device-queue:$key',
        );
        expect(card, findsOneWidget);
      }
    });

    /// The row cuts the project off first in a narrow side.
    testWidgets('names the project of each session, once', (tester) async {
      await pump(tester, [
        lease('A-1', waiting: [waiter('hb#103', 45)]),
        lease('B-2', holder: session(null, live: false)),
      ]);
      final mouse = await mouseOn(tester, row('A-1/holder'));
      expect(inCard('Занят: hb#96 · hisbible до 00:30'), findsOneWidget);
      expect(inCard('1. hb#103 · hisbible, до 00:45'), findsOneWidget);
      await withClock(Clock.fixed(now), () async {
        await mouse.moveTo(tester.getCenter(row('B-2/holder')));
        await tester.pump();
      });
      expect(inCard('Занят: Claude · hisbible до 00:30'), findsOneWidget);
    });

    testWidgets('has the three ways to take a device back', (tester) async {
      await pump(tester, [lease('A-1')]);
      await mouseOn(tester, row('A-1/holder'));
      await tester.tap(find.byKey(const Key('lease-seize-A-1')));
      await tester.tap(find.byKey(const Key('lease-hand-over-A-1')));
      await tester.tap(find.byKey(const Key('lease-release-after-A-1')));
      expect(pressed, [
        'seize A-1',
        'hand over A-1 owner',
        'hand over A-1 queue',
      ]);
      expect(find.byKey(const Key('lease-take-A-1')), findsNothing);
    });

    testWidgets('lets the owner\'s own go', (tester) async {
      await pump(tester, [lease('A-1', holder: const OwnerHolder())]);
      await mouseOn(tester, row('A-1/holder'));
      await tester.tap(find.byKey(const Key('lease-drop-A-1')));
      expect(pressed, ['drop A-1']);
    });

    testWidgets('its buttons rest while a press on the device is on its way, '
        'made here or in the devices block', (tester) async {
      await pump(tester, [lease('A-1')], busy: {'A-1'});
      await mouseOn(tester, row('A-1/holder'));
      await tester.tap(
        find.byKey(const Key('lease-seize-A-1')),
        warnIfMissed: false,
      );
      expect(pressed, isEmpty);
      expect(find.byKey(const Key('device-queue-busy-A-1')), findsNothing);

      await pump(
        tester,
        [
          lease('A-1', waiting: [waiter('hb#103', 45)]),
        ],
        presses: {'A-1': AdbPress.handOverLease},
      );
      expect(find.byKey(const Key('device-queue-busy-A-1')), findsOneWidget);
      expect(inRow('A-1/under-way', 'Прошу вернуть телефон'), findsWidgets);
    });

    testWidgets('goes with the device let go', (tester) async {
      // The last one: no row comes under the pointer in its place.
      await pump(tester, [lease('A-1'), lease('B-2')]);
      await mouseOn(tester, row('B-2/holder'));
      expect(card, findsOneWidget);
      await pump(tester, [lease('A-1')]);
      await tester.pump();
      expect(card, findsNothing);
    });
  });

  testWidgets('a refusal stands under its device, and at the top with the '
      'name once the device is let go', (tester) async {
    const problems = {'A-1': (name: 'HisBible bench', said: 'Не вышло')};
    await pump(tester, [
      lease('A-1', title: 'HisBible bench'),
      lease('B-2', title: 'Android'),
    ], problems: problems);
    expect(
      top(tester, row('A-1/problem')),
      greaterThan(top(tester, row('A-1/holder'))),
    );

    await pump(tester, [lease('B-2', title: 'Android')], problems: problems);
    expect(inRow('A-1/problem', 'HisBible bench'), findsWidgets);
    expect(inRow('A-1/problem', 'Не вышло'), findsWidgets);
    expect(
      top(tester, row('A-1/problem')),
      lessThan(top(tester, find.text('Android'))),
    );
    await tester.tap(find.byKey(const Key('device-queue-dismiss-A-1')));
    expect(pressed, ['dismiss A-1']);
  });
}

/// The panel's side of the card: the block beside it, and the card of the row
/// the pointer is on.
class _StandIn extends StatefulWidget {
  const _StandIn({required this.block});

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
          width: 460,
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
