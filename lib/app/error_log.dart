import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:team_logger/team_logger_io.dart';

import '../core/ipc/helper_client.dart';
import '../core/native/native_control.dart';
import '../core/platform/places.dart';
import 'action_log.dart';

/// Where the journal lives: the user's own logs folder, where a person and
/// Console look for an app's.
String errorLogPath(String home) => Places.forHome(home).windowLog;

/// Where the helper keeps its own journal, `saqlume.log` and the older
/// `saqlume.log.1` to `.4`: one JSON object a line, written by its
/// `DiagnosticsLogger`. On Linux the folder the installed helper's service
/// names, answering or not, which this window's `XDG_STATE_HOME` may not
/// name (task 456).
String helperLogPath(String home) =>
    NativeControl.linux?.helperFolders?.logs ?? Places.forHome(home).helperLogs;

/// Where macOS puts the report of a program of the user's that crashed;
/// null on Linux, which keeps none in files.
String? crashReportPath(String home) => Places.forHome(home).crashReports;

/// The facts every file of the journal starts with: which build wrote it and
/// on what. Nothing of the user's: not their name, not their folders.
Map<String, Object?> errorLogMeta({
  required String? version,
  required DateTime? builtAt,
}) => {
  'app': 'Saqlume',
  'version': ?version,
  if (builtAt != null) 'built': builtAt.toUtc().toIso8601String(),
  'os': Platform.operatingSystemVersion,
  'dart': Platform.version,
  'release': kReleaseMode,
};

/// The app's journal of what went wrong, kept on the user's disk for them to
/// send with an issue: Flutter's and Dart's errors with their stacks, and the
/// few moments that place them — the start and the helper coming and going.
///
/// It holds nothing the user said or was shown: no prompts, no answers, no
/// terminal's output. Their home folder reads `~` in every line, so the file
/// carries neither their name nor their folders' places under it.
///
/// A session of the app is a file of its own; a week of them is kept, at most
/// 10 MB each and 50 MB in all, the oldest going first.
final class ErrorLog {
  ErrorLog._(
    this._storage,
    this.log,
    this._home,
    this._helperLogs,
    this._actionLogs,
    this._crashReports,
    this._clock,
  );

  /// A journal in [directory], made at once; the writing is the storage's,
  /// in the background. A journal that cannot be written is not an error of
  /// the app's: what fails to reach the disk is dropped quietly.
  ///
  /// [helperLogs], [actionLogs] and [crashReports] are the folders [saveTo]
  /// adds to the file the user sends: the helper's journal, that of the
  /// owner's actions and macOS's reports of saqlume's programs that crashed.
  /// None is read before then, and the helper's is asked for only then.
  factory ErrorLog.open({
    required String directory,
    required String home,
    Map<String, Object?> meta = const {},
    String Function()? helperLogs,
    String? actionLogs,
    String? crashReports,
    DateTime Function() clock = DateTime.now,
  }) {
    final storage = FileLogStorage(
      directory: directory,
      meta: meta,
      maxSessionSize: 10 * _megabyte,
      maxTotalSize: 50 * _megabyte,
      // The data as JSON rather than as text: a line read by a tool, not
      // only by a person.
      dataFormat: FileLogDataFormat.json,
      onError: (_, _) {},
      onDropped: (_) {},
    );
    final log = Logger('saqlume')
      ..level = LogLevels.info
      ..publisher = storage
      ..transformer = privateTo(home)
      // A line the transformer could not make private is not published, and
      // its error must not come back here as an error of the app's.
      ..onError = (_, _) {};
    return ErrorLog._(
      storage,
      log,
      home,
      helperLogs,
      actionLogs,
      crashReports,
      clock,
    );
  }

  static const _megabyte = 1024 * 1024;

  /// The longest message a line keeps; the rest is cut. An error that
  /// quotes a whole file must not fill the journal with it.
  static const longest = 4000;

  /// The channel the host asks over to save the journal where the user
  /// chose, from «Help → Save Log…», and tells its own errors on.
  static const channel = MethodChannel('saqlume/log');

  final FileLogStorage _storage;
  final String _home;
  final String Function()? _helperLogs;
  final String? _actionLogs;
  final String? _crashReports;
  final DateTime Function() _clock;

  /// How far back [saveTo] takes the crash reports: the week the journal
  /// keeps.
  static const crashReportsSince = Duration(days: 7);

  /// The most crash reports [saveTo] takes, the newest, and the longest one
  /// it takes whole; a longer one is cut.
  static const mostCrashReports = 10;
  static const longestCrashReport = 512 * 1024;

  /// What writes the lines; the app's own moments go through it too.
  final Logger log;

  /// Every error Flutter and Dart would otherwise only print, into the
  /// journal, after which each goes where it went before: Flutter's to its
  /// own presentation, the red screen of a debug build among it, an
  /// uncaught one to the handler there was, or the engine's.
  void catchErrors() {
    final flutter = FlutterError.onError;
    FlutterError.onError = (details) {
      recordFlutterError(details);
      flutter?.call(details);
    };
    final dispatcher = PlatformDispatcher.instance;
    final uncaught = dispatcher.onError;
    dispatcher.onError = (error, stack) {
      log.e('uncaught', error: error, stackTrace: stack);
      return uncaught?.call(error, stack) ?? false;
    };
  }

  /// Flutter's [details] as one line: what was thrown, the library that
  /// caught it, what it was doing and the stack. The diagnostics Flutter
  /// prints under it are left out: they describe widgets and render objects
  /// with their properties, and a property can be the text on screen.
  void recordFlutterError(FlutterErrorDetails details) {
    log.e(
      details.exceptionAsString(),
      data: {
        'library': ?details.library,
        if (details.context case final context?)
          'context': context.toDescription(),
        if (details.silent) 'silent': true,
      },
      stackTrace: details.stack,
    );
  }

  /// The helper's connection as it changes, from [states]: when it came, of
  /// which release, and when it went.
  StreamSubscription<HelperConnectionState> followHelper(
    Stream<HelperConnectionState> states, {
    required String? Function() version,
  }) => states.distinct().listen((state) {
    switch (state) {
      case HelperConnectionState.connected:
        log.i('helper connected', data: {'version': version()});
      case HelperConnectionState.reconnecting:
        log.w('helper lost, reconnecting');
      case HelperConnectionState.incompatible:
        log.e('helper incompatible', data: {'version': version()});
    }
  });

  /// What happened to the program of the html tabs' pages on Linux (task
  /// 410), from [notes]: kinds of events alone, no page's text or address.
  StreamSubscription<String> followPages(Stream<String> notes) =>
      notes.listen((note) => log.w('html pages', data: {'event': note}));

  /// An error of the Mac's side of the window as it hands it over
  /// (`HostErrors`, task 511): [line] has its message, `at`, `category` and
  /// what else it names, all words. The moment is said in the line, for the
  /// host keeps an error until the journal is there to take it.
  bool _recordHostError(Object? line) {
    if (line is! Map || line['message'] is! String) return false;
    _host.e(
      line['message'] as String,
      data: {
        for (final MapEntry(:key, :value) in line.entries)
          if (key != 'message') '$key': value,
      },
    );
    return true;
  }

  late final Logger _host = log.createChild(name: 'host');

  /// Answers the host's «save the journal to this path»: everything written
  /// so far, every kept session in one gzipped JSON Lines file. And takes the
  /// host's own errors, answering true for one written.
  void serve() {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'hostError') return _recordHostError(call.arguments);
      if (call.method != 'saveLog') {
        throw MissingPluginException('saqlume/log has no ${call.method}');
      }
      final arguments = call.arguments;
      final path = arguments is Map ? arguments['path'] : null;
      if (path is! String || path.isEmpty) {
        throw PlatformException(code: 'badArguments', message: 'no path');
      }
      await saveTo(File(path));
      return null;
    });
  }

  /// Everything published so far and every kept session, then the
  /// helper's journal, that of the owner's actions and the week's crash
  /// reports, gzipped into [target] as JSON Lines. A target that exists is
  /// written over.
  ///
  /// The helper's lines come as [helperLine] leaves them, with `"source":
  /// "helper"`, the actions as [actionLine] does, `"source": "actions"` and
  /// none of the owner's words; a crash report is one line, `"source":
  /// "crash"`, its file's name and its text, the home folder as `~`. A folder
  /// that is not there or cannot be read adds nothing: the window's own
  /// journal is worth sending all the same.
  Future<void> saveTo(File target) async {
    // A storage whose writing failed says so here; the sessions on disk are
    // worth sending all the same.
    await _storage.flush().onError((_, _) {});
    if (_actionLogs != null) {
      // A disk that hangs does not hold the file back.
      await actionLog.flush().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
    }
    await target.parent.create(recursive: true);
    final sink = target.openWrite();
    try {
      await sink.addStream(_everything().transform(gzip.encoder));
    } finally {
      await sink.close();
    }
  }

  Stream<List<int>> _everything() async* {
    for (final session in await _storage.sessions.list()) {
      var endsWithNewline = true;
      await for (final block in session.read()) {
        if (block.isEmpty) continue;
        yield block;
        endsWithNewline = block.last == 0x0A;
      }
      if (!endsWithNewline) yield const [0x0A];
    }
    if (_helperLogs?.call() case final folder?) {
      yield* _linesOf(_helperFiles(folder), helperLine);
    }
    if (_actionLogs case final folder?) {
      yield* _linesOf(ActionLogFiles(folder).oldestFirst(), actionLine);
    }
    if (_crashReports case final folder?) {
      final homeless = homelessIn(_home);
      for (final file in _crashFiles(folder)) {
        final String text;
        try {
          text = await file.readAsString();
        } on FileSystemException {
          continue;
        } on FormatException {
          continue;
        }
        final kept = text.length <= longestCrashReport
            ? text
            : '${text.substring(0, longestCrashReport)}…';
        final line = {
          'source': 'crash',
          'name': file.uri.pathSegments.last,
          'text': homeless(kept),
        };
        yield utf8.encode('${jsonEncode(line)}\n');
      }
    }
  }

  /// The helper's journal, oldest first: `saqlume.log.4` to `.1`, then
  /// `saqlume.log`.
  static List<File> _helperFiles(String folder) => [
    for (var index = 4; index >= 1; index--) File('$folder/saqlume.log.$index'),
    File('$folder/saqlume.log'),
  ].where((file) => file.existsSync()).toList();

  /// What [clean] leaves of each line of [files], one after another. A file
  /// that cannot be read adds nothing.
  static Stream<List<int>> _linesOf(
    List<File> files,
    Map<String, Object?>? Function(String line) clean,
  ) async* {
    for (final file in files) {
      final List<String> lines;
      try {
        // A line cut through a character by the end of the app is one line
        // lost, not the file.
        lines = await file.readAsLines(
          encoding: const Utf8Codec(allowMalformed: true),
        );
      } on FileSystemException {
        continue;
      }
      for (final line in lines) {
        if (clean(line) case final kept?) {
          yield utf8.encode('${jsonEncode(kept)}\n');
        }
      }
    }
  }

  /// The reports of saqlume's programs — the app, its helper, its hook —
  /// from [crashReportsSince], newest first, at most [mostCrashReports].
  List<File> _crashFiles(String folder) {
    final directory = Directory(folder);
    final List<FileSystemEntity> entries;
    try {
      entries = directory.listSync(followLinks: false);
    } on FileSystemException {
      return const [];
    }
    final since = _clock().subtract(crashReportsSince);
    final found = <(File, DateTime)>[];
    for (final entry in entries) {
      if (entry is! File) continue;
      if (!_ours.hasMatch(entry.uri.pathSegments.last)) continue;
      final DateTime modified;
      try {
        modified = entry.lastModifiedSync();
      } on FileSystemException {
        continue;
      }
      if (modified.isBefore(since)) continue;
      found.add((entry, modified));
    }
    found.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (file, _) in found.take(mostCrashReports)) file];
  }

  /// A report's name is its program's, a date and `.ips`, or `.crash` from
  /// macOS before 12.
  static final _ours = RegExp(
    r'^(saqlume|SaqlumeHelper|saqlume-hook)-.*\.(ips|crash)$',
  );

  /// Writes what is queued and lets the files go: a test's end.
  @visibleForTesting
  Future<void> close() => _storage.close();
}

/// The keys of the helper's journal whose words may leave the Mac: names
/// of events, parts and outcomes the helper chose, never the user's. Every
/// other key keeps a number or a yes or no only: a word under a key not
/// here could be a folder's name or a session's.
const helperWordKeys = {
  'timestamp',
  'level',
  'event',
  'component',
  'stage',
  'operation',
  'status',
  'code',
  'reason',
  'vendor',
};

/// A line of the helper's journal as it goes into the file the user sends,
/// with `"source": "helper"`, or nothing for a line that is not an event:
/// numbers and yes or no under any key, words only under [helperWordKeys]
/// and only short ones with no `/` and no control character, as the
/// helper's own export kept them.
Map<String, Object?>? helperLine(String line) {
  if (line.length > 16384) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(line);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, Object?>) return null;
  final clean = <String, Object?>{'source': 'helper'};
  for (final MapEntry(:key, :value) in decoded.entries) {
    switch (value) {
      case num() || bool() when key != 'source':
        clean[key] = value;
      case final String word
          when helperWordKeys.contains(key) &&
              word.isNotEmpty &&
              word.length <= 128 &&
              !word.contains('/') &&
              !_control.hasMatch(word):
        clean[key] = word;
    }
  }
  const needed = ['timestamp', 'level', 'event'];
  return needed.every(clean.containsKey) ? clean : null;
}

final _control = RegExp(r'[\x00-\x1f\x7f]');

/// [home] as `~` in a text, wherever it stands as a folder: `/Users/ann/a`
/// and `/Users/ann` read `~/a` and `~`, `/Users/anna` stays.
String Function(String text) homelessIn(String home) {
  if (home.isEmpty) return (text) => text;
  final place = RegExp('${RegExp.escape(home)}(?![\\w.-])');
  return (text) => text.replaceAll(place, '~');
}

/// Makes a line private before it is written: [home] reads `~` in its
/// message, its error, its stack and the words of its data, and a message or
/// an error longer than [ErrorLog.longest] is cut. The stack is kept whole:
/// it is what the line is for.
LogTransformer<Log> privateTo(String home) {
  final homeless = homelessIn(home);
  String private(String text) {
    final shown = homeless(text);
    return shown.length <= ErrorLog.longest
        ? shown
        : '${shown.substring(0, ErrorLog.longest)}…';
  }

  Object? privateData(Object? data) => switch (data) {
    final String text => private(text),
    final Map<Object?, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries) key: privateData(value),
    },
    final List<Object?> list => [for (final item in list) privateData(item)],
    _ => data,
  };

  return (entry) => entry.copyWith(
    message: private(entry.message),
    data: identical(entry.data, Log.noData)
        ? entry.data
        : privateData(entry.data),
    error: entry.error == null ? null : private('${entry.error}'),
    stackTrace: entry.stackTrace == null
        ? null
        : StackTrace.fromString(homeless('${entry.stackTrace}')),
  );
}
