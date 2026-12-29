import 'package:flutter/foundation.dart';

import '../../app/load_memory.dart';
import '../../console/terminal_row.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/device_lease.dart';
import '../../core/model/machine_load.dart';
import 'agents_block.dart' show panelLabel;

/// What a row of the load block stands for.
enum LoadRowKind {
  session,

  /// What of a session is no part of its own: the agent and the small rest.
  rest,

  /// A run of a queue, and a session's heavy run past it.
  run,
  bypass,
  program,

  /// A command the window runs for a session.
  command,
  device,

  /// What all the simulators share.
  simulatorService,
  routine,
  terminal,
  buildDaemon,

  /// What closed sessions left, and one program of it.
  leftovers,
  leftProgram,
  saqlume,

  /// Of saqlume: its window and helper, the consoles, and what the sessions
  /// of one agent share.
  app,
  console,
  agents,

  /// The sessions that take next to nothing, in one row.
  quiet,
  outside,
}

/// A row of the load block and what it unfolds into.
@immutable
final class LoadRow {
  const LoadRow({
    required this.key,
    required this.kind,
    this.cores,
    this.bytes,
    this.parts = const [],
    this.group,
    this.session,
    this.lease,
    this.terminal,
    this.gone = false,
  });

  final String key;
  final LoadRowKind kind;

  /// Null when it is not known.
  final double? cores;
  final int? bytes;
  final List<LoadRow> parts;

  /// The group the row is; null for a row that sums others.
  final MachineLoadGroup? group;

  /// The session the row is of.
  final AgentSession? session;

  /// Whose the device is; null for nobody's.
  final DeviceLease? lease;
  final TerminalRow? terminal;

  /// Kept under the pointer after what it stood for was gone.
  final bool gone;

  LoadRow _with({List<LoadRow>? parts, bool summed = false, bool? gone}) {
    final own = parts ?? this.parts;
    return LoadRow(
      key: key,
      kind: kind,
      cores: gone ?? this.gone
          ? null
          : summed
          ? _coresOf(own)
          : cores,
      bytes: gone ?? this.gone
          ? null
          : summed
          ? _bytesOf(own)
          : bytes,
      parts: own,
      group: group,
      session: session,
      lease: lease,
      terminal: terminal,
      gone: gone ?? this.gone,
    );
  }
}

/// What the rows are laid out of besides the load itself.
@immutable
final class LoadContext {
  const LoadContext({
    this.sessions = const [],
    this.leases = const {},
    this.terminals = const [],
    this.terminalTtys = const {},
    this.commands = const {},
  });

  final List<AgentSession> sessions;
  final Map<String, DeviceLease> leases;

  /// The window's terminals, and the terminal device each runs on, by id.
  final List<TerminalRow> terminals;
  final Map<String, String> terminalTtys;

  /// The session each command run in the window's name is of, by its pid.
  final Map<int, String> commands;
}

/// Whether so much is next to nothing on this machine: shares of it and not
/// numbers, since no two machines are alike.
bool _isLittle(MachineLoad load, double cores, int bytes) =>
    cores < load.cpus * 0.01 && bytes < load.memoryTotalBytes * 0.03;

/// The rows of [load], the busiest first in each part of the block: the
/// sessions, those of them that take next to nothing in one row, what is
/// nobody's or serves several, saqlume itself, and what is outside.
List<LoadRow> loadRows(
  MachineLoad load, {
  required LoadContext context,
  required LoadMemory memory,
  required DateTime now,
}) {
  final counted = load.cores != null;
  final byId = {for (final session in context.sessions) session.id: session};

  LoadRow row(
    MachineLoadGroup group,
    LoadRowKind kind, {
    AgentSession? session,
    DeviceLease? lease,
    TerminalRow? terminal,
  }) => LoadRow(
    key: '$loadRowPrefix${group.key}',
    kind: kind,
    cores: counted ? group.cores : null,
    bytes: group.bytes,
    group: group,
    session: session,
    lease: lease,
    terminal: terminal,
  );

  // A child stands under its parent in «Agents», and the helper counts it so.
  AgentSession? ownerOf(String? id) {
    final seen = <String>{};
    var session = byId[id];
    while (session != null && session.own == true && seen.add(session.id)) {
      final parent = byId[session.parentSessionId];
      if (parent == null || parent.own != true) return session;
      session = parent;
    }
    return null;
  }

  final parts = <String, List<LoadRow>>{};
  final rest = <String, MachineLoadGroup>{};
  final others = <LoadRow>[];
  final left = <LoadRow>[];
  final saqlume = <LoadRow>[];

  void place(String? session, LoadRow Function(AgentSession? session) build) {
    final row = build(byId[session]);
    if (session == null) {
      others.add(row);
    } else {
      parts.putIfAbsent(session, () => []).add(row);
    }
  }

  final terminals = {
    for (final terminal in context.terminals)
      ?context.terminalTtys[terminal.id]: terminal,
  };
  for (final group in load.groups) {
    switch (group.kind) {
      case LoadGroupKind.session:
        if (group.session case final id?) rest[id] = group;
      case LoadGroupKind.run:
        place(
          group.session,
          (session) => row(group, LoadRowKind.run, session: session),
        );
      case LoadGroupKind.sessionRun:
        place(
          group.session,
          (session) => row(group, LoadRowKind.bypass, session: session),
        );
      case LoadGroupKind.program:
        place(
          group.session,
          (session) => row(group, LoadRowKind.program, session: session),
        );
      case LoadGroupKind.device:
        final lease = context.leases[group.device];
        final holder = switch (lease?.holder) {
          SessionHolder(:final rowId?) => ownerOf(rowId),
          _ => null,
        };
        place(
          holder?.id,
          (session) =>
              row(group, LoadRowKind.device, session: session, lease: lease),
        );
      case LoadGroupKind.windowChild:
        final session = ownerOf(switch (group.processes.firstOrNull) {
          final process? => context.commands[process.pid],
          null => null,
        });
        final terminal = terminals[group.tty];
        if (session != null) {
          place(
            session.id,
            (session) => row(group, LoadRowKind.command, session: session),
          );
        } else if (terminal != null &&
            !_isLittle(load, group.cores, group.bytes)) {
          others.add(row(group, LoadRowKind.terminal, terminal: terminal));
        } else {
          saqlume.add(
            row(
              group,
              terminal == null ? LoadRowKind.console : LoadRowKind.terminal,
              terminal: terminal,
            ),
          );
        }
      case LoadGroupKind.routine:
        others.add(row(group, LoadRowKind.routine));
      case LoadGroupKind.simulatorService:
        others.add(row(group, LoadRowKind.simulatorService));
      case LoadGroupKind.buildDaemon:
        others.add(row(group, LoadRowKind.buildDaemon));
      case LoadGroupKind.left:
        left.add(row(group, LoadRowKind.leftProgram));
      case LoadGroupKind.saqlume:
        saqlume.add(row(group, LoadRowKind.app));
      case LoadGroupKind.agents:
        saqlume.add(row(group, LoadRowKind.agents));
    }
  }

  // [key] is no group's own: the row of saqlume has a part of that kind.
  LoadRow gathered(
    String key,
    LoadRowKind kind,
    List<LoadRow> parts, {
    AgentSession? session,
    LoadRow? last,
    MachineLoadGroup? group,
  }) {
    final sorted = [...parts]..sort(_heavier);
    final all = [...sorted, ?last];
    return LoadRow(
      key: '$loadRowPrefix$key',
      kind: kind,
      cores: _coresOf(all),
      bytes: _bytesOf(all),
      // A session that is its agent alone unfolds into nothing new.
      parts: sorted.isEmpty ? const [] : List.unmodifiable(all),
      group: group,
      session: session,
    );
  }

  final sessions = [
    for (final id in {...rest.keys, ...parts.keys})
      gathered(
        'session\u0000$id',
        LoadRowKind.session,
        parts[id] ?? const [],
        session: byId[id],
        group: rest[id],
        last: switch (rest[id]) {
          final group? => LoadRow(
            key: '${loadRowPrefix}rest\u0000$id',
            kind: LoadRowKind.rest,
            cores: counted ? group.cores : null,
            bytes: group.bytes,
            group: group,
            session: byId[id],
          ),
          null => null,
        },
      ),
  ]..sort(_heavier);
  final quiet = memory.settled({
    for (final row in sessions)
      row.key: _isLittle(load, row.cores ?? 0, row.bytes ?? 0),
  }, now);
  others.sort(_heavier);
  return List.unmodifiable([
    for (final row in sessions)
      if (!quiet.contains(row.key)) row,
    if (quiet.isNotEmpty)
      gathered('all\u0000quiet', LoadRowKind.quiet, [
        for (final row in sessions)
          if (quiet.contains(row.key)) row,
      ]),
    ...others,
    if (left.isNotEmpty) gathered('all\u0000left', LoadRowKind.leftovers, left),
    if (saqlume.isNotEmpty)
      gathered('all\u0000saqlume', LoadRowKind.saqlume, saqlume),
    LoadRow(
      key: '${loadRowPrefix}outside',
      kind: LoadRowKind.outside,
      cores: load.outsideCores,
      bytes: load.outsideBytes,
    ),
  ]);
}

/// [held], the rows as they stood when the pointer came, with the numbers
/// [fresh] has for them: what is gone stays in its place without numbers, and
/// what came waits till the list is let go.
List<LoadRow> holdLoadRows(List<LoadRow> held, List<LoadRow> fresh) {
  final now = <String, LoadRow>{};
  void gather(List<LoadRow> rows) {
    for (final row in rows) {
      now[row.key] = row;
      gather(row.parts);
    }
  }

  gather(fresh);
  LoadRow hold(LoadRow row) {
    final parts = [for (final part in row.parts) hold(part)];
    return switch (now[row.key]) {
      final live? => live._with(
        // A session that was its agent alone and has parts now: they come
        // with the rest.
        parts: List.unmodifiable(parts),
        summed: _sumsOthers(row.kind),
      ),
      // A row that sums others has nothing left to sum, and its parts say so
      // each: a session it held may be busy now.
      null when _sumsOthers(row.kind) && parts.any((part) => !part.gone) =>
        row._with(parts: List.unmodifiable(parts), summed: true),
      null => row._with(parts: List.unmodifiable(parts), gone: true),
    };
  }

  return List.unmodifiable([for (final row in held) hold(row)]);
}

bool _sumsOthers(LoadRowKind kind) =>
    kind == LoadRowKind.quiet || kind == LoadRowKind.leftovers;

double? _coresOf(List<LoadRow> rows) {
  final known = [for (final row in rows) ?row.cores];
  return known.isEmpty ? null : known.fold<double>(0, (sum, one) => sum + one);
}

int? _bytesOf(List<LoadRow> rows) {
  final known = [for (final row in rows) ?row.bytes];
  return known.isEmpty ? null : known.fold<int>(0, (sum, one) => sum + one);
}

/// By the cores and the memory as the rows say them, to a tenth, so that a
/// tremble moves nothing, and then by what never ties.
int _heavier(LoadRow a, LoadRow b) {
  int tenths(LoadRow row) => ((row.cores ?? 0) * 10).round();
  final byCores = tenths(b).compareTo(tenths(a));
  if (byCores != 0) return byCores;
  int eighths(LoadRow row) => (row.bytes ?? 0) >> 27;
  final byBytes = eighths(b).compareTo(eighths(a));
  if (byBytes != 0) return byBytes;
  final byName = _nameOf(a).compareTo(_nameOf(b));
  return byName != 0 ? byName : a.key.compareTo(b.key);
}

String _nameOf(LoadRow row) => switch (row) {
  LoadRow(kind: LoadRowKind.session, :final session?) => panelLabel(session),
  LoadRow(:final group) => group?.title ?? group?.name ?? '',
};
