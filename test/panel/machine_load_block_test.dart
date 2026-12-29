import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/load_memory.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/console/terminal_row.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/load_desk.dart';
import 'package:saqlume/core/model/machine_load.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/machine_load_block.dart';
import 'package:saqlume/panel/blocks/machine_load_rows.dart';
import 'package:saqlume/panel/compact_block.dart';

const _gb = 1 << 30;
final _now = DateTime.utc(2026, 12, 29, 12);

AgentSession _session(
  String id, {
  String vendor = 'claude',
  Map<String, Object?> more = const {},
}) => AgentSession.fromJson({
  ...more,
  'id': id,
  'vendor': vendor,
  'state': 'working',
  'cwd_basename': id,
  'name': id,
  'own': true,
});

MachineLoadGroup _group(
  LoadGroupKind kind, {
  double cores = 0,
  double gb = 0.05,
  String? session,
  String? token,
  String? runKey,
  String? name,
  String? project,
  String? run,
  String? title,
  String? device,
  String platform = 'ios_simulator',
  String? tty,
  List<int> pids = const [],
}) => MachineLoadGroup(
  kind: kind,
  cores: cores,
  bytes: (gb * _gb).round(),
  session: session,
  token: token,
  runKey: runKey,
  name: name,
  project: project,
  run: run,
  title: title,
  device: device,
  platform: device == null ? null : platform,
  tty: tty,
  processes: [for (final pid in pids) (pid: pid, startedAt: _now)],
);

MachineLoad _load(
  List<MachineLoadGroup> groups, {
  double? cores = 12.4,
  int memory = 31,
}) => MachineLoad(
  cpus: 14,
  cores: cores,
  ownCores: cores == null
      ? null
      : groups.fold<double>(0, (sum, group) => sum + group.cores),
  memoryBytes: memory * _gb,
  memoryTotalBytes: 36 * _gb,
  ownMemoryBytes: groups.fold<int>(0, (sum, group) => sum + group.bytes),
  groups: groups,
);

final _lease = DeviceLease(
  device: 'S',
  platform: 'ios',
  title: 'iPhone 17',
  holder: const SessionHolder(
    vendor: 'claude',
    rowId: 'a',
    name: 'a',
    live: true,
  ),
  until: _now.add(const Duration(hours: 1)),
);

final _busy = [
  _group(LoadGroupKind.session, session: 'a', cores: 0.1, gb: 0.5, pids: [1]),
  _group(LoadGroupKind.run, session: 'a', token: 't', cores: 5, gb: 2),
  _group(
    LoadGroupKind.program,
    session: 'a',
    name: 'dart',
    cores: 0.4,
    gb: 1.2,
    pids: [11, 12, 13],
  ),
  _group(LoadGroupKind.device, device: 'S', cores: 1.9, gb: 3.3),
  _group(LoadGroupKind.session, session: 'b', gb: 0.4),
  _group(LoadGroupKind.session, session: 'c', gb: 0.3),
  _group(LoadGroupKind.device, device: 'T', title: 'iPad', cores: 0.8, gb: 1.6),
  _group(
    LoadGroupKind.routine,
    project: '/p',
    run: 'r1',
    title: 'Сборка ночью',
    cores: 0.6,
    gb: 0.3,
  ),
  _group(LoadGroupKind.saqlume, cores: 0.3, gb: 0.7),
];

final _desk = LoadDesk(
  held: false,
  places: 2,
  holders: [
    LoadHolder(
      token: 't',
      place: 1,
      session: 'a',
      sessionName: 'a',
      cwd: '/p',
      label: 'тесты водителя',
      command: const ['flutter', 'test'],
      since: _now,
      heldSince: _now,
    ),
  ],
);

/// The block with its card beside it, as the panel keeps them.
class _Bench extends StatefulWidget {
  const _Bench({
    super.key,
    required this.load,
    required this.memory,
    this.width = 330,
    this.presses = const MachineLoadPresses(),
    this.shutdowns = const {},
    this.problems = const {},
    this.isStopping,
    this.monitored = true,
    this.sessions = const [],
  });

  /// The sessions besides «a», «b» and «c».
  final List<AgentSession> sessions;

  final MachineLoad? load;
  final LoadMemory memory;
  final double width;
  final MachineLoadPresses presses;
  final Map<String, bool> shutdowns;
  final Map<String, ({String name, String said})> problems;
  final bool Function(MachineLoadGroup group)? isStopping;
  final bool monitored;

  @override
  State<_Bench> createState() => _BenchState();
}

class _BenchState extends State<_Bench> {
  String? open;
  WidgetBuilder? card;
  RowCardActions? actions;

  void close() => setState(() => open = card = actions = null);

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        width: widget.width,
        child: MachineLoadBlock(
          load: widget.load,
          monitored: widget.monitored,
          sources: LoadContext(
            sessions: [
              _session('a'),
              _session('b'),
              _session('c'),
              ...widget.sessions,
            ],
            leases: {'S': _lease},
            terminals: const <TerminalRow>[],
          ),
          memory: widget.memory,
          desk: _desk,
          runs: {
            for (final run in _desk.holders) run.token: (run: run, queue: null),
          },
          presses: widget.presses,
          shutdowns: widget.shutdowns,
          problems: widget.problems,
          isStopping: widget.isStopping,
          cardFor: open,
          onHover: (key, row, card, actions) {
            // The pointer that leaves goes to the card: only another row
            // takes the card away.
            if (key == null) return;
            setState(() {
              open = key;
              this.card = card;
              this.actions = actions;
            });
          },
          onCloseCard: close,
          onCardChanged: () => WidgetsBinding.instance.addPostFrameCallback(
            (_) => mounted ? setState(() {}) : null,
          ),
        ),
      ),
      if (card case final card?)
        SizedBox(
          width: 300,
          child: Builder(
            builder: (context) => Column(
              key: ValueKey('card-$open'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                card(context),
                Row(children: actions?.build(context) ?? const []),
              ],
            ),
          ),
        ),
    ],
  );
}

void main() {
  Future<void> show(WidgetTester tester, _Bench bench) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await withClock(
      Clock.fixed(_now),
      () => tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: saqlumeTheme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ru'),
          home: Scaffold(
            body: Align(alignment: Alignment.topLeft, child: bench),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder rowOf(String label) => find.text(label);

  Future<TestGesture> pointer(WidgetTester tester, Finder at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(740, 690));
    await mouse.moveTo(tester.getCenter(at));
    await tester.pump();
    await tester.pump();
    return mouse;
  }

  double top(WidgetTester tester, String label) =>
      tester.getTopLeft(rowOf(label).first).dy;

  Finder inCard(Finder finder) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) => value.startsWith('card-'),
        _ => false,
      },
    ),
    matching: finder,
  );

  testWidgets('a session unfolds by its mark, and stays so elsewhere', (
    tester,
  ) async {
    final memory = LoadMemory();
    await show(tester, _Bench(load: _load(_busy), memory: memory));
    expect(rowOf('симулятор iPhone 17'), findsNothing);
    await tester.tap(find.byKey(const Key('load-fold-load:session\u0000a')));
    await tester.pump();
    expect(rowOf('симулятор iPhone 17'), findsOneWidget);
    // Another side of the window, the same memory.
    await tester.pumpWidget(const SizedBox());
    await show(tester, _Bench(load: _load(_busy), memory: memory));
    expect(rowOf('симулятор iPhone 17'), findsOneWidget);
  });

  testWidgets('under the pointer the rows stand and their numbers go on', (
    tester,
  ) async {
    MachineLoad now(double a, double b) => _load([
      _group(LoadGroupKind.session, session: 'a', cores: a, gb: 2),
      _group(LoadGroupKind.session, session: 'b', cores: b, gb: 2),
    ]);
    final memory = LoadMemory();
    final bench = GlobalKey();
    Future<void> look(MachineLoad load) =>
        show(tester, _Bench(key: bench, load: load, memory: memory));
    await look(now(5, 1));
    expect(top(tester, 'a'), lessThan(top(tester, 'b')));
    final mouse = await pointer(tester, rowOf('b'));

    await look(now(2, 6));
    expect(top(tester, 'a'), lessThan(top(tester, 'b')));
    expect(find.text('6.0'), findsOneWidget);

    // Off the block and its card closed, they stand by what they take.
    await mouse.moveTo(const Offset(740, 690));
    tester.state<_BenchState>(find.byType(_Bench)).close();
    await tester.pump();
    await tester.pump();
    expect(top(tester, 'b'), lessThan(top(tester, 'a')));
  });

  testWidgets('the card closes once its row is gone', (tester) async {
    final memory = LoadMemory();
    final bench = GlobalKey();
    await show(tester, _Bench(key: bench, load: _load(_busy), memory: memory));
    await pointer(tester, rowOf('симулятор iPad, ничей'));
    expect(inCard(find.text('Симулятор iPad')), findsOneWidget);
    // Held under the pointer, it stays with no numbers and no button.
    await show(
      tester,
      _Bench(
        key: bench,
        load: _load([
          for (final group in _busy)
            if (group.device != 'T') group,
        ]),
        memory: memory,
        presses: MachineLoadPresses(onShutDown: (_, _) {}),
      ),
    );
    await tester.pump();
    expect(rowOf('симулятор iPad, ничей'), findsOneWidget);
    expect(inCard(find.text('Уже закончилось')), findsOneWidget);
    expect(inCard(find.byType(IconButton)), findsNothing);
    // With no load at all there is no row to keep.
    await show(tester, _Bench(key: bench, load: null, memory: memory));
    await tester.pump();
    await tester.pump();
    expect(inCard(find.text('Симулятор iPad')), findsNothing);
  });

  testWidgets('a card has the stop of what can be stopped, and says why for '
      'the rest', (tester) async {
    final said = <String>[];
    final memory = LoadMemory()
      ..turn('load:session\u0000a')
      ..turn('load:all\u0000saqlume');
    await show(
      tester,
      _Bench(
        load: _load(_busy),
        memory: memory,
        presses: MachineLoadPresses(
          onStopSession: (session) => said.add('session ${session.id}'),
          onStopRun: (run, {required kill}) => said.add('run ${run.run.token}'),
          onStopPrograms: (row, name) =>
              said.add('programs $name ${row.group?.processes.length}'),
          onStopRoutine: (row, title) => said.add('routine $title'),
          onShutDown: (row, name) => said.add('off $name'),
          onSeize: (row, name) => said.add('seize $name'),
        ),
      ),
    );
    final mouse = await pointer(tester, rowOf('a'));
    Future<void> press(String label, String key) async {
      await mouse.moveTo(tester.getCenter(rowOf(label).first));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(Key(key)));
      await tester.pump();
    }

    await mouse.moveTo(tester.getCenter(rowOf('прогон: тесты водителя')));
    await tester.pump();
    await tester.pump();
    expect(inCard(find.textContaining('Место 1 из 2 · идёт')), findsOneWidget);
    await press('a', 'load-stop-session-load:session\u0000a');
    await press('dart', 'load-stop-load:program\u0000a\u0000dart');
    await press(
      'сценарий: Сборка ночью',
      'load-stop-routine-load:routine\u0000/p\u0000r1',
    );
    await press(
      'симулятор iPhone 17',
      'load-shut-down-load:device\u0000ios_simulator\u0000S',
    );
    await press(
      'симулятор iPad, ничей',
      'load-shut-down-load:device\u0000ios_simulator\u0000T',
    );
    expect(said, [
      'session a',
      'programs dart 3',
      'routine Сборка ночью',
      'off симулятор iPhone 17',
      'off симулятор iPad',
    ]);

    for (final (label, why) in [
      ('агент и остальное', 'Сам агент и мелкие программы'),
      ('вне saqlume', 'Отсюда saqlume это не останавливает'),
    ]) {
      await mouse.moveTo(tester.getCenter(rowOf(label)));
      await tester.pump();
      await tester.pump();
      expect(inCard(find.textContaining(why)), findsOneWidget, reason: label);
      expect(inCard(find.byType(RowAction)), findsNothing, reason: label);
    }
  });

  testWidgets('a session «Agents» does not stop has no stop here either', (
    tester,
  ) async {
    final others = [
      _session('job', more: {'job_id': 'j1', 'pid': 7}),
      _session('window', vendor: 'codex', more: {'pid': 8}),
      _session('thread', vendor: 'codex', more: {'thread_id': 't1'}),
    ];
    await show(
      tester,
      _Bench(
        load: _load([
          _group(LoadGroupKind.session, session: 'a', cores: 1),
          for (final session in others)
            _group(LoadGroupKind.session, session: session.id, cores: 1),
        ]),
        memory: LoadMemory(),
        sessions: others,
        presses: MachineLoadPresses(onStopSession: (_) => fail('pressed')),
      ),
    );
    final mouse = await pointer(tester, rowOf('a'));
    expect(inCard(find.byType(RowAction)), findsOneWidget);
    expect(inCard(find.textContaining('в «Агентах»')), findsNothing);
    for (final session in others) {
      await mouse.moveTo(tester.getCenter(rowOf(session.id)));
      await tester.pump();
      await tester.pump();
      expect(inCard(find.byType(RowAction)), findsNothing, reason: session.id);
      expect(
        inCard(find.textContaining('в «Агентах»')),
        findsOneWidget,
        reason: session.id,
      );
    }
  });

  testWidgets('two simulators of one name are told apart, on the row, in the '
      'card and in the question', (tester) async {
    final said = <String>[];
    MachineLoadGroup simulator(String device) => _group(
      LoadGroupKind.device,
      device: device,
      title: 'iPhone 17',
      cores: 1,
    );
    await show(
      tester,
      _Bench(
        width: 440,
        load: _load([
          simulator('8B1E2988-05D8-4FAB-9A10-0A8AD3F0C6E1'),
          simulator('A644D0B1-4FB0-4D9B-A814-9B74031276B8'),
          _group(LoadGroupKind.device, device: 'T', title: 'iPad', cores: 1),
        ]),
        memory: LoadMemory(),
        presses: MachineLoadPresses(onShutDown: (_, name) => said.add(name)),
      ),
    );
    expect(rowOf('симулятор iPad, ничей'), findsOneWidget);
    expect(rowOf('симулятор iPhone 17 · 8B1E2988, ничей'), findsOneWidget);
    await pointer(tester, rowOf('симулятор iPhone 17 · A644D0B1, ничей'));
    expect(inCard(find.text('Симулятор iPhone 17 · A644D0B1')), findsOneWidget);
    await tester.tap(inCard(find.byType(RowAction)));
    expect(said, ['симулятор iPhone 17 · A644D0B1']);
  });

  testWidgets('what was told to stop has no second press', (tester) async {
    await show(
      tester,
      _Bench(
        load: _load(_busy),
        memory: LoadMemory()..turn('load:session\u0000a'),
        isStopping: (group) => group.name == 'dart',
        presses: MachineLoadPresses(onStopPrograms: (_, _) {}),
      ),
    );
    expect(find.text('останавливается'), findsOneWidget);
    await pointer(tester, rowOf('dart'));
    expect(inCard(find.byType(RowAction)), findsNothing);
  });

  testWidgets('a device on its way off has no second press, one that stayed '
      'on says so', (tester) async {
    final memory = LoadMemory()..turn('load:session\u0000a');
    Future<void> look(Map<String, bool> shutdowns) => show(
      tester,
      _Bench(
        load: _load(_busy),
        memory: memory,
        shutdowns: shutdowns,
        presses: MachineLoadPresses(onShutDown: (_, _) => fail('pressed')),
      ),
    );
    await look({'S': false});
    expect(find.text('выключается'), findsOneWidget);
    await pointer(tester, rowOf('симулятор iPhone 17'));
    await tester.tap(
      find.byKey(
        const Key('load-shut-down-load:device\u0000ios_simulator\u0000S'),
      ),
    );
    await look({'S': true});
    expect(find.text('выключается'), findsNothing);
    expect(
      find.text('Не выключилось: симулятор iPhone 17. Аренда снята.'),
      findsOneWidget,
    );
  });

  testWidgets('what a press could not do outlives its row till it is '
      'dismissed', (tester) async {
    final gone = <String>[];
    await show(
      tester,
      _Bench(
        load: _load(_busy),
        memory: LoadMemory(),
        problems: const {'load:gone': (name: 'симулятор X', said: 'не вышло')},
        presses: MachineLoadPresses(onDismissProblem: gone.add),
      ),
    );
    expect(find.text('симулятор X: не вышло'), findsOneWidget);
    await tester.tap(find.byKey(const Key('load-problem-dismiss-load:gone')));
    expect(gone, ['load:gone']);
  });

  testWidgets('what cannot be said is said so, and no nought is made up', (
    tester,
  ) async {
    final memory = LoadMemory();
    await show(tester, _Bench(load: null, memory: memory));
    expect(find.textContaining('Helper старой версии'), findsOneWidget);
    await show(tester, _Bench(load: _load(_busy, cores: null), memory: memory));
    expect(find.text('считаю'), findsOneWidget);
    expect(find.text('0.0'), findsNothing);
    await show(
      tester,
      _Bench(load: _load(_busy), memory: memory, monitored: false),
    );
    expect(find.text('a'), findsNothing);
    // More memory by the programs than is taken: no number for the rest.
    await show(tester, _Bench(load: _load(_busy, memory: 3), memory: memory));
    expect(find.text('—'), findsOneWidget);
  });

  testWidgets('in a narrow side nothing overflows', (tester) async {
    for (final width in [180.0, 220.0, 260.0, 300.0, 420.0]) {
      final memory = LoadMemory()..turn('load:session\u0000a');
      await show(
        tester,
        _Bench(load: _load(_busy), memory: memory, width: width),
      );
      expect(tester.takeException(), isNull, reason: '$width');
    }
  });
}
