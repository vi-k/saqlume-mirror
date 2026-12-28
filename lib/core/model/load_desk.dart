import 'package:flutter/foundation.dart' show listEquals;

import '../ipc/protocol_codec.dart';
import 'load_pause.dart';

/// The load desk as the helper's snapshot shows it (task 148, R16): who holds
/// the places of heavy runs, who waits for one, which places runs outside the
/// desk hold, and whether the owner holds the queue.
///
/// Read softly, as the phone leases are: a record this build cannot read is
/// left out and the rest of the desk stands; a desk without [held] or
/// [places] is no desk at all, since a window that cannot tell a held queue
/// must not offer to hold it. See `docs/architecture.md`, «Стол нагрузки».
final class LoadDesk {
  const LoadDesk({
    required this.held,
    required this.places,
    this.share,
    this.files = true,
    this.holders = const [],
    this.waiting = const [],
    this.outside = const [],
    this.standing = const [],
    this.cpus,
    this.orders,
    this.busy,
  });

  /// Whether the owner holds the queue: no new run gets a place.
  final bool held;

  /// How many runs may hold a place at once; more than nought.
  final int places;

  /// What the wrapper gives the command of each place; one share for all the
  /// places. Null when the helper sent none this build can read.
  final LoadShare? share;

  /// Whether the desk sees the file queue's folder. Without it places are
  /// handed out without files, and runs of the file queue are not counted.
  final bool files;

  /// The runs given a place, by place.
  final List<LoadHolder> holders;

  /// The queue, in the order it is served.
  final List<LoadWaiter> waiting;

  /// The places held outside the desk, by place, and after them the
  /// sessions' heavy runs past the queue, the heaviest first (task 150).
  final List<LoadOutsideRow> outside;

  /// The runs that stand without a place, in the order they came (task 152).
  final List<LoadStanding> standing;

  /// The cores of this Mac, for «of 14 cores»; null from a helper that
  /// measures none (task 150).
  final int? cpus;

  /// How many times the owner's order changed the queue since the helper
  /// started (`set_load_order`, task 526): the answer to an order says the
  /// count too, and a desk with a lesser one is from before it. Null from an
  /// older helper, which takes none.
  final int? orders;

  /// Why a free place is not given to the runs that wait: the computer is
  /// busy with something else (task 570). Null when it is given, and from an
  /// older helper.
  final LoadBusy? busy;

  /// How many runs go beyond the usual number.
  int get extra => holders.where((run) => run.extra).length;

  /// How many sessions' runs go past the queue.
  int get bypassing => outside.whereType<LoadSessionRun>().length;

  /// The places taken, by the desk's runs and by runs outside it.
  int get taken =>
      holders.length + outside.where((row) => row.place != null).length;

  /// The places nobody holds.
  int get free => taken >= places ? 0 : places - taken;

  /// Whether there is anything to see at the desk: a run that holds, stands,
  /// waits or goes past the queue, the owner's hold, or places given without
  /// files. The runs block of an idle one stands nowhere (task 547).
  bool get inUse =>
      held ||
      !files ||
      holders.isNotEmpty ||
      standing.isNotEmpty ||
      waiting.isNotEmpty ||
      outside.isNotEmpty;

  /// The desk, or nothing for none and for one this build cannot read.
  static LoadDesk? tryFromJson(Object? json) {
    if (json is! Map) return null;
    try {
      final map = objectMap(json);
      final held = map['held'];
      final places = map['places'];
      if (held is! bool || places is! int || places < 1) return null;
      return LoadDesk(
        held: held,
        places: places,
        share: LoadShare.tryFromJson(map['share']),
        files: map['files'] != false,
        holders: List.unmodifiable([
          for (final item in _list(map, 'holders'))
            ?LoadHolder.tryFromJson(item),
        ]),
        waiting: List.unmodifiable([
          for (final item in _list(map, 'waiting'))
            ?LoadWaiter.tryFromJson(item),
        ]),
        outside: List.unmodifiable([
          for (final item in _list(map, 'outside'))
            ?LoadOutsideRow.tryFromJson(item),
        ]),
        standing: List.unmodifiable([
          for (final item in _list(map, 'standing'))
            ?LoadStanding.tryFromJson(item),
        ]),
        cpus: switch (map['cpus']) {
          final int cpus when cpus > 0 => cpus,
          _ => null,
        },
        orders: switch (map['orders']) {
          final int orders => orders,
          _ => null,
        },
        busy: LoadBusy.tryFromJson(map['busy']),
      );
    } on FormatException {
      return null;
    }
  }

  static List<Object?> _list(Map<String, Object?> json, String key) =>
      switch (json[key]) {
        final List<Object?> list => list,
        _ => const [],
      };

  /// The same desk, held or let go as the owner pressed it.
  LoadDesk withHeld(bool held) => held == this.held ? this : _with(held: held);

  /// The waiting, in the order the helper serves them.
  List<LoadWaiter> get queue =>
      [...waiting]..sort((a, b) => a.position.compareTo(b.position));

  /// The waiter the run of [token] changes places with as the owner moves it
  /// one up or down (task 526): the next one of its group, for nobody passes
  /// from one into another (`LoadBook.order`). Null at the group's edge, for
  /// a run that does not wait and from a helper that takes no order.
  LoadWaiter? neighbour(String token, {required bool up}) {
    if (orders == null) return null;
    final group = [...queue];
    final mine = group.where((waiter) => waiter.token == token).firstOrNull;
    if (mine == null) return null;
    group.removeWhere((waiter) => !waiter.sharesGroupWith(mine));
    final at = group.indexOf(mine) + (up ? -1 : 1);
    return at < 0 || at >= group.length ? null : group[at];
  }

  /// The same desk with the waiting in the order of [tokens], as the helper
  /// would put them (`LoadBook.order`): those named deal their places among
  /// themselves, each group its own, and nobody else moves.
  LoadDesk ordered(List<String> tokens) {
    final byToken = {for (final waiter in waiting) waiter.token: waiter};
    final moving = [for (final token in tokens) ?byToken[token]];
    final places = <String, int>{};
    for (final first in moving) {
      if (places.containsKey(first.token)) continue;
      final group = moving.where(first.sharesGroupWith).toList();
      final free = [for (final waiter in group) waiter.position]..sort();
      for (final (at, waiter) in group.indexed) {
        places[waiter.token] = free[at];
      }
    }
    if (waiting.every((w) => (places[w.token] ?? w.position) == w.position)) {
      return this;
    }
    return _with(
      waiting: List.unmodifiable([
        for (final waiter in waiting)
          waiter.at(places[waiter.token] ?? waiter.position),
      ]),
    );
  }

  /// The same desk with the runs of [tokens] stopping, as the owner asked:
  /// those that hold a place and those that stand.
  LoadDesk stopping(Set<String> tokens) =>
      holders.any((h) => !h.stopping && tokens.contains(h.token)) ||
          standing.any((s) => !s.stopping && tokens.contains(s.token))
      ? _withRuns(
          (holder) =>
              tokens.contains(holder.token) ? holder.asStopping() : holder,
          (run) => tokens.contains(run.token) ? run.asStopping() : run,
        )
      : this;

  /// The same desk with the owner's [presses] on it: by token, whether the
  /// run was paused or let go on (task 152). A holder paused gives its place
  /// up; a run let go on waits for a place, whatever kept it.
  LoadDesk pausing(Map<String, bool> presses) => presses.isEmpty
      ? this
      : _withRuns(
          (holder) =>
              presses[holder.token] == true ? holder.asPausing() : holder,
          (run) => switch (presses[run.token]) {
            true => run.asPaused(),
            false => run.asGoingOn(),
            null => run,
          },
        );

  LoadDesk _withRuns(
    LoadHolder Function(LoadHolder holder) holderOf,
    LoadStanding Function(LoadStanding run) standingOf,
  ) => _with(
    holders: List.unmodifiable(holders.map(holderOf)),
    standing: List.unmodifiable(standing.map(standingOf)),
  );

  /// One held says no other reason why a free place is not given.
  LoadDesk _with({
    bool? held,
    List<LoadHolder>? holders,
    List<LoadWaiter>? waiting,
    List<LoadStanding>? standing,
  }) => LoadDesk(
    held: held ?? this.held,
    places: places,
    share: share,
    files: files,
    holders: holders ?? this.holders,
    waiting: waiting ?? this.waiting,
    outside: outside,
    standing: standing ?? this.standing,
    cpus: cpus,
    orders: orders,
    busy: held == true ? null : busy,
  );

  @override
  bool operator ==(Object other) =>
      other is LoadDesk &&
      other.cpus == cpus &&
      other.orders == orders &&
      other.busy == busy &&
      other.held == held &&
      other.places == places &&
      other.share == share &&
      other.files == files &&
      listEquals(other.holders, holders) &&
      listEquals(other.waiting, waiting) &&
      listEquals(other.outside, outside) &&
      listEquals(other.standing, standing);

  @override
  int get hashCode => Object.hash(
    held,
    places,
    share,
    files,
    Object.hashAll(holders),
    Object.hashAll(waiting),
    Object.hashAll(outside),
    Object.hashAll(standing),
    cpus,
    orders,
    busy,
  );
}

/// The share of the machine one place gives its run: cores, and memory in
/// MiB (`memory_mb`).
final class LoadShare {
  const LoadShare({required this.cpus, required this.memoryMb});

  final int cpus;
  final int memoryMb;

  static LoadShare? tryFromJson(Object? json) {
    if (json is! Map) return null;
    try {
      final map = objectMap(json);
      return LoadShare(
        cpus: requiredInt(map, 'cpus'),
        memoryMb: requiredInt(map, 'memory_mb'),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LoadShare && other.cpus == cpus && other.memoryMb == memoryMb;

  @override
  int get hashCode => Object.hash(cpus, memoryMb);
}

/// The key a run's row goes by in the block, waiting or holding: the token
/// stays the run's when it is given a place (`LoadBook.settle`).
String loadRunKey(String token) => 'run:$token';

/// The key the owner's press on the hold, and its refusal, go by in the
/// window; a stop's go by its run's token.
const loadDeskHoldKey = 'hold';

/// A row of the runs block: a run of the desk, holding or waiting, or a row
/// outside the queue. Sealed, so that the block's row and its card are chosen
/// by kind with no default.
sealed class LoadDeskRow {
  const LoadDeskRow();

  /// The key the row goes by in the block, unique among its rows.
  String get key;
}

/// What a run of the desk says of itself, waiting, holding or standing.
sealed class LoadRun extends LoadDeskRow {
  const LoadRun();

  /// What `stop_load_run` takes.
  String get token;

  /// The session's row id in the snapshot's agents, if the helper knew it.
  String? get session;

  /// The session's name as the helper's snapshot shows it.
  String? get sessionName;

  /// The folder the run was started in.
  String get cwd;

  /// What the run calls itself; the command itself without a `--label`.
  String get label;
  List<String> get command;

  /// When the run first stood in the queue.
  DateTime get since;

  /// A run of the idle class (task 152): it is given a place only when no
  /// other run waits, and gives its place up to one that does.
  bool get idle;

  /// The periodic task whose run it is, if it is one.
  LoadRunRoutine? get routine;

  /// In a project's queue on Linux: the command of a session that is not the
  /// owner's, which the helper does not name (task 544).
  bool get foreign => false;

  @override
  String get key => loadRunKey(token);
}

/// The periodic task a run of the desk is of (task 152).
final class LoadRunRoutine {
  const LoadRunRoutine({
    required this.project,
    required this.key,
    required this.title,
    this.run,
    this.away = false,
  });

  /// None for a field this build cannot read.
  static LoadRunRoutine? tryFromJson(Object? json) => switch (json) {
    {'key': final String key, 'title': final String title}
        when key.isNotEmpty =>
      LoadRunRoutine(
        project: json['project'] as String? ?? '',
        key: key,
        title: title,
        run: json['run'] as String?,
        away: json['away'] == true,
      ),
    _ => null,
  };

  final String project;

  /// Its routine's key (task 426).
  final String key;
  final String title;

  /// The run's id, `models-19`; `152-19` for a run begun before task 426.
  final String? run;

  /// A run for while the owner is away, which stops as he comes back; a
  /// periodic run of another kind that asked for the idle class does not.
  final bool away;

  @override
  bool operator ==(Object other) =>
      other is LoadRunRoutine &&
      other.project == project &&
      other.key == key &&
      other.title == title &&
      other.run == run &&
      other.away == away;

  @override
  int get hashCode => Object.hash(project, key, title, run, away);
}

/// Whether the wire's `class` is the idle one; a class this build does not
/// know is the default.
bool _idle(Map<String, Object?> json) => json['class'] == 'idle';

/// What keeps a free place from the runs that wait (task 570).
sealed class LoadBusy {
  const LoadBusy();

  /// Null for none and for a reason this build does not know.
  static LoadBusy? tryFromJson(Object? json) => switch (json) {
    {'memory': true} => const LoadBusyMemory(),
    {'cores': final int cores, 'of': final int of} => LoadBusyCores(cores, of),
    _ => null,
  };
}

/// Others than the runs take [cores] of the [of] this computer has.
final class LoadBusyCores extends LoadBusy {
  const LoadBusyCores(this.cores, this.of);

  final int cores;
  final int of;

  @override
  bool operator ==(Object other) =>
      other is LoadBusyCores && other.cores == cores && other.of == of;

  @override
  int get hashCode => Object.hash(cores, of);
}

/// The memory is short.
final class LoadBusyMemory extends LoadBusy {
  const LoadBusyMemory();

  @override
  bool operator ==(Object other) => other is LoadBusyMemory;

  @override
  int get hashCode => (LoadBusyMemory).hashCode;
}

/// A run given a place.
final class LoadHolder extends LoadRun {
  const LoadHolder({
    required this.token,
    required this.place,
    this.session,
    this.sessionName,
    required this.cwd,
    required this.label,
    required this.command,
    required this.since,
    this.heldSince,
    this.stopping = false,
    this.cores,
    this.idle = false,
    this.routine,
    this.stoppingBy,
    this.pausable = false,
    this.pausing = false,
    this.share,
    this.extra = false,
    this.foreign = false,
  });

  @override
  final String token;

  /// From 1; past the desk's places when there were more of them as it began.
  final int place;

  /// What its wrapper gave its command: not the desk's share once the number
  /// of places changed (task 558). Null when the wrapper did not say.
  final LoadShare? share;

  /// It was given its place beyond the usual number: the computer was free
  /// (task 570).
  final bool extra;
  @override
  final bool foreign;
  @override
  final bool idle;
  @override
  final LoadRunRoutine? routine;

  /// Why it was told to stop: `owner`, or `yield` for a run of the idle
  /// class giving its place up, `owner_back`, `on_battery`, `hot`.
  final String? stoppingBy;

  /// The owner may pause it (task 152).
  final bool pausable;

  /// Its processes stand, and its place is on its way to the next run.
  final bool pausing;

  /// It gives its place up to a run that cannot wait.
  bool get yielding => stopping && stoppingBy == 'yield';
  @override
  final String? session;
  @override
  final String? sessionName;
  @override
  final String cwd;
  @override
  final String label;
  @override
  final List<String> command;
  @override
  final DateTime since;

  /// When the run said it locked the place's file; null while it takes it.
  final DateTime? heldSince;

  /// Whether the owner asked it to stop.
  final bool stopping;

  /// Cores the run's whole tree used on average over the last 30 s, the runs
  /// nested in it included; null with no measure (task 150).
  final double? cores;

  /// Throws [FormatException] for a holder that cannot be read.
  factory LoadHolder.fromJson(Map<String, Object?> json) => LoadHolder(
    token: requiredString(json, 'token'),
    place: requiredInt(json, 'place'),
    session: optionalString(json, 'session'),
    sessionName: optionalString(json, 'session_name'),
    cwd: requiredString(json, 'cwd'),
    label: requiredString(json, 'label'),
    command: _command(json),
    since: requiredDateTime(json, 'since'),
    heldSince: json['held_since'] == null
        ? null
        : requiredDateTime(json, 'held_since'),
    stopping: json['stopping'] == true,
    cores: switch (json['cores']) {
      final num cores when cores >= 0 => cores.toDouble(),
      _ => null,
    },
    idle: _idle(json),
    routine: LoadRunRoutine.tryFromJson(json['routine']),
    stoppingBy: optionalString(json, 'stopping_by'),
    pausable: json['pausable'] == true,
    pausing: json['pausing'] == true,
    share: LoadShare.tryFromJson(json['share']),
    extra: json['extra'] == true,
    foreign: json['foreign'] == true,
  );

  static LoadHolder? tryFromJson(Object? json) {
    try {
      return LoadHolder.fromJson(objectMap(json));
    } on FormatException {
      return null;
    }
  }

  LoadHolder asStopping() =>
      stopping ? this : _as(stopping: true, stoppingBy: stoppingBy ?? 'owner');

  LoadHolder asPausing() => pausing ? this : _as(pausing: true);

  LoadHolder _as({bool? stopping, String? stoppingBy, bool? pausing}) =>
      LoadHolder(
        token: token,
        place: place,
        session: session,
        sessionName: sessionName,
        cwd: cwd,
        label: label,
        command: command,
        since: since,
        heldSince: heldSince,
        stopping: stopping ?? this.stopping,
        cores: cores,
        idle: idle,
        routine: routine,
        stoppingBy: stoppingBy ?? this.stoppingBy,
        pausable: pausable,
        pausing: pausing ?? this.pausing,
        share: share,
        extra: extra,
        foreign: foreign,
      );

  @override
  bool operator ==(Object other) =>
      other is LoadHolder &&
      other.share == share &&
      other.extra == extra &&
      other.foreign == foreign &&
      other.token == token &&
      other.place == place &&
      other.session == session &&
      other.sessionName == sessionName &&
      other.cwd == cwd &&
      other.label == label &&
      listEquals(other.command, command) &&
      other.since == since &&
      other.heldSince == heldSince &&
      other.stopping == stopping &&
      other.cores == cores &&
      other.idle == idle &&
      other.routine == routine &&
      other.stoppingBy == stoppingBy &&
      other.pausable == pausable &&
      other.pausing == pausing;

  @override
  int get hashCode => Object.hash(
    token,
    place,
    session,
    sessionName,
    cwd,
    label,
    Object.hashAll(command),
    since,
    heldSince,
    stopping,
    cores,
    idle,
    routine,
    stoppingBy,
    pausable,
    pausing,
    extra,
    foreign,
  );
}

/// A run in the queue.
final class LoadWaiter extends LoadRun {
  const LoadWaiter({
    required this.token,
    required this.position,
    this.session,
    this.sessionName,
    required this.cwd,
    required this.label,
    required this.command,
    required this.since,
    this.idle = false,
    this.routine,
    this.passedBy = false,
    this.foreign = false,
  });

  @override
  final String token;

  /// From 1.
  final int position;

  /// It may not go now though a place be free: those that may stand ahead of
  /// it (task 526).
  final bool passedBy;
  @override
  final bool foreign;
  @override
  final bool idle;
  @override
  final LoadRunRoutine? routine;
  @override
  final String? session;
  @override
  final String? sessionName;
  @override
  final String cwd;
  @override
  final String label;
  @override
  final List<String> command;
  @override
  final DateTime since;

  /// Throws [FormatException] for a waiter that cannot be read.
  factory LoadWaiter.fromJson(Map<String, Object?> json) => LoadWaiter(
    token: requiredString(json, 'token'),
    position: requiredInt(json, 'position'),
    session: optionalString(json, 'session'),
    sessionName: optionalString(json, 'session_name'),
    cwd: requiredString(json, 'cwd'),
    label: requiredString(json, 'label'),
    command: _command(json),
    since: requiredDateTime(json, 'since'),
    idle: _idle(json),
    routine: LoadRunRoutine.tryFromJson(json['routine']),
    passedBy: json['passed_by'] == true,
    foreign: json['foreign'] == true,
  );

  /// Whether the owner may change the places of this run and [other].
  bool sharesGroupWith(LoadWaiter other) =>
      other.idle == idle && other.passedBy == passedBy;

  /// The same waiter at [position].
  LoadWaiter at(int position) => LoadWaiter(
    token: token,
    position: position,
    session: session,
    sessionName: sessionName,
    cwd: cwd,
    label: label,
    command: command,
    since: since,
    idle: idle,
    routine: routine,
    passedBy: passedBy,
    foreign: foreign,
  );

  static LoadWaiter? tryFromJson(Object? json) {
    try {
      return LoadWaiter.fromJson(objectMap(json));
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LoadWaiter &&
      other.token == token &&
      other.position == position &&
      other.session == session &&
      other.sessionName == sessionName &&
      other.cwd == cwd &&
      other.label == label &&
      listEquals(other.command, command) &&
      other.since == since &&
      other.idle == idle &&
      other.routine == routine &&
      other.passedBy == passedBy &&
      other.foreign == foreign;

  @override
  int get hashCode => Object.hash(
    token,
    position,
    session,
    sessionName,
    cwd,
    label,
    Object.hashAll(command),
    since,
    idle,
    routine,
    passedBy,
    foreign,
  );
}

/// A run that stands without a place (task 152): its processes are stopped,
/// their memory kept.
final class LoadStanding extends LoadRun {
  const LoadStanding({
    required this.token,
    this.session,
    this.sessionName,
    required this.cwd,
    required this.label,
    required this.command,
    required this.since,
    required this.stoodAt,
    this.by = const [],
    this.position,
    this.stopping = false,
    this.memoryMb,
    this.idle = false,
    this.routine,
  });

  /// Throws [FormatException] for a run that cannot be read.
  factory LoadStanding.fromJson(Map<String, Object?> json) => LoadStanding(
    token: requiredString(json, 'token'),
    session: optionalString(json, 'session'),
    sessionName: optionalString(json, 'session_name'),
    cwd: requiredString(json, 'cwd'),
    label: requiredString(json, 'label'),
    command: _command(json),
    since: requiredDateTime(json, 'since'),
    stoodAt: requiredDateTime(json, 'stood_at'),
    by: LoadPauseBy.listFromWire(json['by']),
    position: switch (json['position']) {
      final int position => position,
      _ => null,
    },
    stopping: json['stopping'] == true,
    memoryMb: switch (json['memory_mb']) {
      final int memory when memory > 0 => memory,
      _ => null,
    },
    idle: _idle(json),
    routine: LoadRunRoutine.tryFromJson(json['routine']),
  );

  static LoadStanding? tryFromJson(Object? json) {
    try {
      return LoadStanding.fromJson(objectMap(json));
    } on FormatException {
      return null;
    }
  }

  @override
  final String token;
  @override
  final String? session;
  @override
  final String? sessionName;
  @override
  final String cwd;
  @override
  final String label;
  @override
  final List<String> command;
  @override
  final DateTime since;

  /// When its processes stopped.
  final DateTime stoodAt;

  /// Why it stands, the reason most plain to the owner first; empty when it
  /// waits only for a place.
  final List<LoadPauseBy> by;

  /// Its number in the queue, from 1, when only a place keeps it.
  final int? position;

  /// Told to stop: its processes go on to end.
  final bool stopping;

  /// What its processes keep in memory, in MiB, as they stopped.
  final int? memoryMb;
  @override
  final bool idle;
  @override
  final LoadRunRoutine? routine;

  LoadStanding asStopping() => stopping ? this : _as(by: by, stopping: true);

  LoadStanding asPaused() => by.isNotEmpty
      ? this
      : _as(by: const [LoadPauseBy.owner], stopping: stopping);

  LoadStanding asGoingOn() =>
      by.isEmpty ? this : _as(by: const [], stopping: stopping);

  LoadStanding _as({required List<LoadPauseBy> by, required bool stopping}) =>
      LoadStanding(
        token: token,
        session: session,
        sessionName: sessionName,
        cwd: cwd,
        label: label,
        command: command,
        since: since,
        stoodAt: stoodAt,
        by: by,
        position: position,
        stopping: stopping,
        memoryMb: memoryMb,
        idle: idle,
        routine: routine,
      );

  @override
  bool operator ==(Object other) =>
      other is LoadStanding &&
      other.token == token &&
      other.session == session &&
      other.sessionName == sessionName &&
      other.cwd == cwd &&
      other.label == label &&
      listEquals(other.command, command) &&
      other.since == since &&
      other.stoodAt == stoodAt &&
      listEquals(other.by, by) &&
      other.position == position &&
      other.stopping == stopping &&
      other.memoryMb == memoryMb &&
      other.idle == idle &&
      other.routine == routine;

  @override
  int get hashCode => Object.hash(
    token,
    session,
    sessionName,
    cwd,
    label,
    Object.hashAll(command),
    since,
    stoodAt,
    Object.hashAll(by),
    position,
    stopping,
    memoryMb,
    idle,
    routine,
  );
}

List<String> _command(Map<String, Object?> json) => List.unmodifiable([
  for (final word in switch (json['command']) {
    final List<Object?> list => list,
    _ => throw invalidProtocolMessage(),
  })
    word is String ? word : throw invalidProtocolMessage(),
]);

/// A row of the block's part outside the queue: a place a run of the file
/// queue holds, or a session's heavy run that holds none (task 150). Sealed,
/// so that the row, its key and its card are chosen by kind with no default,
/// and a new kind does not build without its own.
sealed class LoadOutsideRow extends LoadDeskRow {
  const LoadOutsideRow();

  /// The place it holds, if it holds one.
  int? get place;

  /// The row, or nothing for one this build cannot read: a record with a
  /// `kind` it does not know, which a newer helper sends, is left out.
  static LoadOutsideRow? tryFromJson(Object? json) {
    try {
      final map = objectMap(json);
      return switch (map['kind']) {
        null => LoadTakenPlace(
          place: requiredInt(map, 'place'),
          label: optionalString(map, 'label'),
        ),
        'session_run' => LoadSessionRun.fromJson(map),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }
}

/// A place whose file a run the desk does not count has locked: a holder of
/// the file queue — the owner's terminal, an old copy, another project.
final class LoadTakenPlace extends LoadOutsideRow {
  const LoadTakenPlace({required this.place, this.label});

  @override
  final int place;

  /// The first line of the place's file, which its holder writes.
  final String? label;

  @override
  String get key => 'outside:$place';

  @override
  bool operator ==(Object other) =>
      other is LoadTakenPlace && other.place == place && other.label == label;

  @override
  int get hashCode => Object.hash(place, label);
}

/// Why a session's heavy run went past the queue: the wrapper was not used,
/// a sandbox kept it off the helper's socket, or it went at once on its own
/// (the helper did not answer it). A reason a newer helper adds reads as the
/// last, the wrapper's other one.
enum LoadRunWhy {
  noWrapper,
  sandbox,
  notQueued;

  static LoadRunWhy fromWire(String value) => switch (value) {
    'no_wrapper' => noWrapper,
    'sandbox' => sandbox,
    _ => notQueued,
  };
}

/// A heavy run of one of the owner's sessions that holds no place (task 150):
/// the helper saw its tree use more than a place's share for two minutes.
/// It holds no place of the file queue, so it takes none of the desk's.
final class LoadSessionRun extends LoadOutsideRow {
  const LoadSessionRun({
    required this.runKey,
    this.session,
    this.sessionName,
    required this.cwd,
    required this.command,
    required this.since,
    required this.noticedAt,
    required this.cores,
    required this.why,
    this.told = false,
  });

  /// Throws [FormatException] for a run that cannot be read.
  factory LoadSessionRun.fromJson(Map<String, Object?> json) => LoadSessionRun(
    runKey: requiredString(json, 'key'),
    session: optionalString(json, 'session'),
    sessionName: optionalString(json, 'session_name'),
    cwd: requiredString(json, 'cwd'),
    command: _command(json),
    since: requiredDateTime(json, 'since'),
    noticedAt: requiredDateTime(json, 'noticed_at'),
    cores: requiredDouble(json, 'cores'),
    why: LoadRunWhy.fromWire(requiredString(json, 'why')),
    told: json['told'] == true,
  );

  /// The helper's key of the run: its root's pid and start.
  final String runKey;

  /// The session's row id in the snapshot's agents.
  final String? session;

  /// The session's name as the helper's snapshot shows it.
  final String? sessionName;

  /// The folder the run's root works in.
  final String cwd;

  /// What the agent typed, in words.
  final List<String> command;

  /// When the run's root started.
  final DateTime since;

  /// When the helper noticed it.
  final DateTime noticedAt;

  /// Cores used on average over the last 30 s.
  final double cores;
  final LoadRunWhy why;

  /// Whether the session was left a note about it.
  final bool told;

  @override
  int? get place => null;

  @override
  String get key => 'session_run:$runKey';

  @override
  bool operator ==(Object other) =>
      other is LoadSessionRun &&
      other.runKey == runKey &&
      other.session == session &&
      other.sessionName == sessionName &&
      other.cwd == cwd &&
      listEquals(other.command, command) &&
      other.since == since &&
      other.noticedAt == noticedAt &&
      other.cores == cores &&
      other.why == why &&
      other.told == told;

  @override
  int get hashCode => Object.hash(
    runKey,
    session,
    sessionName,
    cwd,
    Object.hashAll(command),
    since,
    noticedAt,
    cores,
    why,
    told,
  );
}
