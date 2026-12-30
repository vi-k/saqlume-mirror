import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../agents/desk/command_line.dart';
import '../agents/desk/run_book.dart' show RunSpawner, spawnRun;

/// What a command of an outside queue came to.
sealed class OutsideSaid {
  const OutsideSaid();
}

/// It ended by itself.
final class OutsideEnded extends OutsideSaid {
  const OutsideEnded({required this.code, this.output = '', this.trouble});

  final int code;
  final String output;

  /// The last line it wrote to stderr, for the owner to read.
  final String? trouble;
}

/// It did not answer in time and is being stopped.
final class OutsideLate extends OutsideSaid {
  const OutsideLate();
}

/// It printed more than an answer may be and is being stopped.
final class OutsideTooLong extends OutsideSaid {
  const OutsideTooLong();
}

final class OutsideNotStarted extends OutsideSaid {
  const OutsideNotStarted(this.reason);

  final String reason;
}

/// One asking of an outside queue's command: [OutsideCommand], or a double.
abstract interface class OutsideAsking {
  /// What it came to; told the moment that is known.
  Future<OutsideSaid> get said;

  /// Nothing of it runs any more: until then another is not started.
  Future<void> get gone;

  /// Ends whatever of it runs: asks, waits [within], and ends it.
  Future<void> stop({Duration? within});
}

/// One asking of an outside queue's command (task 604).
///
/// The line may be of several commands, and a signal to the shell alone would
/// leave its children running, so it goes in a process group of its own and the
/// group gets the signals. On macOS `set -m` makes the group; dash without a
/// terminal does not, so on Linux `setsid` does. The first line of stderr is
/// the group's number, written by the group's first process before it becomes
/// the command: nothing of the command's can come before it.
final class OutsideCommand implements OutsideAsking {
  OutsideCommand.start(
    String line, {
    required FutureOr<Map<String, String>> environment,
    required String folder,
    RunSpawner spawn = spawnRun,
    bool? linux,
    this.patience = answersIn,
    this.mercy = const Duration(seconds: 2),
    this.drain = const Duration(seconds: 1),
  }) {
    final (program, arguments) = linux ?? Platform.isLinux
        ? ('setsid', ['/bin/sh', '-c', _first, 'saqlume', line])
        : ('/bin/sh', ['-c', _grouped, 'saqlume', line]);
    unawaited(
      _go(() async {
        final around = await environment;
        if (_unwanted) return null;
        return spawn(
          program,
          arguments,
          workingDirectory: folder,
          environment: around,
        );
      }),
    );
  }

  static const _first = r'echo $$ >&2; exec /bin/sh -c "$1" </dev/null';

  /// What the shell says of itself goes nowhere, the command alone has the
  /// pipe: `[1]+  Done(1) …` would come after the command's own last line, and
  /// `child setpgid (…): Operation not permitted`, which bash says once in some
  /// two hundred starts on a busy Mac, before the group's number, which was
  /// then not known, and the command outlived its stop (task 629).
  static const _grouped =
      "exec 3>&2 2>/dev/null; set -m; /bin/sh -c '$_first' "
      r'saqlume "$1" 2>&3 3>&- & exec 3>&-; wait $!';

  static const answersIn = Duration(seconds: 20);
  static const maximumOutput = 256 * 1024;
  static const maximumTrouble = 200;

  /// How long it may take to answer.
  final Duration patience;

  /// Between asking it to end and ending it.
  final Duration mercy;

  /// How long its pipes are read after it ended: a child it left may hold them.
  final Duration drain;

  final _said = Completer<OutsideSaid>();
  final _gone = Completer<void>();

  @override
  Future<OutsideSaid> get said => _said.future;

  @override
  Future<void> get gone => _gone.future;

  /// Whether the group's number is in, or will never be.
  final _numbered = Completer<void>();

  Process? _process;
  int? _group;
  bool _ended = false;

  /// Stopped before there was anything to stop.
  bool _unwanted = false;

  final _output = BytesBuilder(copy: false);
  final _heard = _LastLine();

  Future<void> _go(Future<Process?> Function() start) async {
    final Process? process;
    try {
      process = _process = await start();
    } on Object catch (error) {
      _tell(
        OutsideNotStarted(
          visibleText(error is ProcessException ? error.message : '$error'),
        ),
      );
      _numbered.complete();
      _gone.complete();
      return;
    }
    if (process == null) {
      _tell(const OutsideLate());
      _numbered.complete();
      _gone.complete();
      return;
    }
    // Nothing to read: a command that asks must hear the end of it.
    unawaited(process.stdin.close().onError((_, _) {}));
    final deadline = Timer(patience, () {
      _tell(const OutsideLate());
      unawaited(stop());
    });
    final out = Completer<void>();
    final err = Completer<void>();
    final subscriptions = [
      process.stdout.listen(
        _print,
        onDone: out.complete,
        onError: (Object _) {},
      ),
      process.stderr.listen(
        _grumble,
        onDone: err.complete,
        onError: (Object _) {},
      ),
    ];
    unawaited(err.future.then((_) => _number(null)));
    final code = await process.exitCode;
    _ended = true;
    deadline.cancel();
    await Future.any([
      Future.wait([out.future, err.future]),
      Future<void>.delayed(drain),
    ]);
    _tell(
      OutsideEnded(
        // Ended by a signal: Linux has no shell in between to say it so.
        code: code < 0 ? 128 - code : code,
        output: utf8.decode(_output.takeBytes(), allowMalformed: true),
        trouble: _heard.last,
      ),
    );
    // What it left behind goes too.
    await stop();
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    _gone.complete();
  }

  void _tell(OutsideSaid said) {
    if (!_said.isCompleted) _said.complete(said);
  }

  void _print(List<int> bytes) {
    if (_said.isCompleted) return;
    if (_output.length + bytes.length > maximumOutput) {
      _tell(const OutsideTooLong());
      unawaited(stop());
      return;
    }
    _output.add(bytes);
  }

  void _grumble(List<int> bytes) {
    final first = _heard.add(bytes);
    if (first != null) _number(int.tryParse(first.trim()));
  }

  void _number(int? group) {
    if (_numbered.isCompleted) return;
    _group = group;
    _numbered.complete();
  }

  /// The number is waited for first: a signal to the shell alone would end it
  /// and leave the group, whose number then nobody hears.
  @override
  Future<void> stop({Duration? within}) async {
    _unwanted = true;
    final until = DateTime.now().add(within ?? mercy);
    await _numbered.future.timeout(within ?? mercy, onTimeout: () {});
    if (!_signal(ProcessSignal.sigterm)) return;
    while (DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      if (!_lives) return;
    }
    _signal(ProcessSignal.sigkill);
  }

  /// Signal 0 is not among Dart's, and SIGCONT to a group that runs is nothing.
  bool get _lives => _signal(ProcessSignal.sigcont);

  /// False when nobody is there to get it.
  bool _signal(ProcessSignal signal) {
    final group = _group;
    if (group != null && group > 1) return Process.killPid(-group, signal);
    return !_ended && (_process?.kill(signal) ?? false);
  }
}

/// The first line of a stream, once, and its last that is not blank: of what
/// lies between nothing is kept.
final class _LastLine {
  static const _most = 4096;

  final _line = <int>[];
  bool _firstPassed = false;
  String? _last;

  String? get last {
    final said = _text(_line) ?? _last;
    if (said == null) return null;
    final runes = said.runes;
    return visibleText(
      runes.length > OutsideCommand.maximumTrouble
          ? '${String.fromCharCodes(runes.take(OutsideCommand.maximumTrouble))}…'
          : said,
    );
  }

  /// The first line, when [bytes] end it.
  String? add(List<int> bytes) {
    String? first;
    for (final byte in bytes) {
      if (byte != 0x0A) {
        if (_line.length < _most) _line.add(byte);
        continue;
      }
      if (_firstPassed) {
        _last = _text(_line) ?? _last;
      } else {
        _firstPassed = true;
        first = utf8.decode(_line, allowMalformed: true);
      }
      _line.clear();
    }
    return first;
  }

  String? _text(List<int> line) {
    if (!_firstPassed) return null;
    final text = utf8.decode(line, allowMalformed: true).trim();
    return text.isEmpty ? null : text;
  }
}
