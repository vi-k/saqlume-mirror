import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/project/worktree_facts.dart';
import 'package:saqlume/tracker/tracker_push.dart';
import 'package:saqlume/tracker/tracker_saving.dart';
import 'package:saqlume/tracker/tracker_saving_git.dart';
import 'package:saqlume/tracker/tracker_saving_note.dart';

void main() {
  final gitPath = findGit();

  late Directory home;
  late String project;
  late String tracker;
  late GitRunner git;
  late StreamController<String> changes;
  late List<Completer<TrackerPushOutcome>> pushes;
  late List<TrackerSavingFacts> pushed;
  late TrackerSaving saving;
  late ValueNotifier<WindowValues> values;

  Future<String> run(List<String> arguments, {String? folder}) async {
    final result = await git(arguments, folder: folder ?? tracker);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return '${result.stdout}'.trim();
  }

  Future<String> commit(String message) async {
    await run(['commit', '-q', '--allow-empty', '-m', message]);
    return run(['rev-parse', 'HEAD']);
  }

  /// Until [saving] has heard all it is going to.
  Future<void> settled() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  TrackerSavingView? view() => saving.viewOf(project);

  setUp(() async {
    home = Directory.systemTemp.createTempSync('tracker-saving');
    final root = home.resolveSymbolicLinksSync();
    project = '$root/project';
    tracker = '$project/.saqlume';
    Directory(tracker).createSync(recursive: true);
    git = (arguments, {required folder}) => Process.run(
      gitPath!,
      arguments,
      workingDirectory: folder,
      environment: {
        'HOME': root,
        'PATH': '/usr/bin:/bin',
        'LC_ALL': 'C',
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_AUTHOR_NAME': 't',
        'GIT_AUTHOR_EMAIL': 't@t',
        'GIT_COMMITTER_NAME': 't',
        'GIT_COMMITTER_EMAIL': 't@t',
      },
      includeParentEnvironment: false,
    );
    await run(['init', '-q', '-b', 'main']);
    await run(['remote', 'add', 'origin', '$root/server.git']);
    changes = StreamController<String>.broadcast();
    pushes = [];
    pushed = [];
    values = ValueNotifier(const WindowValues());
    saving = TrackerSaving(
      values: values,
      git: git,
      environment: () async => const {},
      watch: (_) => changes.stream,
      settle: const Duration(milliseconds: 10),
      pusher: (facts, {required environment, progress}) {
        pushed.add(facts);
        progress?.call(40);
        final push = Completer<TrackerPushOutcome>();
        pushes.add(push);
        return push.future;
      },
    );
  });
  tearDown(() async {
    saving.dispose();
    values.dispose();
    await changes.close();
    home.deleteSync(recursive: true);
  });

  group('on real git', () {
    test('no commit: no item; the first commit: never saved', () async {
      saving.show(project);
      await settled();
      expect(view(), isNull);
      await commit('a');
      changes.add('$tracker/.git/refs/heads/main');
      await settled();
      expect(view()?.shape, TrackerSavedShape.never);
      expect(view()?.savedAt, isNull);
    }, tags: 'macos');

    test('a folder that was not there is followed once read again', () async {
      final gone = Directory(tracker)..deleteSync(recursive: true);
      final other = TrackerSaving(
        git: git,
        environment: () async => const {},
        watch: (folder) => Directory(folder).existsSync()
            ? changes.stream
            : const Stream.empty(),
        settle: const Duration(milliseconds: 10),
        pusher: (facts, {required environment, progress}) =>
            throw StateError('no push here'),
      )..show(project);
      addTearDown(other.dispose);
      await settled();
      gone.createSync();
      await other.refresh(project);
      await settled();
      expect(other.viewOf(project), isNull);

      await run(['init', '-q', '-b', 'main']);
      await run(['remote', 'add', 'origin', '${home.path}/server.git']);
      await commit('a');
      changes.add('$tracker/.git/HEAD');
      await settled();
      expect(other.viewOf(project)?.shape, TrackerSavedShape.never);
    }, tags: 'macos');

    test('a press shows the push at once, a second one does nothing', () async {
      final head = await commit('a');
      saving.show(project);
      await settled();
      unawaited(saving.save(project));
      expect(view()?.pushing, isTrue);
      await settled();
      expect(view()?.percent, 40);
      unawaited(saving.save(project));
      await settled();
      expect(pushed, hasLength(1));
      pushes.single.complete(const TrackerPushOutcome.saved());
      await settled();
      expect(view()?.pushing, isFalse);
      expect(view()?.shape, TrackerSavedShape.saved);
      final note = await TrackerSavingNote.read(pushed.single.note);
      expect(note?.own?.commit, head);
    }, tags: 'macos');

    test('a commit made while the push went stays new', () async {
      await commit('a');
      saving.show(project);
      await settled();
      unawaited(saving.save(project));
      await settled();
      await commit('b');
      pushes.single.complete(const TrackerPushOutcome.saved());
      await settled();
      expect(view()?.shape, TrackerSavedShape.fresh);
      expect(view()?.savedAt, isNotNull);
    }, tags: 'macos');

    test(
      'a refusal shows foreign changes, its words kept until a press',
      () async {
        await commit('a');
        saving.show(project);
        await settled();
        unawaited(saving.save(project));
        await settled();
        pushes.single.complete(
          const TrackerPushOutcome.failed(
            TrackerPushFailure.rejected,
            '! [rejected] (fetch first)',
          ),
        );
        await settled();
        expect(view()?.shape, TrackerSavedShape.foreign);
        expect(view()?.failure?.words, contains('fetch first'));
        // Read anew, the refusal is still there; the words are not the file's.
        changes.add('$tracker/.git/HEAD');
        await settled();
        expect(view()?.failure?.failure, TrackerPushFailure.rejected);
        unawaited(saving.save(project));
        expect(view()?.failure, isNull);
        await settled();
        pushes.last.complete(
          const TrackerPushOutcome.failed(TrackerPushFailure.offline, 'x'),
        );
        await settled();
        // A failure other than a refusal changes nothing of what is saved.
        expect(view()?.shape, TrackerSavedShape.foreign);
        expect(view()?.failure?.failure, TrackerPushFailure.offline);
      },
      tags: 'macos',
    );

    test(
      'a push from a terminal after a refusal takes the refusal away',
      () async {
        await commit('a');
        await run([
          'init',
          '-q',
          '--bare',
          '-b',
          'main',
          '${home.path}/server.git',
        ]);
        saving.show(project);
        await settled();
        unawaited(saving.save(project));
        await settled();
        pushes.single.complete(
          const TrackerPushOutcome.failed(
            TrackerPushFailure.rejected,
            '! [rejected] (fetch first)',
          ),
        );
        await settled();
        expect(view()?.failure?.failure, TrackerPushFailure.rejected);
        // The owner sorts it out in a terminal, as the README tells.
        await run(['push', '-q', 'origin', 'main']);
        changes.add('$tracker/.git/logs/refs/remotes/origin/main');
        await settled();
        expect(view()?.shape, TrackerSavedShape.saved);
        expect(view()?.failure, isNull);
      },
      tags: 'macos',
    );

    test(
      'another project shown while a change settles: changes are still read',
      () async {
        await commit('a');
        await run([
          'init',
          '-q',
          '--bare',
          '-b',
          'main',
          '${home.path}/server.git',
        ]);
        saving.show(project);
        await settled();
        expect(view()?.shape, TrackerSavedShape.never);
        // A change, and the owner goes to another project before it settles.
        changes.add('$tracker/.git/HEAD');
        // Heard, its reading not yet due.
        await Future<void>.delayed(Duration.zero);
        saving.show('${home.path}/other');
        saving.show(project);
        await settled();
        await run(['push', '-q', 'origin', 'main']);
        changes.add('$tracker/.git/logs/refs/remotes/origin/main');
        await settled();
        expect(view()?.shape, TrackerSavedShape.saved);
      },
      tags: 'macos',
    );

    test(
      'the address changed while the push went: nothing is written',
      () async {
        await commit('a');
        saving.show(project);
        await settled();
        unawaited(saving.save(project));
        await settled();
        await run(['remote', 'set-url', 'origin', '${home.path}/other.git']);
        changes.add('$tracker/.git/config');
        await settled();
        pushes.single.complete(const TrackerPushOutcome.saved());
        await settled();
        expect(view()?.shape, TrackerSavedShape.never);
      },
      tags: 'macos',
    );

    test(
      "a change in the git directory reads anew, its objects' do not",
      () async {
        await commit('a');
        saving.show(project);
        await settled();
        expect(view()?.shape, TrackerSavedShape.never);
        // A push from a terminal, which the reflog writes.
        await run([
          'init',
          '-q',
          '--bare',
          '-b',
          'main',
          '${home.path}/server.git',
        ]);
        await run(['push', '-q', 'origin', 'main']);
        changes.add('$tracker/.git/objects/ab/cdef');
        await settled();
        expect(view()?.shape, TrackerSavedShape.never);
        changes.add('$tracker/.git/logs/refs/remotes/origin/main');
        await settled();
        expect(view()?.shape, TrackerSavedShape.saved);
      },
      tags: 'macos',
    );

    test('new unsaved for over a day is stale', () async {
      await commit('a');
      await run([
        'init',
        '-q',
        '--bare',
        '-b',
        'main',
        '${home.path}/server.git',
      ]);
      await run(['push', '-q', 'origin', 'main']);
      await commit('b');
      saving.show(project);
      await settled();
      expect(view()?.shape, TrackerSavedShape.fresh);
      await withClock(
        Clock.fixed(DateTime.now().add(const Duration(days: 1, minutes: 1))),
        () async {
          await saving.refresh(project);
        },
      );
      expect(view()?.shape, TrackerSavedShape.stale);

      // tracker.unsaved_after: read again as it changes.
      await saving.refresh(project);
      expect(view()?.shape, TrackerSavedShape.fresh);
      await withClock(
        Clock.fixed(DateTime.now().add(const Duration(hours: 3))),
        () async {
          values.value = WindowValues.fromJson({'tracker.unsaved_after': 2})!;
          await settled();
        },
      );
      expect(view()?.shape, TrackerSavedShape.stale);
    }, tags: 'macos');
  }, skip: gitPath == null ? 'no git' : false);
}
