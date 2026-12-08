import 'dart:convert';
import 'dart:io';

import 'console_launch.dart';

/// What came of moving a job of Claude Code to another login: «Сменить
/// вход» in the card of its row.
sealed class JobLoginChange {
  const JobLoginChange();
}

/// The job's file names the new login: the job signs in with it the next
/// time Claude Code wakes it.
final class JobLoginChanged extends JobLoginChange {
  const JobLoginChanged();
}

/// The file was not touched, and why.
final class JobLoginNotChanged extends JobLoginChange {
  const JobLoginNotChanged(this.trouble);

  final JobLoginTrouble trouble;

  @override
  bool operator ==(Object other) =>
      other is JobLoginNotChanged && other.trouble == trouble;

  @override
  int get hashCode => trouble.hashCode;

  @override
  String toString() => 'JobLoginNotChanged(${trouble.name})';
}

/// Why a job's login was left as it was.
enum JobLoginTrouble {
  /// The name is not a job's: no path is made of it.
  notAJob,

  /// Claude Code no longer keeps the job: its state.json is gone.
  gone,

  /// The file is not what Claude Code 2.1.309 writes: not an object, larger
  /// than [jobStateLimit], or a `providerEnv` that is not words for words.
  unreadable,

  /// The file was read, and the new one could not be put in its place.
  notWritten,

  /// The job had its process, and Claude Code did not unload it: the file
  /// is not touched under a process that may still write it.
  notUnloaded,

  /// The job had its process, and a turn went again by the time the login
  /// was picked: it is not unloaded, so as not to cut the turn off. The
  /// owner's word of 2026-10-28, «перед перезапуском сессии надо проверить,
  /// что сессия не стала работающей».
  atWork,

  /// Another login was being put in place for the job when this one was
  /// picked: the file is not written twice, and the job not woken twice.
  changing,
}

/// The variable a job's login is: the one `launchSpawn` sets.
const _loginVariable = 'CLAUDE_SECURESTORAGE_CONFIG_DIR';

/// Moves the job [job] to the login kept in [storage] — a path, or empty for
/// the shared one — by the `providerEnv` of its state.json, which Claude Code
/// puts into the job's process each time it wakes or respawns it. Throws
/// ArgumentError for a storage that is neither.
///
/// One variable changes and the rest of the file is written back as it was
/// read, key for key: the file is Claude Code's, and the rest of it is the
/// conversation's. Empty rather than taken out for the shared login: an
/// empty value pins the shared Keychain entry, and with none the job would
/// sign in with whatever the daemon was started under.
///
/// Only for a job with no process: a live one keeps the login it woke with,
/// and Claude Code may write the file meanwhile. The panel offers it on an
/// unloaded row only. See
/// `docs/records/2026-10-23-a-session-woken-under-another-login-design.md`.
///
/// The new file is a copy of the old one, so it keeps its mode (0600), filled
/// and renamed over it: a reader sees the old file or the new, never half.
Future<JobLoginChange> changeJobLogin(
  String job, {
  required String storage,
  required String home,
}) async {
  if (storage.isNotEmpty && !storage.startsWith('/')) {
    throw ArgumentError.value(storage, 'storage', 'not a path');
  }
  if (!isJobName(job)) {
    return const JobLoginNotChanged(JobLoginTrouble.notAJob);
  }
  final file = File(jobStatePath(job, home));
  final Object? object;
  try {
    if (await file.length() > jobStateLimit) {
      return const JobLoginNotChanged(JobLoginTrouble.unreadable);
    }
    object = jsonDecode(await file.readAsString());
  } on FileSystemException {
    return JobLoginNotChanged(
      await file.exists() ? JobLoginTrouble.unreadable : JobLoginTrouble.gone,
    );
  } on FormatException {
    return const JobLoginNotChanged(JobLoginTrouble.unreadable);
  }
  if (object is! Map<String, Object?>) {
    return const JobLoginNotChanged(JobLoginTrouble.unreadable);
  }
  final env = object['providerEnv'];
  if (env != null &&
      (env is! Map<String, Object?> || env.values.any((v) => v is! String))) {
    return const JobLoginNotChanged(JobLoginTrouble.unreadable);
  }
  object['providerEnv'] = {
    ...?env as Map<String, Object?>?,
    _loginVariable: storage,
  };
  final next = File('${file.path}.saqlume-$pid');
  try {
    await file.copy(next.path);
    await next.writeAsString(
      const JsonEncoder.withIndent('  ').convert(object),
      flush: true,
    );
    await next.rename(file.path);
  } on FileSystemException {
    try {
      if (await next.exists()) await next.delete();
    } on FileSystemException {
      // Left beside it; Claude Code reads state.json and nothing else.
    }
    return const JobLoginNotChanged(JobLoginTrouble.notWritten);
  }
  return const JobLoginChanged();
}
