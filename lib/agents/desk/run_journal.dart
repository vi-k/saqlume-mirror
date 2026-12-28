import 'dart:convert';
import 'dart:io';

import '../../core/model/window_values.dart';

import 'owner_only.dart';

/// Where a command an agent asked the window to run stands.
///
/// On the wire in snake_case, as everything else the helper passes on.
enum RunStatus {
  /// The owner has not answered yet; nothing is started.
  awaitingOwner('awaiting_owner'),
  running('running'),

  /// Ended by itself, with [RunRecord.exitCode].
  exited('exited'),

  /// The owner, or his setting, said no; nothing was started.
  denied('denied'),

  /// Nobody is left to answer it: the agent stopped it while it waited, its
  /// session ended, or the window quit before the owner said anything.
  withdrawn('withdrawn'),

  /// Ended by a stop the agent asked for.
  stopped('stopped'),

  /// The window quit while it ran, and nothing now can say how it ended.
  lost('lost'),

  /// The command or its folder was not there, or the system would not start
  /// it; [RunRecord.message] says which.
  spawnFailed('spawn_failed');

  const RunStatus(this.wireName);

  final String wireName;

  /// Whether nothing more will happen to the run.
  bool get isFinal => this != awaitingOwner && this != running;

  static RunStatus? fromWireName(Object? value) {
    for (final status in values) {
      if (status.wireName == value) return status;
    }
    return null;
  }
}

/// One command an agent asked for: who asked, what, where, why, and what
/// became of it.
final class RunRecord {
  const RunRecord({
    required this.runId,
    required this.sessionId,
    required this.sessionName,
    required this.sessionCwd,
    required this.cwd,
    required this.argv,
    required this.reason,
    required this.status,
    required this.outputPath,
    required this.askedAt,
    this.exitCode,
    this.startedAt,
    this.endedAt,
    this.message,
  });

  final String runId;

  /// The session's id as the snapshot carries it, so a row can be found by it.
  final String sessionId;
  final String? sessionName;

  /// The session's folder as the snapshot writes it, `~/…`: the plaque names
  /// it, because a name alone can stand for several sessions.
  final String? sessionCwd;

  /// Absolute: where the command runs.
  final String cwd;
  final List<String> argv;
  final String reason;
  final RunStatus status;
  final int? exitCode;

  /// Absolute, inside the runs folder; the agent does not choose it.
  final String outputPath;
  final DateTime askedAt;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final String? message;

  RunRecord copyWith({
    RunStatus? status,
    int? exitCode,
    DateTime? startedAt,
    DateTime? endedAt,
    String? message,
  }) => RunRecord(
    runId: runId,
    sessionId: sessionId,
    sessionName: sessionName,
    sessionCwd: sessionCwd,
    cwd: cwd,
    argv: argv,
    reason: reason,
    status: status ?? this.status,
    outputPath: outputPath,
    askedAt: askedAt,
    exitCode: exitCode ?? this.exitCode,
    startedAt: startedAt ?? this.startedAt,
    endedAt: endedAt ?? this.endedAt,
    message: message ?? this.message,
  );

  Map<String, Object?> toJson() => {
    'run_id': runId,
    'session_id': sessionId,
    'session_name': sessionName,
    'session_cwd': sessionCwd,
    'cwd': cwd,
    'argv': argv,
    'reason': reason,
    'status': status.wireName,
    'exit_code': exitCode,
    'output_path': outputPath,
    'asked_at': _moment(askedAt),
    'started_at': startedAt == null ? null : _moment(startedAt!),
    'ended_at': endedAt == null ? null : _moment(endedAt!),
    'message': message,
  };

  /// Throws [FormatException] for a record this build cannot read.
  factory RunRecord.fromJson(Map<String, Object?> json) {
    T need<T>(String key) => switch (json[key]) {
      final T value => value,
      final other => throw FormatException('a run record with $key $other'),
    };
    T? may<T extends Object>(String key) => switch (json[key]) {
      null => null,
      final T value => value,
      final other => throw FormatException('a run record with $key $other'),
    };
    DateTime? moment(String key) => switch (may<String>(key)) {
      null => null,
      final text => DateTime.parse(text).toUtc(),
    };
    final runId = need<String>('run_id');
    if (!isRunIdShaped(runId)) {
      throw FormatException('a run record with run_id $runId');
    }
    final status = RunStatus.fromWireName(json['status']);
    if (status == null) {
      throw FormatException('a run record with status ${json['status']}');
    }
    return RunRecord(
      runId: runId,
      sessionId: need<String>('session_id'),
      sessionName: may<String>('session_name'),
      sessionCwd: may<String>('session_cwd'),
      cwd: need<String>('cwd'),
      argv: [
        for (final word in need<List<Object?>>('argv'))
          if (word is String)
            word
          else
            throw FormatException('a run record with argv word $word'),
      ],
      reason: need<String>('reason'),
      status: status,
      exitCode: may<int>('exit_code'),
      outputPath: need<String>('output_path'),
      askedAt: moment('asked_at') ?? (throw const FormatException('asked_at')),
      startedAt: moment('started_at'),
      endedAt: moment('ended_at'),
      message: may<String>('message'),
    );
  }

  static String _moment(DateTime moment) => moment.toUtc().toIso8601String();
}

/// The shape the helper checks every identifier on its socket by — letters,
/// digits and `-_.:`, at most 256 — which is also a name that cannot leave the
/// runs folder when a log is named after it.
bool isRunIdShaped(String id) =>
    id.isNotEmpty && id.length <= 256 && _identifier.hasMatch(id);

final _identifier = RegExp(r'^[\p{L}\p{N}\-_.:]+$', unicode: true);

/// What the window remembers of the commands agents asked it to run, kept in
/// `runs.json` beside their output, so that an agent asking after a run once
/// the window has restarted hears what became of it.
///
/// Newest first, and no more ended than [keep]: an agent that runs the tests after
/// every change would otherwise fill the folder with logs. A run still going
/// or still waiting for the owner is not pushed out — its log is being
/// written, or will be — and neither is a stopped one whose process the
/// window still watches ([hold]).
final class RunJournal {
  RunJournal._(this.directory, this._records, this._values);

  final WindowValues Function() _values;
  int get keep => _values()[WindowNumber.commandsKept];

  /// The runs folder: the journal and every run's log.
  final Directory directory;

  final List<RunRecord> _records;

  /// Runs whose process is still alive, whatever their status says: a stop
  /// sends `SIGTERM`, and a command may take its time over it, or ignore it.
  final Set<String> _held = {};

  /// Runs pushed out whose logs are still on disk: a write that failed
  /// leaves them to the next one, so no log outlives its record for long.
  final Set<String> _unswept = {};

  /// The write in progress. Writes go one at a time, so two puts in a row
  /// cannot rename each other's half of the file.
  Future<void> _writing = Future<void>.value();

  File get _file => File('${directory.path}/runs.json');

  /// Reads the journal, and says of every run the last window left going or
  /// waiting that it is lost or withdrawn: this window did not start it and
  /// cannot watch it, and nobody is left to answer it.
  ///
  /// A journal that cannot be read is an empty one rather than a window that
  /// cannot start. Every log no record names is cleared then — those of a
  /// journal that could not be read, and those a window that quit left
  /// behind after pushing their records out — so the folder never holds more
  /// than the journal says.
  static Future<RunJournal> open(
    Directory runs, {
    WindowValues Function() values = WindowValues.defaults,
  }) async {
    final read = await _read(File('${runs.path}/runs.json'));
    final records = [
      for (final record in read)
        switch (record.status) {
          RunStatus.running => record.copyWith(
            status: RunStatus.lost,
            message: 'Saqlume quit while the command ran.',
          ),
          RunStatus.awaitingOwner => record.copyWith(
            status: RunStatus.withdrawn,
            message: 'Saqlume quit before the owner answered.',
          ),
          _ => record,
        },
    ];
    final changed = read.any((record) => !record.status.isFinal);
    final journal = RunJournal._(runs, records, values);
    if (changed) {
      try {
        await journal._save();
      } on Object {
        // Said in memory all the same; the next put writes it.
      }
    }
    await journal._sweepOrphans();
    return journal;
  }

  Future<void> _sweepOrphans() async {
    final known = {for (final record in _records) record.runId};
    final List<FileSystemEntity> entries;
    try {
      if (!await directory.exists()) return;
      entries = await directory.list().toList();
    } on FileSystemException {
      return;
    }
    for (final entry in entries.whereType<File>()) {
      final name = entry.uri.pathSegments.last;
      final id = _logName.firstMatch(name)?.group(1);
      // Only names this journal gives: anything else in the folder is not
      // ours.
      if (id == null || !isRunIdShaped(id) || known.contains(id)) continue;
      await _remove(entry);
    }
  }

  static final _logName = RegExp(r'^(run-.+)\.log$');

  static Future<void> _remove(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Gone already.
    }
  }

  static Future<List<RunRecord>> _read(File file) async {
    final Object? decoded;
    try {
      if (!await file.exists()) return [];
      decoded = jsonDecode(await file.readAsString());
    } on Object {
      return [];
    }
    final listed = switch (decoded) {
      {'records': final List<Object?> records} => records,
      _ => const <Object?>[],
    };
    final records = <RunRecord>[];
    final seen = <String>{};
    for (final item in listed) {
      if (item is! Map<String, Object?>) continue;
      try {
        final record = RunRecord.fromJson(item);
        if (seen.add(record.runId)) records.add(record);
      } on FormatException {
        // Not ours to read, and not a reason to forget the rest.
      }
    }
    return records;
  }

  /// Newest first.
  List<RunRecord> get records => List.unmodifiable(_records);

  /// The run's process is alive: not to be pushed out, whatever its status.
  void hold(String runId) => _held.add(runId);

  /// The run's process has ended.
  void release(String runId) => _held.remove(runId);

  RunRecord? find(String runId) {
    for (final record in _records) {
      if (record.runId == runId) return record;
    }
    return null;
  }

  /// Keeps [record] in place of the run of its id, or as the newest one, and
  /// writes the journal. In memory at once, so the run is told as it is
  /// before the file is written.
  Future<void> put(RunRecord record) {
    final at = _records.indexWhere((known) => known.runId == record.runId);
    if (at >= 0) {
      _records[at] = record;
    } else {
      _records.insert(0, record);
    }
    _unswept.addAll(_evict(sparing: record.runId));
    final turn = _writing.then((_) => _save());
    _writing = turn.then<void>((_) {}, onError: (Object _) {});
    return turn;
  }

  /// Completes once every write asked for so far has ended, however it
  /// ended, and the ones asked for while waiting too.
  Future<void> get settled async {
    Future<void> waited;
    do {
      waited = _writing;
      await waited;
    } while (!identical(waited, _writing));
  }

  /// The ids of the oldest finished runs beyond [keep], taken out. Never the
  /// run just written: the agent has its id in hand and is about to ask.
  /// Those waiting and going are not counted: with [keep] of them waiting,
  /// each new ask would otherwise push out the run that has just ended.
  List<String> _evict({required String sparing}) {
    bool ended(RunRecord record) =>
        record.status.isFinal && !_held.contains(record.runId);
    final evicted = <String>[];
    var extra = _records.where(ended).length - keep;
    for (var i = _records.length - 1; i >= 0 && extra > 0; i--) {
      final record = _records[i];
      if (!ended(record) || record.runId == sparing) continue;
      evicted.add(_records.removeAt(i).runId);
      extra--;
    }
    return evicted;
  }

  /// Writes under a name nobody reads, then renames: a window that quits
  /// mid-write leaves the last journal whole. The mode is set before the
  /// rename, so the journal is never under its real name readable by anyone
  /// else.
  Future<void> _save() async {
    await keepOwnerOnlyDirectory(directory);
    final temporary = File('${directory.path}/.runs.json.tmp');
    await temporary.writeAsString(
      jsonEncode({
        'records': [for (final record in _records) record.toJson()],
      }),
      flush: true,
    );
    await keepOwnerOnly(ownerOnlyFileMode, temporary.path);
    await temporary.rename(_file.path);
    for (final runId in [..._unswept]) {
      // By the id, which cannot name anything outside the folder, rather than
      // by the path the record carried.
      await _remove(File('${directory.path}/$runId.log'));
      _unswept.remove(runId);
    }
  }
}
