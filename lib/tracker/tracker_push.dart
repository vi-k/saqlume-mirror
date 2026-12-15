/// A push of a tracker's history to its remote: task 88, «Отправка» of
/// `docs/records/2026-12-15-tracker-saving-design.md`.
///
/// The push goes to a remote of one run, `saqlume-<8 hex>`, set up through
/// `GIT_CONFIG_*` from the chosen remote's own settings without `fetch`,
/// `push` and `mirror`: git moves no local ref, and the address, `pushurl`,
/// `insteadOf` and the rest work as git itself reads them. The commit is
/// named, so the push records exactly what went; the branch is named and
/// without `+`, so nothing on the remote is overwritten.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../agents/desk/run_book.dart' show RunSpawner, spawnRun;
import 'tracker_saving_git.dart';

/// Why a push did not save.
enum TrackerPushFailure {
  /// `[rejected]`: the remote holds changes this history lacks.
  rejected,

  /// `[remote rejected]`: the server would not take it, in its own words.
  refused,

  /// No connection to the server.
  offline,

  /// Git could not log in.
  login,

  /// No such repository, or no access to it.
  missing,

  /// Nothing from git for [TrackerPush.silence]: stopped.
  silent,

  /// Anything else.
  other,
}

/// How a push ended: saved when [failure] is null; [words] are git's own,
/// for the card.
@immutable
final class TrackerPushOutcome {
  const TrackerPushOutcome.saved({this.words = ''}) : failure = null;

  const TrackerPushOutcome.failed(TrackerPushFailure this.failure, this.words);

  final TrackerPushFailure? failure;
  final String words;

  bool get saved => failure == null;

  @override
  String toString() => 'TrackerPushOutcome(${failure?.name ?? 'saved'})';
}

/// Pushes a tracker's history to its remote, as the design says.
final class TrackerPush {
  TrackerPush({
    required this.git,
    this.spawn = spawnRun,
    this.silence = const Duration(minutes: 5),
    math.Random? random,
  }) : _random = random ?? math.Random.secure();

  /// Git, a full path: the window's is [findGit]'s.
  final String git;
  final RunSpawner spawn;

  /// How long git may say nothing before the push is stopped.
  final Duration silence;
  final math.Random _random;

  /// Pushes [facts]' head to its remote branch, in [environment] (the
  /// owner's, [trackerPushEnvironment]); [progress] hears how much of the
  /// objects went, 0 to 100.
  Future<TrackerPushOutcome> push(
    TrackerSavingFacts facts, {
    required Map<String, String> environment,
    void Function(int percent)? progress,
  }) async {
    final name = _freeName(facts.remotes);
    final settings = facts.remote.settings;
    final Process process;
    try {
      process = await spawn(
        git,
        [
          trackerGitDirOption(facts.tracker),
          '-c',
          'core.hooksPath=/dev/null',
          'push',
          '--porcelain',
          '--progress',
          '--no-follow-tags',
          '--no-recurse-submodules',
          name,
          '${facts.head}:refs/heads/${facts.remote.branch}',
        ],
        workingDirectory: facts.tracker,
        environment: {
          ...environment,
          'GIT_CONFIG_COUNT': '${settings.length}',
          for (final (index, (key, value)) in settings.indexed) ...{
            'GIT_CONFIG_KEY_$index': 'remote.$name.$key',
            'GIT_CONFIG_VALUE_$index': value,
          },
        },
      );
    } on ProcessException catch (error) {
      return TrackerPushOutcome.failed(TrackerPushFailure.other, error.message);
    }
    unawaited(process.stdin.close().onError((_, _) {}));

    var quiet = false;
    Timer? timer;
    void heard() {
      timer?.cancel();
      timer = Timer(silence, () {
        quiet = true;
        process.kill();
      });
    }

    heard();
    final out = StringBuffer();
    final err = <String>[];
    var line = StringBuffer();
    final stdout = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen((chunk) {
          heard();
          out.write(chunk);
        });
    final stderr = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen((chunk) {
          heard();
          for (final char in chunk.split('')) {
            if (char == '\r' || char == '\n') {
              final said = line.toString();
              line = StringBuffer();
              final percent = _writing.firstMatch(said);
              if (percent != null) {
                progress?.call(int.parse(percent.group(1)!));
              } else if (char == '\n' && !_progress.hasMatch(said)) {
                err.add(said);
              }
            } else {
              line.write(char);
            }
          }
        });
    // Taken now: a stream that ends before its future is asked for never
    // completes it.
    final ended = [
      stdout.asFuture<void>().onError((_, _) {}),
      stderr.asFuture<void>().onError((_, _) {}),
    ];
    final code = await process.exitCode;
    timer?.cancel();
    // What git left behind may hold its output open — ssh's master
    // connection, kept for `ControlPersist` — so its end is waited for only
    // briefly.
    try {
      await ended.wait.timeout(const Duration(seconds: 2));
    } on Object {
      // Ended, or gave up on: what was said is all there is.
    }
    unawaited(stdout.cancel());
    unawaited(stderr.cancel());
    if (line.isNotEmpty) err.add(line.toString());
    final words = [
      ...err.map((said) => said.trimRight()).where((said) => said.isNotEmpty),
    ].join('\n');
    if (quiet) {
      return TrackerPushOutcome.failed(TrackerPushFailure.silent, words);
    }
    if (code == 0) return TrackerPushOutcome.saved(words: words);
    return trackerPushFailure('$out', words);
  }

  String _freeName(Set<String> taken) {
    while (true) {
      final hex = _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
      final name = 'saqlume-$hex';
      if (!taken.contains(name)) return name;
    }
  }
}

final _writing = RegExp(r'^Writing objects:\s+(\d+)%');

/// Git's account of its work, which says nothing of the outcome: counting,
/// compressing, writing, `Total …`.
final _progress = RegExp(
  r'^(remote: )?([A-Z][a-z]+( [a-z]+)*: .*(\d+%|done\.)|Total \d+)',
);

/// What a failed push's porcelain [out] and its [words] on stderr say.
TrackerPushOutcome trackerPushFailure(String out, String words) {
  final refs = [
    for (final line in out.split('\n'))
      if (line.startsWith('!\t')) line.split('\t').last,
  ];
  if (refs.any((summary) => summary.startsWith('[rejected]'))) {
    return TrackerPushOutcome.failed(TrackerPushFailure.rejected, words);
  }
  for (final summary in refs) {
    final refused = RegExp(r'^\[remote rejected\] \((.*)\)$')
        .firstMatch(summary);
    if (refused != null) {
      return TrackerPushOutcome.failed(
        TrackerPushFailure.refused,
        [refused.group(1)!, words].where((w) => w.isNotEmpty).join('\n'),
      );
    }
  }
  bool says(List<String> phrases) => phrases.any(words.contains);
  final failure = switch (words) {
    _
        when says(const [
          'Could not resolve host',
          'Failed to connect',
          'timed out',
        ]) =>
      TrackerPushFailure.offline,
    _
        when says(const [
          'could not read Username',
          'Authentication failed',
          'Permission denied',
        ]) =>
      TrackerPushFailure.login,
    _
        when says(const [
          'not found',
          'does not appear to be a git repository',
        ]) =>
      TrackerPushFailure.missing,
    _ => TrackerPushFailure.other,
  };
  return TrackerPushOutcome.failed(failure, words);
}

/// The environment of a push: [run], the run's (`runEnvironment`), with
/// [sshAgent], the owner's shell's agent, and nothing that would let git
/// stop and ask: no prompt, no askpass, the C locale whose words the outcome
/// is read by.
Map<String, String> trackerPushEnvironment(
  Map<String, String> run, {
  required String? sshAgent,
}) => {
  for (final MapEntry(:key, :value) in run.entries)
    if (!key.startsWith('GIT_') && key != 'SSH_AUTH_SOCK') key: value,
  'SSH_AUTH_SOCK': ?sshAgent,
  'LC_ALL': 'C',
  'GIT_TERMINAL_PROMPT': '0',
  'GIT_ASKPASS': '',
  'SSH_ASKPASS': '',
};
