import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/load_memory.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/machine_load.dart';
import 'package:saqlume/panel/blocks/machine_load_rows.dart';

const _gb = 1 << 30;
final _now = DateTime.utc(2026, 12, 29, 12);

AgentSession _session(String id, {bool own = true, String? parent}) =>
    AgentSession.fromJson({
      'id': id,
      'vendor': 'claude',
      'state': 'working',
      'cwd_basename': id,
      'name': id,
      'own': own,
      'parent_session_id': ?parent,
    });

MachineLoadGroup _group(
  LoadGroupKind kind, {
  double cores = 1,
  double gb = 1,
  String? session,
  String? token,
  String? name,
  String? device,
  String? tty,
  int? pid,
}) => MachineLoadGroup(
  kind: kind,
  cores: cores,
  bytes: (gb * _gb).round(),
  session: session,
  token: token,
  name: name,
  device: device,
  platform: device == null ? null : 'ios_simulator',
  tty: tty,
  processes: [if (pid != null) (pid: pid, startedAt: _now)],
);

MachineLoad _load(
  List<MachineLoadGroup> groups, {
  double? cores = 12,
  double? own,
  int memory = 30,
  int? ownMemory,
}) => MachineLoad(
  cpus: 14,
  cores: cores,
  ownCores: cores == null
      ? null
      : own ?? groups.fold<double>(0, (sum, group) => sum + group.cores),
  memoryBytes: memory * _gb,
  memoryTotalBytes: 36 * _gb,
  ownMemoryBytes:
      ownMemory ?? groups.fold<int>(0, (sum, group) => sum + group.bytes),
  groups: groups,
);

DeviceLease _lease(String device, LeaseHolderView holder) =>
    DeviceLease(device: device, platform: 'ios', holder: holder, until: _now);

SessionHolder _held(String id) =>
    SessionHolder(vendor: 'claude', rowId: id, live: true);

List<LoadRow> _rows(
  MachineLoad load, {
  LoadContext context = const LoadContext(),
  LoadMemory? memory,
  DateTime? now,
}) => loadRows(
  load,
  context: context,
  memory: memory ?? LoadMemory(),
  now: now ?? _now,
);

LoadRow _row(List<LoadRow> rows, LoadRowKind kind) =>
    rows.singleWhere((row) => row.kind == kind);

void main() {
  test('a session is its agent, its runs, its programs and its device', () {
    final rows = _rows(
      _load([
        _group(LoadGroupKind.session, session: 'a', cores: 0.1, gb: 0.5),
        _group(LoadGroupKind.run, session: 'a', token: 't', cores: 5),
        _group(LoadGroupKind.program, session: 'a', name: 'dart', cores: 1),
        _group(LoadGroupKind.device, device: 'S', cores: 2, gb: 3),
      ]),
      context: LoadContext(
        sessions: [_session('a')],
        leases: {'S': _lease('S', _held('a'))},
      ),
    );
    final session = _row(rows, LoadRowKind.session);
    expect(session.session?.id, 'a');
    expect(session.cores, closeTo(8.1, 1e-9));
    expect(session.bytes, (5.5 * _gb).round());
    expect(session.parts.map((part) => part.kind), [
      LoadRowKind.run,
      LoadRowKind.device,
      LoadRowKind.program,
      LoadRowKind.rest,
    ]);
  });

  test('no two rows share a key, those folded away too', () {
    final keys = <String>[];
    void gather(List<LoadRow> rows) {
      for (final row in rows) {
        keys.add(row.key);
        gather(row.parts);
      }
    }

    gather(
      _rows(
        _load([
          _group(LoadGroupKind.session, session: 'a'),
          _group(LoadGroupKind.program, session: 'a', name: 'dart'),
          _group(LoadGroupKind.session, session: 'b', cores: 0, gb: 0),
          _group(LoadGroupKind.left, session: 'c', name: 'dart'),
          _group(LoadGroupKind.agents, name: 'claude'),
          _group(LoadGroupKind.saqlume),
        ]),
        context: LoadContext(sessions: [_session('a'), _session('b')]),
      ),
    );
    expect(keys.toSet(), hasLength(keys.length));
  });

  test('a session that is its agent alone unfolds into nothing', () {
    final rows = _rows(
      _load([_group(LoadGroupKind.session, session: 'a')]),
      context: LoadContext(sessions: [_session('a')]),
    );
    expect(_row(rows, LoadRowKind.session).parts, isEmpty);
  });

  test('a device of a child counts for the parent, as «Agents» has it', () {
    final rows = _rows(
      _load([
        _group(LoadGroupKind.session, session: 'a'),
        _group(LoadGroupKind.device, device: 'S'),
      ]),
      context: LoadContext(
        sessions: [
          _session('a'),
          _session('b', parent: 'a'),
        ],
        leases: {'S': _lease('S', _held('b'))},
      ),
    );
    expect(_row(rows, LoadRowKind.session).parts.first.lease, isNotNull);
  });

  test(
    'a device nobody holds, the owner or a session outside is by itself',
    () {
      for (final lease in [
        null,
        _lease('S', const OwnerHolder()),
        _lease('S', _held('x')),
        _lease('S', _held('gone')),
      ]) {
        final rows = _rows(
          _load([_group(LoadGroupKind.device, device: 'S')]),
          context: LoadContext(
            sessions: [_session('x', own: false)],
            leases: {'S': ?lease},
          ),
        );
        expect(rows.map((row) => row.kind), [
          LoadRowKind.device,
          LoadRowKind.outside,
        ]);
        expect(rows.first.lease, lease);
      }
    },
  );

  test('a command run in the window\'s name is of its session', () {
    final rows = _rows(
      _load([
        _group(LoadGroupKind.session, session: 'a'),
        _group(LoadGroupKind.windowChild, pid: 7, cores: 3),
      ]),
      context: LoadContext(sessions: [_session('a')], commands: {7: 'a'}),
    );
    expect(
      _row(rows, LoadRowKind.session).parts.first.kind,
      LoadRowKind.command,
    );
  });

  test('a terminal has a row while it takes something', () {
    const terminal = (
      id: 't1',
      name: '~/dev',
      folder: '~/dev',
      running: 'htop',
      asleep: false,
      facts: null,
    );
    const context = LoadContext(
      terminals: [terminal],
      terminalTtys: {'t1': 'ttys004'},
    );
    MachineLoad taking(double cores) => _load([
      _group(
        LoadGroupKind.windowChild,
        pid: 7,
        tty: 'ttys004',
        cores: cores,
        gb: 0.1,
      ),
      _group(LoadGroupKind.saqlume),
    ]);
    expect(
      _row(_rows(taking(2), context: context), LoadRowKind.terminal).terminal,
      terminal,
    );
    final idle = _rows(taking(0), context: context);
    expect(idle.map((row) => row.kind), [
      LoadRowKind.saqlume,
      LoadRowKind.outside,
    ]);
    expect(idle.first.parts.last.kind, LoadRowKind.terminal);
  });

  test('every group is in one row, and the rest is outside', () {
    final load = _load([
      _group(LoadGroupKind.session, session: 'a', cores: 2),
      _group(LoadGroupKind.session, session: 'b', cores: 0, gb: 0.2),
      _group(LoadGroupKind.program, session: 'a', name: 'dart'),
      _group(LoadGroupKind.device, device: 'S', cores: 0.5),
      _group(LoadGroupKind.routine, cores: 0.5),
      _group(LoadGroupKind.simulatorService, cores: 0.5),
      _group(LoadGroupKind.buildDaemon, name: 'gradle', cores: 0.5),
      _group(LoadGroupKind.left, session: 'z', name: 'node', cores: 0.5),
      _group(LoadGroupKind.windowChild, pid: 9, cores: 0.5),
      _group(LoadGroupKind.saqlume, cores: 0.5),
      _group(LoadGroupKind.agents, name: 'codex', cores: 0.5),
    ]);
    final rows = _rows(
      load,
      context: LoadContext(sessions: [_session('a'), _session('b')]),
    );
    expect(
      rows.fold<double>(0, (sum, row) => sum + row.cores!),
      closeTo(load.cores!, 1e-9),
    );
    expect(rows.fold<int>(0, (sum, row) => sum + row.bytes!), load.memoryBytes);
    expect({for (final row in rows) row.key}, hasLength(rows.length));
  });

  test('more counted in the parts than in the machine is said unknown', () {
    final rows = _rows(
      _load([_group(LoadGroupKind.saqlume, cores: 13, gb: 31)]),
    );
    expect(rows.last.cores, isNull);
    expect(rows.last.bytes, isNull);
  });

  test(
    'before the second look the cores are unknown and the memory is not',
    () {
      final rows = _rows(_load([_group(LoadGroupKind.saqlume)], cores: null));
      expect(rows.first.cores, isNull);
      expect(rows.first.bytes, _gb);
    },
  );

  group('the quiet', () {
    final context = LoadContext(sessions: [_session('a'), _session('b')]);
    MachineLoad load(double a, {double b = 3}) => _load([
      _group(LoadGroupKind.session, session: 'a', cores: a, gb: 0.5),
      _group(LoadGroupKind.session, session: 'b', cores: b),
    ]);

    test('stand in one row at first sight', () {
      final rows = _rows(load(0), context: context);
      expect(rows.map((row) => row.kind), [
        LoadRowKind.session,
        LoadRowKind.quiet,
        LoadRowKind.outside,
      ]);
      expect(rows[1].parts.single.session?.id, 'a');
    });

    test('are joined after half a minute and left at once', () {
      final memory = LoadMemory();
      List<LoadRowKind> at(int seconds, double a) => [
        for (final row in _rows(
          load(a),
          context: context,
          memory: memory,
          now: _now.add(Duration(seconds: seconds)),
        ))
          row.kind,
      ];
      expect(at(0, 2), isNot(contains(LoadRowKind.quiet)));
      expect(at(5, 0), isNot(contains(LoadRowKind.quiet)));
      expect(at(20, 0), isNot(contains(LoadRowKind.quiet)));
      expect(at(35, 0), contains(LoadRowKind.quiet));
      expect(at(40, 2), isNot(contains(LoadRowKind.quiet)));
      expect(at(45, 0), isNot(contains(LoadRowKind.quiet)));
    });

    test('are taken as they are after nobody looked', () {
      final memory = LoadMemory();
      _rows(load(2), context: context, memory: memory);
      final rows = _rows(
        load(0),
        context: context,
        memory: memory,
        now: _now.add(const Duration(minutes: 5)),
      );
      expect(rows[1].kind, LoadRowKind.quiet);
    });

    test('are not those that hold much memory', () {
      final rows = _rows(
        _load([_group(LoadGroupKind.session, session: 'a', cores: 0, gb: 2)]),
        context: context,
      );
      expect(rows.first.kind, LoadRowKind.session);
    });
  });

  group('held under the pointer', () {
    final context = LoadContext(
      sessions: [_session('a'), _session('b'), _session('c')],
    );
    List<LoadRow> of(Map<String, double> cores) => _rows(
      _load([
        for (final MapEntry(key: id, value: cores) in cores.entries)
          _group(LoadGroupKind.session, session: id, cores: cores),
      ]),
      context: context,
    );
    String? id(LoadRow row) => row.session?.id;

    test('the rows keep their places and their numbers live', () {
      final rows = holdLoadRows(
        of({'a': 3, 'b': 2}),
        of({'a': 1, 'b': 4, 'c': 5}),
      );
      expect(rows.map(id), ['a', 'b', null]);
      expect(rows.map((row) => row.cores).take(2), [1, 4]);
    });

    test('one that is gone stays without numbers', () {
      final rows = holdLoadRows(of({'a': 3, 'b': 2}), of({'b': 2}));
      expect(rows.first.gone, isTrue);
      expect(rows.first.cores, isNull);
      expect(rows.first.bytes, isNull);
    });

    test('a quiet one that wakes keeps its place, its sum with it', () {
      List<LoadRow> with_(double a) => _rows(
        _load([
          _group(LoadGroupKind.session, session: 'a', cores: a, gb: 0.5),
          _group(LoadGroupKind.session, session: 'b', cores: 0, gb: 0.5),
        ]),
        context: context,
      );
      final rows = holdLoadRows(with_(0), with_(4));
      expect(rows.first.kind, LoadRowKind.quiet);
      expect(rows.first.cores, 4);
      expect(rows.first.parts, hasLength(2));
    });
  });
}
