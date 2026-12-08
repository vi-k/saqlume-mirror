import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// An old version of Claude Code or of Codex's server that no process holds
/// and nothing runs, as the bundle's script says it: one the owner may
/// delete.
@immutable
class FreeVersion {
  const FreeVersion({
    required this.product,
    required this.version,
    required this.bytes,
  });

  /// `claude` or `codex-server`, the script's words.
  final String product;
  final String version;
  final int bytes;

  @override
  bool operator ==(Object other) =>
      other is FreeVersion &&
      other.product == product &&
      other.version == version &&
      other.bytes == bytes;

  @override
  int get hashCode => Object.hash(product, version, bytes);

  @override
  String toString() => '$product $version ($bytes B)';
}

/// The lines of `agent-versions.sh --summary`: `<product> <version> <KB>`
/// each. A line of another shape is not a version and is left out.
List<FreeVersion> parseFreeVersions(String summary) => [
  for (final line in summary.split('\n'))
    if (line.trim().split(RegExp(r'\s+')) case [
      final product,
      final version,
      final kilobytes,
    ])
      if (int.tryParse(kilobytes) case final kb?)
        FreeVersion(product: product, version: version, bytes: kb * 1024),
];

/// Runs a program to its end: `Process.run` in the window, a double in the
/// cases.
typedef RunProgram = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// The free old versions of Claude Code and Codex, kept fresh for the line
/// the Health tab shows over its blocks: the bundle's script
/// ([script]) is asked with `--summary` now, every [every] after, and every
/// [soonEvery] for [soonFor] after [lookSoon] — the owner deleting them in
/// the terminal [script] runs in should see the line go, not wait ten
/// minutes. The owner's word of 2026-11-09, «давай В».
class AgentVersions extends ChangeNotifier {
  AgentVersions({
    required this.script,
    RunProgram? run,
    this.every = const Duration(minutes: 10),
    this.soonEvery = const Duration(seconds: 15),
    this.soonFor = const Duration(minutes: 5),
  }) : _run = run ?? Process.run;

  /// The script in the bundle, also what «Tools → Claude and Codex
  /// Versions…» runs.
  final String script;
  final RunProgram _run;
  final Duration every;
  final Duration soonEvery;
  final Duration soonFor;

  List<FreeVersion> _free = const [];
  Timer? _timer;
  Timer? _soon;
  DateTime? _soonUntil;
  bool _asking = false;
  bool _disposed = false;

  /// What the script last said; nothing until it has, and nothing when it
  /// failed.
  List<FreeVersion> get free => _free;

  /// All of [free] together.
  int get bytes => _free.fold(0, (sum, version) => sum + version.bytes);

  /// Asks now and every [every] after.
  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => unawaited(refresh()));
    unawaited(refresh());
  }

  /// Asks every [soonEvery] for the next [soonFor]: the script has just
  /// been run where the owner can delete what it offers.
  void lookSoon() {
    _soonUntil = clock.now().add(soonFor);
    _soon?.cancel();
    _soon = Timer.periodic(soonEvery, (timer) {
      if (clock.now().isAfter(_soonUntil!)) {
        timer.cancel();
        return;
      }
      unawaited(refresh());
    });
  }

  /// One question to the script; one at a time.
  Future<void> refresh() async {
    if (_asking || _disposed) return;
    _asking = true;
    List<FreeVersion> found;
    try {
      final result = await _run('/bin/bash', [script, '--summary']);
      found = result.exitCode == 0
          ? parseFreeVersions('${result.stdout}')
          : const [];
    } on Object {
      found = const [];
    } finally {
      _asking = false;
    }
    if (_disposed || listEquals(found, _free)) return;
    _free = List.unmodifiable(found);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _soon?.cancel();
    super.dispose();
  }
}
