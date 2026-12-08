import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'console_launch.dart';

/// What `claude rm <job>` came to: «Удалить» on a row.
sealed class JobRemoval {
  const JobRemoval();
}

/// The job is gone: Claude Code removed it, or its state was gone before
/// anyone asked.
final class JobRemoved extends JobRemoval {
  const JobRemoved();
}

/// Claude Code answered, and the job is still there: a worktree it would not
/// delete, a service restarting. [said] is its own words, as it wrote them,
/// what it printed first and then what it complained of; the worktree it kept
/// is named there, and nowhere else.
final class JobNotRemoved extends JobRemoval {
  const JobNotRemoved(this.said);

  final String said;
}

/// Claude Code was not asked, or did not answer.
final class JobRemovalFailed extends JobRemoval {
  const JobRemovalFailed(this.trouble);

  final JobRemovalTrouble trouble;
}

/// Why Claude Code was not asked about a job, or said nothing back: for a
/// removal and an unload alike.
enum JobRemovalTrouble {
  /// The name is not a job's: it does not reach a command line.
  notAJob,

  /// No `claude` the app can start.
  noClaude,

  /// No `codex` the app can start.
  noCodex,

  /// The id is not a codex thread's: it does not reach a command line.
  notAThread,

  /// It was found and would not start.
  notStarted,

  /// It said nothing within the patience, and was told to go.
  noAnswer,
}

/// How long `claude rm` is waited for: it may have a worktree to delete.
const jobRemovalPatience = Duration(seconds: 30);

/// Runs `claude rm <job>` the way a console runs `claude attach`: by its full
/// path, in the owner's home, with the environment a terminal of their own
/// would give it, and no shell in between.
///
/// Only for a job Claude Code still keeps. `rm` takes a part of a session's
/// name in place of an id, so a job already gone is not asked about: its name
/// could be part of another's. Gone is what the owner asked for, and it
/// counts as removed.
///
/// A job at work is stopped first, by Claude Code itself — «Unlike `stop`,
/// works on already-exited sessions», its help says. So a row at work has
/// its bin too, by the owner's word of 2026-10-19: «если я хочу её завершить
/// полностью, мне надо выгрузить, дождаться, когда обновится информация
/// в панели, и только потом её можно удалить».
///
/// Without the force options: a worktree with work in it that is on no remote
/// stays, and Claude Code says so ([JobNotRemoved]). It deletes the job's own
/// directory, and its worktree when it has one; whether the conversation's
/// transcript goes too was not measured.
Future<JobRemoval> removeClaudeJob(
  String job, {
  required Future<String?> Function() claude,
  required Map<String, String> environment,
  required String home,
  Duration patience = jobRemovalPatience,
}) async => switch (await _askClaude(
  'rm',
  job,
  claude: claude,
  environment: environment,
  home: home,
  patience: patience,
)) {
  _Done() => const JobRemoved(),
  _Said(:final said) => JobNotRemoved(said),
  _NotAsked(:final trouble) => JobRemovalFailed(trouble),
};

/// Runs `codex delete --force <thread>`: «Удалить» on the row of a codex
/// thread no window shows — the owner's choice of 2026-10-23, after a thread
/// in the home folder kept coming back and its row had nothing to close it
/// with. The way [removeClaudeJob] runs `rm`, and with its patience.
///
/// Codex deletes the thread for good: its file and its line in
/// `session_index.jsonl`. `--force` because codex asks first in a terminal,
/// and refuses without one. The shared server lets the thread go in the same
/// cycle, measured on 2026-10-22, so the helper's row goes with it.
Future<JobRemoval> removeCodexThread(
  String thread, {
  required Future<String?> Function() codex,
  required Map<String, String> environment,
  required String home,
  Duration patience = jobRemovalPatience,
}) async {
  if (!isThreadId(thread)) {
    return const JobRemovalFailed(JobRemovalTrouble.notAThread);
  }
  return switch (await _ask(
    ['delete', '--force', thread],
    program: codex,
    missing: JobRemovalTrouble.noCodex,
    environment: environment,
    home: home,
    patience: patience,
  )) {
    _Done() => const JobRemoved(),
    _Said(:final said) => JobNotRemoved(said),
    _NotAsked(:final trouble) => JobRemovalFailed(trouble),
  };
}

/// What `claude stop <job>` came to: «Выгрузить» on a row at work.
sealed class JobUnload {
  const JobUnload();
}

/// Claude Code stopped the job and keeps its conversation, or there was no
/// job left to stop.
final class JobUnloaded extends JobUnload {
  const JobUnloaded();
}

/// Claude Code answered, and did not say it stopped: [said] is its own words.
final class JobNotUnloaded extends JobUnload {
  const JobNotUnloaded(this.said);

  final String said;
}

/// Claude Code was not asked, or did not answer.
final class JobUnloadFailed extends JobUnload {
  const JobUnloadFailed(this.trouble);

  final JobRemovalTrouble trouble;
}

/// Runs `claude stop <job>` the way [removeClaudeJob] runs `rm`, with the
/// same patience. The conversation stays, and the row comes back as the
/// unloaded one at the helper's next look.
///
/// A job whose state is gone is not asked about either: `stop` takes a part
/// of a name as well, and there is nothing of it left to stop.
Future<JobUnload> unloadClaudeJob(
  String job, {
  required Future<String?> Function() claude,
  required Map<String, String> environment,
  required String home,
  Duration patience = jobRemovalPatience,
}) async => switch (await _askClaude(
  'stop',
  job,
  claude: claude,
  environment: environment,
  home: home,
  patience: patience,
)) {
  _Done() => const JobUnloaded(),
  _Said(:final said) => JobNotUnloaded(said),
  _NotAsked(:final trouble) => JobUnloadFailed(trouble),
};

/// What one `claude <verb> <job>` came to, before it is told as a removal or
/// as an unload.
sealed class _Answer {
  const _Answer();
}

final class _Done extends _Answer {
  const _Done();
}

final class _Said extends _Answer {
  const _Said(this.said);

  final String said;
}

final class _NotAsked extends _Answer {
  const _NotAsked(this.trouble);

  final JobRemovalTrouble trouble;
}

Future<_Answer> _askClaude(
  String verb,
  String job, {
  required Future<String?> Function() claude,
  required Map<String, String> environment,
  required String home,
  required Duration patience,
}) async {
  if (!isJobName(job)) {
    return const _NotAsked(JobRemovalTrouble.notAJob);
  }
  if (!jobStateExists(job, home: home)) return const _Done();
  return _ask(
    [verb, job],
    program: claude,
    missing: JobRemovalTrouble.noClaude,
    environment: environment,
    home: home,
    patience: patience,
  );
}

/// Runs the program [program] finds with [arguments] in [home], and tells
/// what came of it: [missing] when it found none.
Future<_Answer> _ask(
  List<String> arguments, {
  required Future<String?> Function() program,
  required JobRemovalTrouble missing,
  required Map<String, String> environment,
  required String home,
  required Duration patience,
}) async {
  final executable = await program();
  if (executable == null) return _NotAsked(missing);
  final Process process;
  try {
    process = await Process.start(
      executable,
      arguments,
      workingDirectory: home,
      environment: environment,
      includeParentEnvironment: false,
    );
  } on ProcessException {
    return const _NotAsked(JobRemovalTrouble.notStarted);
  }
  unawaited(process.stdin.close());
  Future<String> text(Stream<List<int>> stream) =>
      stream.transform(const Utf8Decoder(allowMalformed: true)).join();
  final output = text(process.stdout);
  final complaint = text(process.stderr);
  final int code;
  try {
    code = await process.exitCode.timeout(patience);
  } on TimeoutException {
    // SIGTERM rather than SIGKILL: it may be in the middle of a word with
    // the agent's background service, and is given the chance to end it.
    process.kill();
    return const _NotAsked(JobRemovalTrouble.noAnswer);
  }
  if (code == 0) return const _Done();
  final said = [
    for (final part in [await output, await complaint])
      if (part.trimRight() case final kept when kept.isNotEmpty) kept,
  ].join('\n');
  return _Said(said);
}
