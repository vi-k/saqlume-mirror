/// The window's saving of trackers to their remotes: what the status bar
/// shows of the centre's project and its press. Task 88,
/// `docs/records/2026-12-15-tracker-saving-design.md`.
library;

import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../agents/desk/run_book.dart' show runEnvironment;
import '../console/console_launch.dart' show launchdSshAgent, shellSshAgent;
import '../core/model/window_values.dart';
import '../project/folder_watcher.dart';
import '../project/saqlume_folder.dart';
import '../project/worktree_facts.dart' show GitRunner;
import 'tracker_push.dart';
import 'tracker_saving_git.dart';
import 'tracker_saving_note.dart';

/// Pushes [facts]: [TrackerPush.push] in the window, a double in the tests.
typedef TrackerPusher = Future<TrackerPushOutcome> Function(
  TrackerSavingFacts facts, {
  required Map<String, String> environment,
  void Function(int percent)? progress,
});

/// What the status bar shows of a project's tracker.
@immutable
final class TrackerSavingView {
  const TrackerSavingView({
    required this.shape,
    this.savedAt,
    this.percent,
    this.failure,
  });

  final TrackerSavedShape shape;

  /// When the mark the remote holds was made; null when none is known.
  final DateTime? savedAt;

  /// How much of a push under way went, 0 to 100; null when none is.
  final int? percent;

  /// The last press's failure, kept until the next press or a save.
  final TrackerPushOutcome? failure;

  bool get pushing => percent != null;

  @override
  bool operator ==(Object other) =>
      other is TrackerSavingView &&
      other.shape == shape &&
      other.savedAt == savedAt &&
      other.percent == percent &&
      other.failure?.failure == failure?.failure &&
      other.failure?.words == failure?.words;

  @override
  int get hashCode =>
      Object.hash(shape, savedAt, percent, failure?.failure, failure?.words);

  @override
  String toString() =>
      'TrackerSavingView(${shape.name}, $savedAt, $percent, $failure)';
}

/// Saving trackers to their remotes, one for the window: reads the shown
/// project's tracker when it is shown, when a save ends and when its git
/// directory changes other than in its objects, at most once a [settle];
/// pushes on a press, one push a project at a time.
final class TrackerSaving extends ChangeNotifier {
  TrackerSaving({
    required this.git,
    required this.pusher,
    required this.environment,
    Stream<String> Function(String folder)? watch,
    this.settle = const Duration(seconds: 1),
    this._values,
  }) : _watch = watch ?? FolderWatcher.shared.watchPaths {
    _staleAfter = _inForce.time(WindowNumber.unsavedAfter);
    _values?.addListener(_valuesChanged);
  }

  final GitRunner git;
  final TrackerPusher pusher;

  /// The environment of a push, asked anew at each press: the owner's shell
  /// may have a new agent.
  final Future<Map<String, String>> Function() environment;
  final Stream<String> Function(String folder) _watch;
  final Duration settle;

  /// The window's numbers in force; the defaults where nobody hands them in.
  final ValueListenable<WindowValues>? _values;
  WindowValues get _inForce => _values?.value ?? const WindowValues();
  late Duration _staleAfter;

  void _valuesChanged() {
    final after = _inForce.time(WindowNumber.unsavedAfter);
    if (after == _staleAfter) return;
    _staleAfter = after;
    if (_shown case final project?) unawaited(refresh(project));
  }

  final _views = <String, TrackerSavingView?>{};
  final _pushing = <String, int>{};
  final _failures = <String, _Failure>{};
  String? _shown;
  StreamSubscription<String>? _watching;
  String? _watched;
  Timer? _settling;
  Timer? _stale;
  final _readings = <String, int>{};
  var _disposed = false;

  /// The project shown, the centre's; null with none.
  String? get shown => _shown;

  /// What the status bar shows of [project]; null when its tracker has no
  /// history, commit or remote to push to — no item then — or is not read
  /// yet.
  TrackerSavingView? viewOf(String project) {
    final view = _views[project];
    if (view == null) return null;
    final percent = _pushing[project];
    final failure = _failures[project]?.outcome;
    if (percent == null && failure == null) return view;
    return TrackerSavingView(
      shape: view.shape,
      savedAt: view.savedAt,
      percent: percent,
      failure: failure,
    );
  }

  /// Puts [view] in place of what [project]'s tracker says, for the cases
  /// of the window that have no git.
  @visibleForTesting
  void debugView(String project, TrackerSavingView? view) {
    _views[project] = view;
    notifyListeners();
  }

  /// Shows [project]: reads its tracker and follows its git directory.
  void show(String? project) {
    if (project == _shown) return;
    _shown = project;
    _follow(null);
    _stale?.cancel();
    if (project != null) unawaited(refresh(project));
  }

  /// Reads [project]'s tracker anew.
  Future<void> refresh(String project) async {
    final reading = _readings[project] = (_readings[project] ?? 0) + 1;
    final read = await _read(project);
    // A later reading of the same project tells what is newer.
    if (_disposed || reading != _readings[project]) return;
    _views[project] = read?.view;
    // A refusal tells of the last press until a push by another hand, which
    // the reflog shows, or a new address makes it no longer the last word.
    final failure = _failures[project];
    if (failure != null &&
        (read == null ||
            read.facts.push != failure.seen ||
            read.facts.remote.target != failure.target)) {
      _failures.remove(project);
    }
    if (project == _shown) {
      // A history without a commit or a remote yet is followed too: its
      // first commit, or the remote added, brings the item.
      final folder = saqlumeFolderOf(project);
      _follow(
        read?.facts.gitDirectory ??
            (Directory('$folder/.git').existsSync() ? '$folder/.git' : folder),
      );
      _remind(read);
    }
    notifyListeners();
  }

  /// Saves [project]'s tracker: shows the push under way at once; a press
  /// while one is under way does nothing.
  Future<void> save(String project) async {
    if (_pushing.containsKey(project)) return;
    _pushing[project] = 0;
    _failures.remove(project);
    notifyListeners();
    try {
      final facts = await readTrackerSavingFacts(git, project);
      if (facts == null) return;
      final atStart = facts.push;
      final target = facts.remote.target;
      final outcome = await pusher(
        facts,
        environment: await environment(),
        progress: (percent) {
          if (_disposed || _pushing[project] == percent) return;
          _pushing[project] = percent;
          notifyListeners();
        },
      );
      final note =
          await TrackerSavingNote.read(facts.note) ??
          TrackerSavingNote(target: target);
      // The address may have changed while hundreds of megabytes went.
      if (note.target == target) {
        if (outcome.saved) {
          await note
              .saved(
                TrackerPushMark(commit: facts.head, time: clock.now().toUtc()),
                seen: atStart,
              )
              .write(facts.note);
        } else if (outcome.failure == TrackerPushFailure.rejected) {
          await note.refusedAt(seen: atStart).write(facts.note);
        }
      }
      if (!outcome.saved) {
        _failures[project] = (outcome: outcome, seen: atStart, target: target);
      }
    } finally {
      _pushing.remove(project);
      if (!_disposed) await refresh(project);
    }
  }

  Future<_Read?> _read(String project) async {
    final facts = await readTrackerSavingFacts(git, project);
    if (facts == null) return null;
    final read = await TrackerSavingNote.read(facts.note);
    final note = TrackerSavingNote.lookingAt(
      read,
      target: facts.remote.target,
      push: facts.push,
    );
    if (note != read) {
      try {
        await note.write(facts.note);
      } on Exception {
        // Read again at the next change; the rule holds from memory now.
      }
    }
    final saved = trackerSavedMark(note, push: facts.push);
    final mark = saved.mark;
    final firstUnsaved = mark == null || mark.commit == facts.head
        ? null
        : await firstCommitAfter(git, facts.folder, mark.commit);
    final now = clock.now();
    final values = _inForce;
    return (
      facts: facts,
      view: TrackerSavingView(
        shape: trackerSavedShape(
          saved,
          head: facts.head,
          firstUnsaved: firstUnsaved,
          now: now,
          values: values,
        ),
        savedAt: mark?.time,
      ),
      due: firstUnsaved?.add(values.time(WindowNumber.unsavedAfter)),
    );
  }

  /// Reads the shown project again once its new turns stale.
  void _remind(_Read? read) {
    _stale?.cancel();
    final due = read?.due;
    if (due == null || read!.view.shape != TrackerSavedShape.fresh) return;
    final project = _shown!;
    _stale = Timer(
      due.difference(clock.now()) + const Duration(seconds: 1),
      () => unawaited(refresh(project)),
    );
  }

  void _follow(String? gitDirectory) {
    if (gitDirectory == _watched) return;
    unawaited(_watching?.cancel());
    _settling?.cancel();
    // A cancelled timer left in place would keep `??=` from setting another:
    // no change would be read again until the window restarts.
    _settling = null;
    _watching = null;
    _watched = gitDirectory;
    if (gitDirectory == null) return;
    final project = _shown!;
    _watching = _watch(gitDirectory).listen(
      (path) {
        if (path.startsWith('$gitDirectory/objects/')) return;
        _settling ??= Timer(settle, () {
          _settling = null;
          if (_shown == project) unawaited(refresh(project));
        });
      },
      onError: (Object _, StackTrace _) {},
      // Not there, or gone: the next reading follows it anew.
      onDone: () {
        if (_watched == gitDirectory) _watched = null;
      },
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _values?.removeListener(_valuesChanged);
    unawaited(_watching?.cancel());
    _settling?.cancel();
    _stale?.cancel();
    super.dispose();
  }
}

/// A press's failure: what it came to, the last push the reflog showed when
/// it began and where it went.
typedef _Failure = ({
  TrackerPushOutcome outcome,
  TrackerPushMark? seen,
  String target,
});

typedef _Read = ({
  TrackerSavingFacts facts,
  TrackerSavingView view,
  DateTime? due,
});

/// The environment of a push as the owner's terminal would have it: the
/// run's `PATH` from [shell] ([runEnvironment] of [console]) and the ssh
/// agent [shell] sets up, launchd's handed to it ([shellSshAgent]).
Future<Map<String, String>> ownerPushEnvironment({
  required Map<String, String> console,
  required String shell,
}) async {
  final run = await runEnvironment(console: console, shell: shell);
  final agent = await shellSshAgent(
    shell: shell,
    launchd: await launchdSshAgent(),
  );
  return trackerPushEnvironment(run, sshAgent: agent);
}
