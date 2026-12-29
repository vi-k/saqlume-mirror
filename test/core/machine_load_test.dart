import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/machine_load.dart';

void main() {
  Map<String, Object?> wire({Object? cores = 12.4, List<Object?>? groups}) => {
    'cpus': 14,
    'cores': cores,
    'own_cores': cores == null ? null : 10.0,
    'memory_bytes': 30,
    'memory_total_bytes': 36,
    'own_memory_bytes': 20,
    'groups': groups ?? const <Object?>[],
  };

  test('the load is read with its groups', () {
    final load = MachineLoad.tryFromJson(
      wire(
        groups: [
          {
            'kind': 'program',
            'session': 'a',
            'name': 'dart',
            'cores': 1,
            'bytes': 5,
            'processes': [
              {'pid': 7, 'started_at': '2026-12-29T10:00:00Z'},
            ],
          },
          {'kind': 'something_new', 'cores': 1, 'bytes': 5},
          {'kind': 'device', 'cores': 'much', 'bytes': 5},
        ],
      ),
    )!;
    expect(load.outsideCores, closeTo(2.4, 1e-9));
    expect(load.outsideBytes, 10);
    expect(load.groups.single.kind, LoadGroupKind.program);
    expect(load.groups.single.processes.single.pid, 7);
  });

  test('the first look has no cores', () {
    final load = MachineLoad.tryFromJson(wire(cores: null))!;
    expect(load.cores, isNull);
    expect(load.outsideCores, isNull);
  });

  test('what cannot be read is no load', () {
    expect(MachineLoad.tryFromJson(null), isNull);
    expect(MachineLoad.tryFromJson({'cpus': 14}), isNull);
    expect(MachineLoad.tryFromJson({...wire(), 'cpus': 0}), isNull);
  });

  test('a shutdown is going on or has failed', () {
    expect(
      deviceShutdownsFromJson([
        {'device': 'A', 'failed': false},
        {'device': 'B', 'failed': true},
        {'device': 'C'},
      ]),
      {'A': false, 'B': true},
    );
    expect(deviceShutdownsFromJson(null), isEmpty);
  });
}
