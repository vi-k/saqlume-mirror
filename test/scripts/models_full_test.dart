// perl's flock and APFS clones, as on the Mac the night run is for.
@Tags(['macos'])
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/models_full.sh`, the night run of every model (task 152), over a
/// repository of its own with two fake models, `a` and `b`, which write the
/// file of results `tool/tla/model_check.sh` writes and exit as told, and a
/// fake wrapper of the load desk. No TLC runs.
void main() {
  late Directory root;
  late String repo;
  late String control;

  String path(String name) => '${root.path}/$name';

  Future<String> git(List<String> words) async {
    final done = await Process.run('git', words, workingDirectory: repo);
    expect(done.exitCode, 0, reason: '${done.stderr}');
    return (done.stdout as String).trim();
  }

  void make(String file, String text, {bool run = false}) {
    File(file)
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (run) Process.runSync('chmod', ['+x', file]);
  }

  /// What model [model] does on its next run: ran (cached on the same
  /// code), failed, died, refused, nofile, silent, code2, code4, merge.
  void mode(String model, String what) =>
      File('$control/$model.mode').writeAsStringSync(what);

  /// The property a world of [model] that failed breaks; NoStranded when
  /// none is set.
  void property(String model, String name) =>
      File('$control/$model.property').writeAsStringSync(name);

  setUp(() async {
    root = Directory.systemTemp.createTempSync('models-full-');
    addTearDown(() => root.deleteSync(recursive: true));
    repo = path('repo');
    control = path('control');
    Directory(control).createSync();
    for (final script in ['models_full.sh', 'check_queue.sh']) {
      make(
        '$repo/scripts/$script',
        File('scripts/$script').readAsStringSync(),
        run: true,
      );
    }
    const model = r'''
#!/bin/bash
here="$(cd "$(dirname "$0")" && pwd)"
m="$(basename "${here}")"
m="${m%_model}"
ctl="${MODELS_FAKE:?}"
echo "${m} place=${SAQLUME_RUN_PLACE:-} outer=${CHECK_QUEUE_OUTER:-} class=${SAQLUME_RUN_CLASS:-} args=$*" >>"${ctl}/calls"
# As tool/tla/model_check.sh: a place of its own unless inside one.
if [[ -z "${CHECK_QUEUE_OUTER:-}" && -z "${SAQLUME_RUN_PLACE:-}" ]]; then
  source "${here}/../../scripts/check_queue.sh"
  take_check_slot "${m}"
fi
what="$(cat "${ctl}/${m}.mode" 2>/dev/null || echo ran)"
tree="$(git -C "${here}" rev-parse "HEAD:tool/${m}_model")"
out="${ctl}/out-${m}"
mkdir -p "${out}"
echo "TLC: ${m} broke" >"${out}/two.out"
[[ -n "${MODEL_RESULTS:-}" ]] || exit 3
case "${what}" in
  nofile) exit 0 ;;
  code2) exit 2 ;;
  code4) exit 4 ;;
esac
printf '# model results 1\n' >>"${MODEL_RESULTS}"
case "${what}" in
  ran | merge)
    [[ "${what}" == merge ]] && git -C "${REPO}" commit --allow-empty -q -m moved
    status=ran
    [[ -f "${ctl}/passed-${tree}" ]] && status=cached
    touch "${ctl}/passed-${tree}"
    printf 'one\t%s\t-\t-\n' "${status}" >>"${MODEL_RESULTS}"
    exit 0 ;;
  failed)
    property="$(cat "${ctl}/${m}.property" 2>/dev/null || echo NoStranded)"
    printf 'one\tran\t-\t-\nmutants/two\tfailed\t%s\t%s\n' "${out}" "${property}" >>"${MODEL_RESULTS}"
    exit 1 ;;
  died | refused)
    printf 'one\t%s\t-\t-\n' "${what}" >>"${MODEL_RESULTS}"
    exit 1 ;;
  silent) exit 1 ;;
esac
''';
    for (final name in ['a', 'b']) {
      make('$repo/tool/${name}_model/check.sh', model, run: true);
      // Its own code: the passes of one are not the other's.
      make('$repo/tool/${name}_model/Spec.tla', '---- $name ----\n');
    }
    // The wrapper's --hold, as check_queue.sh reads it: the place, its
    // token and share in `ready`, held while the run lives. WAIT: seconds
    // before the place is given.
    make(path('bin/saqlume-run'), r'''
#!/bin/bash
# How many places there are: not known, as to a wrapper of before task 558.
[[ "$1" == --places || "$1" == --memory-share ]] && exit 2
echo "$*" >>"${MODELS_FAKE}/wrapper"
[[ -n "${SAQLUME_RUN_CLASS:-}" ]] && echo "class ${SAQLUME_RUN_CLASS}" >>"${MODELS_FAKE}/wrapper"
ready="" owner=""
while (($#)); do
  case "$1" in
    --ready) ready="$2"; shift 2 ;;
    --owner) owner="$2"; shift 2 ;;
    *) shift ;;
  esac
done
sleep "${WAIT:-0}"
printf '1\ntoken-1\n7\n16384\n' >"${ready}.tmp" && mv "${ready}.tmp" "${ready}"
trap 'exit 0' USR1
while kill -0 "${owner}" 2>/dev/null; do sleep 0.2; done
''', run: true);
    make(path('bin/java'), r'''
#!/bin/bash
[[ -n "${NO_JAVA:-}" ]] && exit 1
echo 'openjdk version "21.0.5" 2024-10-15' >&2
''', run: true);
    File('$repo/.gitignore').writeAsStringSync('');
    await Process.run('git', [
      'init',
      '-q',
      '-b',
      'main',
    ], workingDirectory: repo);
    await git(['config', 'user.email', 'case@example.com']);
    await git(['config', 'user.name', 'case']);
    await git(['add', '-A']);
    await git(['commit', '-q', '-m', 'models']);
    File(path('state.json')).writeAsStringSync('{}');
  });

  /// [family] is the prefix of the routine's variables: a helper from
  /// before task 393 gives them as `SAQLUME_PERIODIC_`.
  Future<ProcessResult> run({
    Map<String, String> environment = const {},
    List<String> words = const [],
    String family = 'SAQLUME_ROUTINE_',
  }) {
    File(path('result')).deleteIfExists();
    return Process.run(
      'bash',
      ['$repo/scripts/models_full.sh', ...words],
      workingDirectory: repo,
      environment: {
        'PATH': '${path('bin')}:${Platform.environment['PATH']}',
        'MODELS_FAKE': control,
        'REPO': repo,
        '${family}STATE': path('state.json'),
        '${family}RESULT': path('result'),
        '${family}RUN': '152-1',
        'SAQLUME_RUN_BIN': path('bin/saqlume-run'),
        'CHECK_QUEUE_DIR': path('slots'),
        'SAQLUME_LOAD_PLACES_DIR': path('slots'),
        'SAQLUME_RUN_STATE': '',
        'SAQLUME_RUN_PLACE': '',
        'SAQLUME_RUN_CPUS': '',
        'SAQLUME_RUN_MEMORY_MB': '',
        'SAQLUME_RUN_CLASS': '',
        'CHECK_QUEUE_OUTER': '',
        'CHECK_SLOTS': '',
        ...environment,
      },
    );
  }

  Map<String, String> result() => {
    for (final line in File(path('result')).readAsLinesSync())
      line.substring(0, line.indexOf(': ')): line.substring(
        line.indexOf(': ') + 2,
      ),
  };

  Map<String, Object?> state() =>
      jsonDecode(File(path('state.json')).readAsStringSync())
          as Map<String, Object?>;

  List<String> calls() {
    final file = File('$control/calls');
    return file.existsSync() ? file.readAsLinesSync() : const [];
  }

  /// The report the last line of the output names.
  Map<String, Object?> report(ProcessResult result) {
    final last = (result.stdout as String).trim().split('\n').last;
    expect(last, startsWith('report.json: '), reason: '${result.stdout}');
    return jsonDecode(
      File(last.substring('report.json: '.length)).readAsStringSync(),
    ) as Map<String, Object?>;
  }

  Future<void> leftNothing() async {
    expect(await git(['status', '--porcelain']), isEmpty);
    expect((await git(['worktree', 'list'])).split('\n'), hasLength(1));
    final common = await git([
      'rev-parse',
      '--path-format=absolute',
      '--git-common-dir',
    ]);
    final left = Directory('$common/models-full')
        .listSync()
        .map((each) => each.path.split('/').last)
        .where((name) => name.startsWith('copy.') || name == 'lock');
    expect(left, isEmpty);
  }

  test('a green run, then the same commit again runs no model and takes no '
      'place', () async {
    final first = await run();
    expect(first.exitCode, 0, reason: '${first.stdout}${first.stderr}');
    final commit = await git(['rev-parse', 'HEAD']);
    expect(result()['outcome'], 'nothing');
    expect(
      result()['report'],
      startsWith(
        'green at ${commit.substring(0, 7)}: '
        '2 worlds run, 0 cached',
      ),
    );
    expect(report(first)['commit'], commit);
    expect(state()['green'], commit);
    expect(state()['checked'], commit);
    expect(state()['green_java'], 'openjdk version "21.0.5" 2024-10-15');
    expect(calls(), hasLength(2));
    final places = File('$control/wrapper').readAsLinesSync();
    await leftNothing();

    final again = await run();
    expect(again.exitCode, 0, reason: '${again.stdout}${again.stderr}');
    expect(result(), {
      'outcome': 'nothing',
      'report': 'unchanged since ${commit.substring(0, 7)}',
    });
    expect(calls(), hasLength(2));
    expect(File('$control/wrapper').readAsLinesSync(), places);
  });

  test('a helper from before task 393: the memory, the result and the run '
      'come under the names before', () async {
    final first = await run(family: 'SAQLUME_PERIODIC_');
    expect(first.exitCode, 0, reason: '${first.stdout}${first.stderr}');
    final commit = await git(['rev-parse', 'HEAD']);
    expect(result()['outcome'], 'nothing');
    expect(state()['green'], commit);
    expect(
      (first.stdout as String).trim().split('\n').last,
      contains('/runs/152-1.'),
    );
  });

  test('one place for the whole run, no class asked: the models run inside '
      'it, and the wait is the queue\'s', () async {
    final done = await run(environment: const {'WAIT': '2'});
    expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
    final asked = File('$control/wrapper').readAsLinesSync();
    expect(asked, hasLength(1));
    expect(asked.single, contains('--hold'));
    expect(asked.single, contains('--command scripts/models_full.sh'));
    expect(asked.single, isNot(contains('--class')));
    expect(calls(), [
      'a place=token-1 outer=1 class= args=full',
      'b place=token-1 outer=1 class= args=full',
    ]);
    final read = report(done);
    expect(read['waited_s'], greaterThanOrEqualTo(2));
    expect((read['env']! as Map)['share'], '7 cpus, 16384 MB');
  });

  test('in the file queue with one place the models take none and the run '
      'does not wait for itself', () async {
    final done = await run(
      environment: const {'SAQLUME_RUN_BIN': '', 'CHECK_SLOTS': '1'},
    ).timeout(const Duration(minutes: 1));
    expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
    expect(calls(), everyElement(contains('place= outer=1')));
  });

  test('an edit of one model: the other\'s worlds passed before', () async {
    await run();
    File('$repo/tool/a_model/Spec.tla').writeAsStringSync('---- x ----\n');
    await git(['add', '-A']);
    await git(['commit', '-q', '-m', 'edit a']);
    final done = await run();
    expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
    final models = report(done)['models']! as List;
    expect(
      [
        for (final each in models.cast<Map<String, Object?>>())
          '${each['name']} ran ${each['ran']} cached ${each['cached']}',
      ],
      ['a ran [one] cached []', 'b ran [] cached [one]'],
    );
    expect(result()['report'], contains('1 worlds run, 1 cached'));
  });

  test('a merge in the middle of the run: the report names the commit it '
      'began with', () async {
    final commit = await git(['rev-parse', 'HEAD']);
    mode('a', 'merge');
    final done = await run();
    expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
    expect(await git(['rev-parse', 'main']), isNot(commit));
    expect(report(done)['commit'], commit);
    expect(state()['checked'], commit);
  });

  test(
    'model runs paused: nothing, said so, and the memory as it was',
    () async {
      mode('a', 'code4');
      final done = await run();
      expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
      expect(result(), {
        'outcome': 'nothing',
        'report': 'model runs are paused (models-paused)',
      });
      expect(state(), isEmpty);
      expect(calls(), hasLength(1));
      await leftNothing();
    },
  );

  test('no java fails the run and runs no model', () async {
    final done = await run(environment: const {'NO_JAVA': '1'});
    expect(done.exitCode, 1);
    expect(done.stderr, contains('no java'));
    expect(calls(), isEmpty);
  });

  for (final sick in ['nofile', 'silent', 'code2']) {
    test(
      'a model that $sick fails the run, not red: no result, the memory '
      'as it was; the same commit fails twice, then waits for a new one',
      () async {
        mode('b', sick);
        final done = await run();
        expect(done.exitCode, 1, reason: '${done.stdout}${done.stderr}');
        expect(File(path('result')).existsSync(), isFalse);
        expect(state(), isEmpty);
        expect(report(done)['failure'], startsWith('b'));
        await leftNothing();

        final again = await run();
        expect(again.exitCode, 1, reason: '${again.stdout}${again.stderr}');
        final runs = calls().length;
        final third = await run();
        expect(third.exitCode, 0, reason: '${third.stdout}${third.stderr}');
        expect(result()['outcome'], 'nothing');
        expect(
          result()['report'],
          allOf(contains('could not be told twice'), contains('b')),
        );
        expect(calls(), hasLength(runs), reason: 'no model runs a third time');
        expect(state(), isEmpty);

        await git(['commit', '--allow-empty', '-q', '-m', 'next']);
        mode('b', 'ran');
        final next = await run();
        expect(next.exitCode, 0, reason: '${next.stdout}${next.stderr}');
        expect(result()['outcome'], 'nothing');
        await leftNothing();
      },
    );
  }

  for (final broken in ['died', 'refused']) {
    test('a world that $broken is red with that word, and the other worlds '
        'red with it reach the task (the night of 2026-12-16)', () async {
      mode('a', 'failed');
      mode('b', broken);
      final done = await run();
      expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
      expect(result()['outcome'], 'found');
      expect(
        result()['report'],
        'red: a/mutants/two (NoStranded), b/one ($broken); 1 run, 0 cached',
      );
      final read = report(done);
      expect(read.containsKey('failure'), isFalse);
      expect((read['red']! as List).map((each) => (each as Map)['key']), [
        'a/mutants/two',
        'b/one',
      ]);
      expect(
        state()['red'],
        containsPair('b/one', containsPair('property', broken)),
      );

      final again = await run();
      expect(again.exitCode, 0);
      expect(result()['outcome'], 'nothing', reason: 'told once per commit');
      expect(result()['report'], contains('still red: a/mutants/two, b/one'));
      await leftNothing();
    });
  }

  test('a world red is found: the report says it all, its output outlives '
      'the copy, and the next green heals it', () async {
    await run();
    final green = await git(['rev-parse', 'HEAD']);
    await git(['commit', '--allow-empty', '-q', '-m', 'break b']);
    final broken = await git(['rev-parse', 'HEAD']);
    mode('b', 'failed');
    final red = await run();
    expect(red.exitCode, 0, reason: '${red.stdout}${red.stderr}');
    expect(result(), {
      'outcome': 'found',
      'report': 'red: b/mutants/two (NoStranded); 1 run, 1 cached',
    });
    final read = report(red);
    expect(
      read.keys,
      containsAll(<String>[
        'commit',
        'green',
        'models',
        'red',
        'healed',
        'commits',
        'touching',
        'env',
        'started',
        'waited_s',
        'took_s',
      ]),
    );
    expect(read['commit'], broken);
    expect(read['green'], green);
    expect(read['commits'], ['${broken.substring(0, 7)} break b']);
    expect(read['touching'], {'a': <Object?>[], 'b': <Object?>[]});
    final b = (read['models']! as List).cast<Map<String, Object?>>().last;
    expect(b['failed'], ['mutants/two']);
    expect(b['ran'], ['one']);
    final redOne = (read['red']! as List).single as Map<String, Object?>;
    expect(redOne['key'], 'b/mutants/two');
    expect(redOne['property'], 'NoStranded');
    expect(File(redOne['out']! as String).readAsStringSync(), 'TLC: b broke\n');
    expect(state()['green'], green);
    expect(state()['checked'], broken);
    expect(state()['red'], {
      'b/mutants/two': {'property': 'NoStranded', 'since': broken},
    });
    await leftNothing();

    await git(['commit', '--allow-empty', '-q', '-m', 'fix b']);
    mode('b', 'ran');
    final healed = await run();
    expect(healed.exitCode, 0, reason: '${healed.stdout}${healed.stderr}');
    expect(result()['outcome'], 'found');
    expect(report(healed)['healed'], ['b/mutants/two']);
    expect(state()['red'], isEmpty);
  });

  test('the same red on a new commit wakes nobody: nothing, said so, the '
      'red kept since its commit (task 392)', () async {
    mode('b', 'failed');
    await run();
    expect(result()['outcome'], 'found');
    final first = await git(['rev-parse', 'HEAD']);
    await git(['commit', '--allow-empty', '-q', '-m', 'next']);
    final next = await git(['rev-parse', 'HEAD']);
    final again = await run();
    expect(again.exitCode, 0, reason: '${again.stdout}${again.stderr}');
    expect(result()['outcome'], 'nothing');
    expect(
      result()['report'],
      startsWith(
        'same red at ${next.substring(0, 7)} as at '
        '${first.substring(0, 7)}: b/mutants/two (NoStranded); ',
      ),
    );
    expect(state()['checked'], next);
    expect(state()['red'], {
      'b/mutants/two': {'property': 'NoStranded', 'since': first},
    });
    final read = report(again);
    expect(read['commit'], next);
    expect((read['red']! as List).map((each) => (each as Map)['key']), [
      'b/mutants/two',
    ]);
    expect(read['healed'], isEmpty);
    await leftNothing();
  });

  final changes = <String, (void Function(), String)>{
    'its property': (
      () => property('b', 'NoLeak'),
      'red: b/mutants/two (NoLeak); ',
    ),
    'a world red anew': (
      () => mode('a', 'failed'),
      'red: a/mutants/two (NoStranded), b/mutants/two (NoStranded); ',
    ),
    'a world green again': (
      () => mode('b', 'ran'),
      'green again: b/mutants/two',
    ),
  };
  for (final MapEntry(key: what, value: (change, said)) in changes.entries) {
    test('a red that changes by $what on a new commit is found (task '
        '392)', () async {
      mode('b', 'failed');
      if (what == 'a world green again') mode('a', 'failed');
      await run();
      expect(result()['outcome'], 'found');
      await git(['commit', '--allow-empty', '-q', '-m', 'next']);
      change();
      final again = await run();
      expect(again.exitCode, 0, reason: '${again.stdout}${again.stderr}');
      expect(result()['outcome'], 'found');
      expect(result()['report'], contains(said));
    });
  }

  test('a run going holds the others off', () async {
    final common = await git([
      'rev-parse',
      '--path-format=absolute',
      '--git-common-dir',
    ]);
    final lock = Directory('$common/models-full/lock')
      ..createSync(recursive: true);
    File('${lock.path}/pid').writeAsStringSync('$pid');
    final done = await run();
    expect(done.exitCode, 0);
    expect(result(), {
      'outcome': 'nothing',
      'report': 'another models_full run is going (pid $pid)',
    });
    expect(calls(), isEmpty);
  });
}

extension on File {
  void deleteIfExists() {
    if (existsSync()) deleteSync();
  }
}
