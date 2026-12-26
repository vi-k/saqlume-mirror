import 'package:flutter/foundation.dart' show setEquals;

import '../app/formatting.dart';
import '../core/model/agent_session.dart';
import 'launch_login.dart';
import 'new_session_rules.dart';

/// A launch of the window's that the helper has not shown yet, as the
/// window tells it: what the block of agents stands in its place until the
/// helper's row of the job comes. See
/// `docs/records/2026-10-18-launching-row-design.md`.
///
/// A codex launch stands so too, in the terminal it started in, until the
/// helper's row of codex's window on [tty] comes: the helper takes a cycle
/// or more to see a process, and the owner had codex's window in front of
/// him and no row — his word of 2026-10-26, «сессия в ряду появляется
/// не скоро, хотя консоль уже передо мной».
final class LaunchingSession {
  const LaunchingSession({
    required this.id,
    required this.folder,
    required this.name,
    this.vendor = AgentVendor.claude,
    this.storage = '',
    this.job,
    this.tty,
    this.gone = const {},
    this.sectionId,
    this.shown = false,
    this.seen = false,
    this.startedAt,
  });

  /// `launch:<n>`, for the life of the console: never a helper's id.
  final String id;

  /// From the root, as the launch has it.
  final String folder;

  /// The name the dialog launched it with; null for a launch with none,
  /// which the row then names by its folder.
  final String? name;

  final AgentVendor vendor;

  /// `CLAUDE_SECURESTORAGE_CONFIG_DIR` of the launch; empty for the shared
  /// login.
  final String storage;

  /// The job `claude --bg` said, once the console has read it.
  final String? job;

  /// The terminal a codex launch runs on, once its shell has one: the
  /// helper's row of codex's window there takes its place, and the centre
  /// showing the terminal lights it.
  final String? tty;

  /// The rows of the codex windows that were on [tty] before it was this
  /// terminal's: none of them is the launch's (`ShellTerminal.gone`).
  final Set<String> gone;

  /// The section of the owner's it is going into and is not in yet.
  final String? sectionId;

  /// The centre shows its console.
  final bool shown;

  /// The helper has shown the row of its job: the session is that row from
  /// then on, and a snapshot that loses it a while brings no launch back.
  /// It still holds the row's section until the settings say it.
  final bool seen;

  final DateTime? startedAt;

  /// The row it stands as: its folder written as the helper writes one, its
  /// login by the word the helper would give it, and a state of its own.
  AgentSession asRow({required String home}) {
    final cwd = formatHomePath(folder, home: home);
    return AgentSession(
      id: id,
      vendor: vendor,
      state: AgentSessionState.launching,
      stateName: 'launching',
      cwdBasename:
          cwd.split('/').where((part) => part.isNotEmpty).lastOrNull ?? cwd,
      cwd: cwd,
      startedAt: startedAt,
      name: name,
      accountSlot: storage.isEmpty ? null : loginWord(storage),
      jobId: job,
      tty: tty,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LaunchingSession &&
      other.id == id &&
      other.folder == folder &&
      other.name == name &&
      other.vendor == vendor &&
      other.storage == storage &&
      other.job == job &&
      other.tty == tty &&
      setEquals(other.gone, gone) &&
      other.sectionId == sectionId &&
      other.shown == shown &&
      other.seen == seen &&
      other.startedAt == startedAt;

  @override
  int get hashCode => Object.hash(
    id,
    folder,
    name,
    vendor,
    storage,
    job,
    tty,
    Object.hashAllUnordered(gone),
    sectionId,
    shown,
    seen,
    startedAt,
  );
}

/// [rows], then a row for each of [launches] the helper shows no row of and
/// has never shown one of.
List<AgentSession> withLaunching(
  List<AgentSession> rows,
  List<LaunchingSession> launches, {
  required String home,
}) {
  if (launches.isEmpty) return rows;
  return [
    ...rows,
    for (final launch in launches)
      if (!launch.seen && _rowOf(rows, launch) == null)
        launch.asRow(home: home),
  ];
}

/// The sections rows stand in: [settings], and for each launch going into a
/// section of the owner's its row there — the launch's own, then the
/// helper's row of its job until the settings say where that one stands.
Map<String, String> launchingPlacements(
  Map<String, String> settings,
  List<AgentSession> rows,
  List<LaunchingSession> launches,
) {
  if (!launches.any((launch) => launch.sectionId != null)) return settings;
  final placements = {...settings};
  for (final launch in launches) {
    final section = launch.sectionId;
    if (section == null) continue;
    final row = _rowOf(rows, launch);
    if (row == null) {
      if (!launch.seen) placements[launch.id] = section;
    } else {
      placements.putIfAbsent(row, () => section);
    }
  }
  return placements;
}

/// The row of a launch the centre shows while it has no job: once it has
/// one, the centre holds the job, and its row is the one in front of the
/// owner by that.
String? shownLaunchRow(List<LaunchingSession> launches) {
  for (final launch in launches) {
    if (launch.shown && launch.job == null) return launch.id;
  }
  return null;
}

String? _rowOf(List<AgentSession> rows, LaunchingSession launch) =>
    switch ((launch.job, launch.tty)) {
      (final job?, _) => launchedRow(rows, job),
      (null, final tty?) when launch.vendor == AgentVendor.codex =>
        launchedCodexRow(rows, tty, gone: launch.gone),
      _ => null,
    };
