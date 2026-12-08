import 'dart:async';

import 'package:flutter_pty2/flutter_pty2.dart';

import 'console_launch.dart';

/// The two signals a console sends its viewer. Ctrl+Z is not one of them: it
/// is a key, and goes into the pty as one.
enum ConsoleSignal { hangUp, kill }

/// What a console needs of its pseudo-terminal. The real one is flutter_pty2's
/// ([spawnFlutterPty]); the cases bring their own, since `flutter test` loads
/// no native library.
abstract interface class ConsolePty {
  int get pid;

  /// Output decoded as UTF-8, malformed bytes replaced, split sequences kept.
  Stream<String> get text;

  void write(String text); // no-op once exited
  void resize(int columns, int rows); // no-op once exited

  /// To the viewer's process group; never sent once [hasExited].
  void signal(ConsoleSignal signal);

  bool get hasExited;
  Future<void> get exited;

  /// The process's exit code once [hasExited]; null while it runs, after a
  /// signal, or when the exit could not be read. Set before [exited]
  /// completes.
  int? get exitCode;

  /// The signal that ended it, once [hasExited]; null otherwise. Set before
  /// [exited] completes.
  int? get exitSignal;
}

typedef ConsolePtyFactory = Future<ConsolePty> Function(ConsoleSpawn spawn);

/// flutter_pty2: PtyEnvironment.replace, PosixSignalTarget.shellProcessGroup.
///
/// The environment is replaced whole: the app is often started from an
/// agent's shell, and what that shell carries would tell Claude Code it runs
/// inside another session.
Future<ConsolePty> spawnFlutterPty(ConsoleSpawn spawn) async {
  final session = await Pty.spawn(
    PtySpawnOptions(
      executable: spawn.executable,
      arguments: spawn.arguments,
      workingDirectory: spawn.workingDirectory,
      environment: PtyEnvironment.replace(spawn.environment),
      size: PtySize(columns: spawn.columns, rows: spawn.rows),
    ),
  );
  return consolePtyOf(session);
}

/// Why a spawn threw, for the journal: flutter_pty2's own failure with its
/// errno and native step, anything else by its type alone. An ArgumentError
/// carries the value it refused, and that may be a variable of the owner's
/// environment.
String spawnFailure(Object error) => switch (error) {
  PtyException(:final message, nativeError: final native?) =>
    '$message: ${native.kind.name}, errno ${native.code}, ${native.message}',
  PtyException(:final message) => message,
  _ => '${error.runtimeType}',
};

/// [session] as a console's pty. Apart from [spawnFlutterPty] so that the
/// cases can hand it a session of their own.
ConsolePty consolePtyOf(PtySession session) => _FlutterPty(session);

final class _FlutterPty implements ConsolePty {
  _FlutterPty(this._session) : pid = _session.pid {
    // Read once: flutter_pty2 throws for the pid of a closed session, and
    // the journal and the host still want it after.
    unawaited(
      _session.processExit.then<void>(
        _exit,
        onError: (Object _, StackTrace _) => _exit(null),
      ),
    );
    // The native session is freed only once all of the output is in.
    unawaited(
      _session.done.then<void>(
        (_) => _session.close(),
        onError: (Object _, StackTrace _) => _session.close(),
      ),
    );
  }

  final PtySession _session;

  @override
  final int pid;

  @override
  late final Stream<String> text = _session.utf8Output();

  final _exited = Completer<void>();
  var _hasExited = false;
  int? _exitCode;
  int? _exitSignal;

  void _exit(PtyExit? exit) {
    if (_hasExited) return;
    _hasExited = true;
    switch (exit) {
      case PtyExitCode(:final code):
        _exitCode = code;
      case PtySignalExit(:final signal):
        _exitSignal = signal;
      case null:
    }
    _exited.complete();
  }

  @override
  bool get hasExited => _hasExited;

  @override
  Future<void> get exited => _exited.future;

  @override
  int? get exitCode => _exitCode;

  @override
  int? get exitSignal => _exitSignal;

  @override
  void write(String text) {
    if (_hasExited) return;
    unawaited(_session.input.writeUtf8(text).catchError((Object _) {}));
  }

  @override
  void resize(int columns, int rows) {
    if (_hasExited) return;
    try {
      _session.resize(PtySize(columns: columns, rows: rows));
    } on PtyException {
      // Closed between the check and the call: nothing left to size.
    }
  }

  @override
  void signal(ConsoleSignal signal) {
    // A pid outlives nothing: once the viewer has exited, the number may be
    // another process's, and its group someone else's.
    if (_hasExited) return;
    try {
      _session.sendSignal(switch (signal) {
        ConsoleSignal.hangUp => PosixSignal.hup,
        ConsoleSignal.kill => PosixSignal.kill,
      }, target: PosixSignalTarget.shellProcessGroup);
    } on PtyException {
      // Gone already: nothing left to signal.
    }
  }
}
