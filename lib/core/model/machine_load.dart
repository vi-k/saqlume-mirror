import 'package:flutter/foundation.dart' show listEquals;

import '../ipc/protocol_codec.dart';

/// What the keys of the load block's rows and cards begin with, so that no
/// other block takes them for its own.
const loadRowPrefix = 'load:';

/// What a group of processes in [MachineLoad] is.
enum LoadGroupKind {
  /// A session's agent and what of it is no part of its own.
  session('session'),

  /// A run of a queue, by its token.
  run('run'),

  /// A session's heavy run past the queue.
  sessionRun('session_run'),

  /// Another program of a session.
  program('program'),

  /// The command of a routine's run.
  routine('routine'),
  device('device'),

  /// What all the simulators share.
  simulatorService('simulator_service'),

  /// A build daemon no session holds.
  buildDaemon('build_daemon'),

  /// A program a closed session left.
  left('left'),

  /// A process the window started, with its tree.
  windowChild('window_child'),
  saqlume('saqlume'),

  /// What the sessions of one agent share.
  agents('agents');

  const LoadGroupKind(this.wire);

  final String wire;

  static LoadGroupKind? of(Object? wire) =>
      values.where((kind) => kind.wire == wire).firstOrNull;
}

/// A process as the helper names it: a pid alone names whoever holds it now.
typedef LoadProcess = ({int pid, DateTime startedAt});

/// The one name a process goes by in the window.
String processIdentity(LoadProcess process) =>
    'process-${process.pid}-${process.startedAt.microsecondsSinceEpoch}';

/// One group of processes of [MachineLoad], or a part of a session's. Which
/// fields it has goes by its [kind].
final class MachineLoadGroup {
  const MachineLoadGroup({
    required this.kind,
    required this.cores,
    required this.bytes,
    this.session,
    this.sessionName,
    this.token,
    this.runKey,
    this.name,
    this.project,
    this.run,
    this.title,
    this.platform,
    this.device,
    this.tty,
    this.processes = const [],
  });

  final LoadGroupKind kind;
  final double cores;
  final int bytes;

  /// The session's row in the snapshot's agents, by its id; of
  /// [LoadGroupKind.left], the session that is gone.
  final String? session;
  final String? sessionName;

  /// The run's token on its desk.
  final String? token;

  /// A run past the queue, as the desk names it.
  final String? runKey;
  final String? name;
  final String? project;

  /// A routine's run, and the title of its routine.
  final String? run;

  /// Of a device too: the name it goes by, when the helper knows one.
  final String? title;

  /// `ios_simulator` or `android_emulator`.
  final String? platform;

  /// As a lease names it ([DeviceLease.device]): the UDID or the AVD. Null for
  /// one the helper could not tell.
  final String? device;
  final String? tty;

  /// What a stop of the group is about; empty where nothing stops it so.
  final List<LoadProcess> processes;

  bool get isSimulator => platform == 'ios_simulator';

  /// The same for the same group from one look to the next, and no two groups
  /// of a look share it.
  String get key => [
    kind.wire,
    ...switch (kind) {
      LoadGroupKind.session => [session],
      LoadGroupKind.run => [token],
      LoadGroupKind.sessionRun => [runKey],
      LoadGroupKind.program || LoadGroupKind.left => [session, name],
      LoadGroupKind.routine => [project, run],
      LoadGroupKind.device => [platform, device],
      LoadGroupKind.buildDaemon || LoadGroupKind.agents => [name],
      LoadGroupKind.windowChild => [
        for (final process in processes)
          '${process.pid}-${process.startedAt.millisecondsSinceEpoch}',
      ],
      LoadGroupKind.simulatorService || LoadGroupKind.saqlume => const [],
    },
  ].join('\u0000');

  /// The group, or nothing for a kind this build does not know and for one it
  /// cannot read.
  static MachineLoadGroup? tryFromJson(Object? json) {
    try {
      final map = objectMap(json);
      final kind = LoadGroupKind.of(map['kind']);
      if (kind == null) return null;
      return MachineLoadGroup(
        kind: kind,
        cores: requiredDouble(map, 'cores'),
        bytes: requiredByteCount(map, 'bytes'),
        session: optionalString(map, 'session'),
        sessionName: optionalString(map, 'session_name'),
        token: optionalString(map, 'token'),
        runKey: optionalString(map, 'key'),
        name: optionalString(map, 'name'),
        project: optionalString(map, 'project'),
        run: optionalString(map, 'run'),
        title: optionalString(map, 'title'),
        platform: optionalString(map, 'platform'),
        device: optionalString(map, 'device'),
        tty: optionalString(map, 'tty'),
        processes: List.unmodifiable([
          for (final item in switch (map['processes']) {
            final List<Object?> list => list,
            _ => const <Object?>[],
          })
            _process(objectMap(item)),
        ]),
      );
    } on FormatException {
      return null;
    }
  }

  static LoadProcess _process(Map<String, Object?> json) => (
    pid: requiredInt(json, 'pid'),
    startedAt: requiredDateTime(json, 'started_at'),
  );

  @override
  bool operator ==(Object other) =>
      other is MachineLoadGroup &&
      other.kind == kind &&
      other.cores == cores &&
      other.bytes == bytes &&
      other.session == session &&
      other.sessionName == sessionName &&
      other.token == token &&
      other.runKey == runKey &&
      other.name == name &&
      other.project == project &&
      other.run == run &&
      other.title == title &&
      other.platform == platform &&
      other.device == device &&
      other.tty == tty &&
      listEquals(other.processes, processes);

  @override
  int get hashCode => Object.hash(kind, cores, bytes, key, title, sessionName);
}

/// What loads this machine, as the helper's snapshot counts it (task 606):
/// how much of it is taken, and by which of saqlume's sessions, devices and
/// services. No process is in two groups. What is outside saqlume is the rest.
final class MachineLoad {
  const MachineLoad({
    required this.cpus,
    this.cores,
    this.ownCores,
    required this.memoryBytes,
    required this.memoryTotalBytes,
    required this.ownMemoryBytes,
    this.groups = const [],
  });

  final int cpus;

  /// The busy cores of the whole machine, and saqlume's part of them. Null
  /// till the helper has looked twice.
  final double? cores;
  final double? ownCores;
  final int memoryBytes;
  final int memoryTotalBytes;
  final int ownMemoryBytes;
  final List<MachineLoadGroup> groups;

  /// What is taken outside saqlume; null when not counted yet, and when the
  /// parts came to more than the whole: the machine and its processes are not
  /// measured at one moment.
  double? get outsideCores => switch ((cores, ownCores)) {
    (final cores?, final own?) when own <= cores => cores - own,
    _ => null,
  };

  /// The same of the memory: compressed pages count whole in a program and
  /// not in the machine.
  int? get outsideBytes =>
      ownMemoryBytes <= memoryBytes ? memoryBytes - ownMemoryBytes : null;

  /// The load, or nothing for none and for one this build cannot read. A
  /// group it cannot read is left out, and its share still shows in
  /// [ownCores].
  static MachineLoad? tryFromJson(Object? json) {
    if (json == null) return null;
    try {
      final map = objectMap(json);
      final cpus = requiredInt(map, 'cpus');
      if (cpus < 1) return null;
      return MachineLoad(
        cpus: cpus,
        cores: _cores(map['cores']),
        ownCores: _cores(map['own_cores']),
        memoryBytes: requiredByteCount(map, 'memory_bytes'),
        memoryTotalBytes: requiredByteCount(map, 'memory_total_bytes'),
        ownMemoryBytes: requiredByteCount(map, 'own_memory_bytes'),
        groups: List.unmodifiable([
          for (final item in switch (map['groups']) {
            final List<Object?> list => list,
            _ => const <Object?>[],
          })
            ?MachineLoadGroup.tryFromJson(item),
        ]),
      );
    } on FormatException {
      return null;
    }
  }

  static double? _cores(Object? json) => switch (json) {
    final num cores when cores.isFinite && cores >= 0 => cores.toDouble(),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is MachineLoad &&
      other.cpus == cpus &&
      other.cores == cores &&
      other.ownCores == ownCores &&
      other.memoryBytes == memoryBytes &&
      other.memoryTotalBytes == memoryTotalBytes &&
      other.ownMemoryBytes == ownMemoryBytes &&
      listEquals(other.groups, groups);

  @override
  int get hashCode => Object.hash(
    cpus,
    cores,
    ownCores,
    memoryBytes,
    ownMemoryBytes,
    Object.hashAll(groups),
  );
}

/// How the owner's «shut down» of each simulator and emulator goes, by the
/// name a lease has for it: true once it failed, false while it goes on.
Map<String, bool> deviceShutdownsFromJson(Object? json) => Map.unmodifiable({
  for (final item in switch (json) {
    final List<Object?> list => list,
    _ => const <Object?>[],
  })
    if (item case {'device': final String device, 'failed': final bool failed})
      device: failed,
});
