@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `tool/tla/model_check.sh` does not walk again a world of a TLA+ model that
/// passed on the same files (task 141). These cases stand a model of their
/// own in a repository of their own, with a script that checks a world by
/// saying so instead of running TLC, a `java` that says the version a case
/// asks for and a jar standing for TLC's, and ask which worlds a change runs
/// again.
void main() {
  final library = File('tool/tla/model_check.sh').absolute.path;
  late Directory root;
  late String model;
  late Map<String, String> base;

  void write(String path, String text) {
    File('$model/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  /// The worlds a run of `worlds` checked rather than skipped, after it
  /// exited `code`.
  Future<Set<String>> ran(
    List<String> worlds, {
    int code = 0,
    Map<String, String> environment = const {},
  }) async {
    final result = await Process.run(
      'bash',
      ['$model/check.sh', ...worlds],
      environment: {...base, ...environment},
    );
    expect(result.exitCode, code, reason: '${result.stdout}${result.stderr}');

    return {
      for (final line in (result.stdout as String).split('\n'))
        if (line.startsWith('ran ')) line.substring(4),
    };
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('model-check-');
    addTearDown(() => root.deleteSync(recursive: true));
    model = '${root.path}/toy_model';
    // A jar where the library looks for TLC's, and the library taking its
    // checksum for TLC's.
    final jar = File('${root.path}/lease_model/build/tla2tools.jar')
      ..createSync(recursive: true)
      ..writeAsStringSync('TLC\n');
    final sum = await Process.run('shasum', ['-a', '256', jar.path]);
    File('${root.path}/tla/model_check.sh')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        File(library).readAsStringSync().replaceFirst(
          RegExp('^TLC_SHA256=.*\$', multiLine: true),
          'TLC_SHA256=${(sum.stdout as String).split(' ').first}',
        ),
      );
    // Java as FAKE_JAVA says, or the file .java beside the model, failing
    // when it says fail.
    final bin = Directory('${root.path}/.bin')..createSync();
    // The machine as FAKE_CORES and FAKE_MEMORY say, and one that cannot
    // say when they are not set.
    // mktemp failing for a run's folder while FAIL_MKTEMP is set.
    final mktemp = (await Process.run('which', [
      'mktemp',
    ])).stdout.toString().trim();
    File('${bin.path}/mktemp').writeAsStringSync('''
#!/bin/bash
[[ -n "\${FAIL_MKTEMP:-}" && "\$*" == *copy.* ]] && exit 1
exec "$mktemp" "\$@"
''');
    await Process.run('chmod', ['+x', '${bin.path}/mktemp']);
    // stat as GNU's while FAKE_GNU_STAT is set: -f prints the file system's
    // status and fails, -c %a says the mode.
    final stat = (await Process.run('which', [
      'stat',
    ])).stdout.toString().trim();
    File('${bin.path}/stat').writeAsStringSync('''
#!/bin/bash
if [[ -n "\${FAKE_GNU_STAT:-}" ]]; then
  [[ "\$1" == -c ]] && exec python3 -c 'import os, sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "\$3"
  printf '  File: "%s"\\n    ID: 0 Namelen: 255 Type: apfs\\n' "\$3"
  exit 1
fi
exec "$stat" "\$@"
''');
    await Process.run('chmod', ['+x', '${bin.path}/stat']);
    for (final tool in ['sysctl', 'getconf']) {
      File('${bin.path}/$tool').writeAsStringSync(r'''
#!/bin/bash
case "$*" in
  *hw.ncpu* | *_NPROCESSORS_ONLN*) [[ -n "${FAKE_CORES:-}" ]] && echo "${FAKE_CORES}" ;;
  *hw.memsize*) [[ -n "${FAKE_MEMORY:-}" ]] && echo "${FAKE_MEMORY}" ;;
  *) false ;;
esac
''');
      await Process.run('chmod', ['+x', '${bin.path}/$tool']);
    }
    File('${bin.path}/java').writeAsStringSync(r'''
#!/bin/bash
version="${FAKE_JAVA:-$(cat "$(dirname "$0")/../.java" 2>/dev/null || echo 21)}"
[[ "${version}" == fail ]] && exit 1
[[ -n "${FAKE_JAVA_REFUSE:-}" && "$*" == *-Xmx* ]] && exit 1
if [[ "$*" == *PrintFlagsFinal* && -z "${FAKE_JAVA_NOFLAGS:-}" ]]; then
  heap=""
  if [[ -n "${FAKE_JAVA_HEAP:-}" && -n "${_JAVA_OPTIONS:-}" ]]; then
    heap="${FAKE_JAVA_HEAP}"
  elif [[ "$*" =~ -Xmx([0-9]+)m ]]; then
    align="${FAKE_JAVA_ALIGN:-1048576}"
    heap=$(((BASH_REMATCH[1] * 1048576 + align - 1) / align * align))
  fi
  [[ -n "${heap}" ]] && echo "   size_t MaxHeapSize = ${heap} {product} {command line}"
fi
echo "Picked up JAVA_TOOL_OPTIONS: -Dfile.encoding=UTF-8" >&2
echo "openjdk version \"${version}\"" >&2
''');
    await Process.run('chmod', ['+x', '${bin.path}/java']);
    base = {
      'LIB': '${root.path}/tla/model_check.sh',
      'PATH': '${bin.path}:${Platform.environment['PATH']}',
      // The machine's memory only as the cases say, on Linux too.
      'MODEL_MEMINFO': '${root.path}/.meminfo',
      // Nor the settings of the machine that runs the cases.
      'MODEL_JOBS': '',
      '_JAVA_OPTIONS': '',
      'JAVA_TOOL_OPTIONS': '',
      'JDK_JAVA_OPTIONS': '',
    };
    // A world fails while a file .fail-<world> stands beside the model, out of
    // what any world reads. As fixed runs, DO changes: live, the model's
    // traces.jsonl; own, the one of the copy it runs on; script, the model's
    // script; java, the version Java says; jar, TLC's jar. What other runs
    // besides TLC is TOOL.
    write('check.sh', r'''
#!/bin/bash
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "${HERE}" || exit 2
source "${LIB}"
# KILLS: every kill of the run goes to .kills beside the model. AGAIN
# (TERM or CONT): a moment after its first kill with that signal the run
# sends itself an INT, a second signal in the middle of stopping: after a
# CONT the job it woke is gone, and its waits are left to launchd.
if [[ -n "${KILLS:-}${AGAIN:-}" ]]; then
  kill() {
    local code
    echo "$*" >>"${HERE}/../.kills"
    builtin kill "$@"
    code=$?
    if [[ -n "${AGAIN:-}" && "$1" == "-${AGAIN}" ]]; then
      AGAIN=""
      sleep 0.3
      builtin kill -INT $$
    fi
    # What kill said: kill -0 asks whether a group is empty.
    return "${code}"
  }
fi
# Each pass written down goes to .records with whether its writer was the
# run itself or a process under it.
_model_record_real="$(declare -f _model_record)"
eval "${_model_record_real/_model_record/_model_record_real}"
_model_record() {
  if [[ "$(sh -c 'echo $PPID')" == $$ ]]; then
    echo "run $1" >>"${HERE}/../.records"
  else
    echo "job $1" >>"${HERE}/../.records"
  fi
  _model_record_real "$@"
}
# HOLD: a job waits after writing its code, to be killed there.
_model_job_done() {
  if [[ -n "${HOLD:-}" ]]; then
    sh -c 'echo "$1 $PPID"' sh "$1" >>"${HERE}/../.held"
    sleep 30
  fi
  return 0
}
model_begin "${HERE}" "$@"
set -- ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}
check_world() {
  echo "ran $1"
  echo "said $1" >&2
  # SLOW: seconds a world takes, fixed three times as long; each start and
  # end goes to .journal beside the model, and each wait's pid to .pids.
  # SPAWN: the world forks one wait after another, each writing its pid.
  if [[ -n "${SPAWN:-}" ]]; then
    for i in $(seq 300); do
      sh -c 'echo $$ >>"$1"; exec sleep 30' sh "${HERE}/../.pids" &
      sleep 0.02
    done
  fi
  # DEAF: the world and what it starts ignore TERM.
  [[ "${DEAF:-}" == 1 || "${DEAF:-}" == "$1" ]] && trap '' TERM
  if [[ -n "${SLOW:-}" ]]; then
    # The job's own pid: the parent of a process it starts.
    sh -c 'echo "$1 $PPID"' sh "$1" >>"${HERE}/../.jobs"
    echo "start $1" >>"${HERE}/../.journal"
    # LINGER: the wait takes half a second to end after a TERM. Its pid is
    # written once the trap is set: a case sends TERM as soon as it reads
    # the pids, and under load one came before the trap.
    if [[ -n "${LINGER:-}" ]]; then
      sh -c 'trap "sleep 0.5; echo \$\$ >>\"\$1.gone\"; exit 0" TERM; echo $$ >>"$1"; sleep "$2" & wait' \
        sh "${HERE}/../.pids" \
        "$([[ "$1" == fixed ]] && echo "$((SLOW * 3))" || echo "${SLOW}")"
    else
      sh -c 'echo $$ >>"$1"; exec sleep "$2"' sh "${HERE}/../.pids" \
        "$([[ "$1" == fixed ]] && echo "$((SLOW * 3))" || echo "${SLOW}")"
    fi
    echo "end $1" >>"${HERE}/../.journal"
  fi
  [[ -f "${JAR}" ]] || return 1
  cat ./*.tla >/dev/null || return 1
  if [[ "$1" == fixed ]]; then
    case "${DO:-}" in
      live) echo touched >>"${HERE}/traces.jsonl" ;;
      own) echo touched >>traces.jsonl ;;
      script) echo "# edited" >>"${HERE}/check.sh" ;;
      java) echo 17 >"${HERE}/../.java" ;;
      jar) echo other >"${HERE}/../lease_model/build/tla2tools.jar" ;;
    esac
  fi
  [[ ! -e "${HERE}/../.fail-${1//\//-}" ]]
}
world_tools() {
  [[ "$1" == other ]] && echo "${TOOL:-a}"
  return 0
}
world_inputs() {
  case "$1" in
    other) printf '%s\n' Other.tla other.cfg ;;
    mutants/*) printf '%s\n' MC.tla fixed.cfg "$1.mutant" ;;
    *) printf '%s\n' MC.tla "$1.cfg" ;;
  esac
}
# TIERS: fixed and other are the fast tier, the full adds mutants/flip.
if [[ -n "${TIERS:-}" ]]; then
  FAST_WORLDS=(fixed other)
  FULL_WORLDS=("${FAST_WORLDS[@]}" mutants/flip)
  model_tier_configs "$@"
  set -- "${CONFIGS[@]}"
fi
if [[ -n "${JOBS:-}" ]]; then
  model_run_worlds_jobs "$@" && model_tier_say && echo "all checks passed"
else
  model_run_worlds "$@" && model_tier_say && echo "all checks passed"
fi
''');
    write('MC.tla', '---- MODULE MC ----\nEXTENDS Core\n');
    write('Core.tla', '---- MODULE Core ----\n');
    write('Other.tla', '---- MODULE Other ----\n');
    write('fixed.cfg', 'INVARIANT Safe\n');
    write('other.cfg', 'INVARIANT Safe\n');
    write('mutants/flip.mutant', 'in: Next\n');
    write('traces.jsonl', '{}\n');
    write('README.md', '# Toy\n');
    // Nothing committed: the fingerprint reads the working tree.
    final result = await Process.run('git', [
      'init',
      '-q',
    ], workingDirectory: root.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  const all = ['fixed', 'other', 'mutants/flip'];

  test('a world that passed is not run again, and the run says when', () async {
    expect(await ran(all), all.toSet());
    final result = await Process.run('bash', [
      '$model/check.sh',
      'fixed',
    ], environment: base);
    expect(
      result.stdout,
      matches(
        RegExp(
          r'^fixed: passed before on the same code, not run: '
          r'\d{4}-\d\d-\d\dT\d\d:\d\d \S+\nall checks passed\n$',
        ),
      ),
    );
    expect(
      File('${root.path}/.git/model-passed').readAsLinesSync(),
      hasLength(3),
    );
  });

  test('a run refuses while the models are paused, and runs with '
      'MODEL_PAUSE_IGNORE', () async {
    File('${root.path}/.git/models-paused')
        .writeAsStringSync('the owner stopped them (epic 138)\n');
    final result = await Process.run('bash', [
      '$model/check.sh',
      'fixed',
    ], environment: base);
    expect(result.exitCode, 4, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, isEmpty, reason: 'no world ran');
    expect(result.stderr, contains('model runs are paused'));
    expect(result.stderr, contains('the owner stopped them (epic 138)'));
    expect(await ran(['fixed'], environment: {'MODEL_PAUSE_IGNORE': '1'}), {
      'fixed',
    });
  });

  test('a change runs again the worlds that read it, and only them', () async {
    final changes = <String, (void Function(), Set<String>)>{
      'its root module': (
        () => write('MC.tla', '---- MODULE MC ----\nEXTENDS Core\nY == 2\n'),
        {'fixed', 'mutants/flip'},
      ),
      'a module its root extends': (
        () => write('Core.tla', '---- MODULE Core ----\nX == 1\n'),
        {'fixed', 'mutants/flip'},
      ),
      'its own .cfg': (() => write('other.cfg', 'INVARIANT Live\n'), {'other'}),
      'its mutant': (
        () => write('mutants/flip.mutant', 'in: Init\n'),
        {'mutants/flip'},
      ),
      'a file no world owns': (
        () => write('traces.jsonl', '[]\n'),
        all.toSet(),
      ),
      'a new file no world owns': (
        () => write('trace.py', 'print()\n'),
        all.toSet(),
      ),
      'the model\'s script': (
        () => write(
          'check.sh',
          '${File('$model/check.sh').readAsStringSync()}# edit\n',
        ),
        all.toSet(),
      ),
      'what the models share': (
        () =>
            File('${root.path}/tla/model_check.sh')
                .writeAsStringSync('# edit\n', mode: FileMode.append),
        all.toSet(),
      ),
      'a document': (() => write('README.md', '# Toy model\n'), <String>{}),
      'what TLC left in build/': (
        () => write('build/fixed.out', 'states\n'),
        <String>{},
      ),
      'a module no world reads': (
        () => write('Spare.tla', '---- MODULE Spare ----\n'),
        <String>{},
      ),
    };
    for (final MapEntry(key: what, value: (change, worlds))
        in changes.entries) {
      await ran(all);
      change();
      expect(await ran(all), worlds, reason: what);
    }
  });

  test('a world that failed is run again', () async {
    File('${root.path}/.fail-other').createSync();
    expect(await ran(all, code: 1), all.toSet());
    expect(await ran(all, code: 1), {'other'});
    File('${root.path}/.fail-other').deleteSync();
    expect(await ran(all), {'other'});
    expect(await ran(all), <String>{});
  });

  test('--fresh runs every world and writes what passed', () async {
    expect(await ran(all), all.toSet());
    expect(await ran(['--fresh', ...all]), all.toSet());
    expect(await ran(all), <String>{});
    expect(
      File('${root.path}/.git/model-passed').readAsLinesSync(),
      hasLength(6),
    );
  });

  test('a run that writes traces or counterexamples records nothing', () async {
    for (final variable in ['WRITE_TRACES', 'WRITE_COUNTEREXAMPLES']) {
      expect(await ran(all, environment: {variable: '1'}), all.toSet());
      expect(File('${root.path}/.git/model-passed').existsSync(), isFalse);
    }
    expect(await ran(all), all.toSet());
    expect(await ran(all, environment: {'WRITE_TRACES': '1'}), all.toSet());
  });

  test('a world whose files cannot be had runs', () async {
    File('$model/MC.tla').deleteSync();
    expect(await ran(all), all.toSet());
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test('a model out of git runs every world', () async {
    Directory('${root.path}/.git').deleteSync(recursive: true);
    expect(
      await ran(all, environment: {'GIT_CEILING_DIRECTORIES': root.path}),
      all.toSet(),
    );
    expect(
      await ran(all, environment: {'GIT_CEILING_DIRECTORIES': root.path}),
      all.toSet(),
    );
  });

  test('a file is hashed as it is on disk, whatever git makes of it', () async {
    await Process.run('git', [
      'config',
      'core.autocrlf',
      'input',
    ], workingDirectory: root.path);
    expect(await ran(all), all.toSet());
    write('fixed.cfg', 'INVARIANT Safe\r\n');
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test('another Java runs every world again, and none says nothing', () async {
    expect(await ran(all), all.toSet());
    expect(await ran(all, environment: {'FAKE_JAVA': '17'}), all.toSet());
    expect(await ran(all, environment: {'FAKE_JAVA': '17'}), <String>{});
    for (var i = 0; i < 2; i++) {
      expect(await ran(all, environment: {'FAKE_JAVA': 'fail'}), all.toSet());
    }
  });

  test('a world runs on a copy of its files made before it', () async {
    expect(await ran(['other']), {'other'});
    // other sees what changed as fixed ran; fixed ran on what it was before.
    expect(await ran(['fixed', 'other'], environment: {'DO': 'live'}), {
      'fixed',
      'other',
    });
    write('traces.jsonl', '{}\n');
    expect(await ran(all), {'mutants/flip'});
  });

  test('a world that changes its own files is not written down', () async {
    expect(await ran(['fixed'], environment: {'DO': 'own'}), {'fixed'});
    expect(await ran(['fixed']), {'fixed'});
    expect(File('$model/traces.jsonl').readAsStringSync(), '{}\n');
  });

  test('a script changed as the run goes writes nothing more down', () async {
    expect(await ran(['fixed', 'other'], environment: {'DO': 'script'}), {
      'fixed',
      'other',
    });
    expect(await ran(all), all.toSet());
  });

  test('Java changed as the run goes is the next world\'s', () async {
    expect(await ran(['other']), {'other'});
    expect(await ran(['fixed', 'other'], environment: {'DO': 'java'}), {
      'fixed',
      'other',
    });
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test(
    'a world runs on TLC\'s jar, and another jar writes nothing down',
    () async {
      expect(await ran(['other']), {'other'});
      expect(await ran(['fixed', 'other'], environment: {'DO': 'jar'}), {
        'fixed',
        'other',
      });
      expect(await ran(['other']), {'other'});
    },
  );

  test('what else a world runs is its own', () async {
    expect(await ran(all), all.toSet());
    expect(await ran(all, environment: {'TOOL': 'b'}), {'other'});
  });

  test('a module standing in for a standard one counts for all', () async {
    expect(await ran(all), all.toSet());
    write('sequences.tla', '---- MODULE Sequences ----\n');
    expect(await ran(all), all.toSet());
    write('sequences.tla', '---- MODULE Sequences ----\nX == 1\n');
    expect(await ran(all), all.toSet());
  });

  test('a module is found whatever the case of its file name', () async {
    File('$model/Core.tla').deleteSync();
    write('core.tla', '---- MODULE Core ----\n');
    expect(await ran(all), all.toSet());
    write('core.tla', '---- MODULE Core ----\nX == 1\n');
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test('a file with a space in its name is one file', () async {
    write('README.md fixed.cfg', 'INVARIANT Safe\n');
    expect(await ran(['README.md fixed']), {'README.md fixed'});
    write('README.md fixed.cfg', 'INVARIANT Live\n');
    expect(await ran(['README.md fixed']), {'README.md fixed'});
  });

  test('a file git ignores is read, Python\'s cache is not', () async {
    File('${root.path}/.gitignore').writeAsStringSync('*.pyc\n');
    expect(await ran(all), all.toSet());
    write('json.pyc', '');
    expect(await ran(all), all.toSet());
    write('__pycache__/trace.cpython-313.pyc', '');
    expect(await ran(all), <String>{});
  });

  test('Java options that read a file take and write no pass', () async {
    final file = File('${root.path}/.java-args-file')
      ..writeAsStringSync('--limit-modules java.se\n');
    expect(await ran(['fixed']), {'fixed'});
    for (final java in [
      {'JDK_JAVA_OPTIONS': '@${file.path}'},
      {'JDK_JAVA_OPTIONS': '"@${file.path}"'},
      {'JDK_JAVA_OPTIONS': '@../.java-args-file'},
      {'_JAVA_OPTIONS': '-XX:VMOptionsFile=${file.path}'},
      {'JAVA_TOOL_OPTIONS': '-XX:Flags=${file.path}'},
      // Java joins a word's quoted pieces.
      {'_JAVA_OPTIONS': '-XX:VMOpt"ions"File=${file.path}'},
    ]) {
      // A pass written without them stands, and is not taken with them.
      expect(await ran(['fixed']), <String>{}, reason: '$java');
      expect(await ran(all, environment: java), all.toSet(), reason: '$java');
      expect(await ran(all, environment: java), all.toSet(), reason: '$java');
    }
  });

  test('a run without HOME runs', () async {
    final result = await Process.run('env', [
      '-u',
      'HOME',
      'bash',
      '$model/check.sh',
      'fixed',
    ], environment: base);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, contains('ran fixed'));
  });

  test('a run called by a relative path skips what passed', () async {
    Future<String> run() async {
      final result = await Process.run(
        'bash',
        ['toy_model/check.sh', 'fixed'],
        workingDirectory: root.path,
        environment: base,
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');

      return result.stdout as String;
    }

    expect(await run(), contains('ran fixed'));
    expect(await run(), contains('fixed: passed before on the same code'));
  });

  test('a link out of the model folder is read as what it points at', () async {
    File('${root.path}/shared/Core.tla')
      ..createSync(recursive: true)
      ..writeAsStringSync('---- MODULE Core ----\n');
    File('$model/Core.tla').deleteSync();
    Link('$model/Core.tla').createSync('../shared/Core.tla');
    expect(await ran(all), all.toSet());
    File('${root.path}/shared/Core.tla').writeAsStringSync('X == 1\n');
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test('copies go after each world, and those of a dead run', () async {
    // A run that died, and one going on: this one.
    final dead = File('$model/build/copy.999999.jar')
      ..createSync(recursive: true);
    Directory('$model/build/copy.999999').createSync();
    final live = Directory('$model/build/copy.$pid')..createSync();
    expect(await ran(all), all.toSet());
    expect(dead.existsSync(), isFalse);
    expect(Directory('$model/build/copy.999999').existsSync(), isFalse);
    expect(live.existsSync(), isTrue);
    live.deleteSync();
    expect(Directory('$model/build').listSync(), isEmpty);
  });

  group('several worlds at once', () {
    // A machine of 36 GiB, which has room for six.
    const jobs = {'JOBS': '1', 'MODEL_JOBS': '3', 'FAKE_MEMORY': '38654705664'};

    Future<ProcessResult> run(
      List<String> worlds, [
      Map<String, String> environment = const {},
    ]) => Process.run(
      'bash',
      ['$model/check.sh', ...worlds],
      environment: {...base, ...jobs, ...environment},
    );

    test('go at once and print in the order of the worlds', () async {
      final result = await run(all, {'SLOW': '1'});
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final journal = File('${root.path}/.journal').readAsLinesSync();
      expect(journal.take(3), everyElement(startsWith('start ')));
      expect(journal.last, 'end fixed');
      expect(
        (result.stdout as String)
            .split('\n')
            .where((line) => line.startsWith('ran ')),
        ['ran fixed', 'ran other', 'ran mutants/flip'],
      );
      expect(result.stdout, endsWith('all checks passed\n'));
      expect(result.stdout, isNot(contains('said ')));
      expect((result.stderr as String).trim().split('\n'), [
        'said fixed',
        'said other',
        'said mutants/flip',
      ]);
      expect(
        File('${root.path}/.git/model-passed').readAsLinesSync(),
        hasLength(3),
      );
    });

    test('a world that failed is not written down', () async {
      File('${root.path}/.fail-other').createSync();
      final result = await run(all);
      expect(result.exitCode, 1);
      expect(result.stdout, isNot(contains('all checks passed')));
      expect(await ran(all, code: 1), {'other'});
    });

    test('a world that passed before says so in its place', () async {
      expect(await ran(['other']), {'other'});
      final result = await run(all);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final lines = (result.stdout as String).trim().split('\n');
      expect(lines, hasLength(4));
      expect(lines[0], 'ran fixed');
      expect(lines[1], startsWith('other: passed before on the same code'));
      expect(lines[2], 'ran mutants/flip');
    });

    test('one at a time prints what model_run_worlds prints', () async {
      final one = await run(all, {'MODEL_JOBS': '1'});
      File('${root.path}/.git/model-passed').deleteSync();
      final plain = await Process.run('bash', [
        '$model/check.sh',
        ...all,
      ], environment: base);
      expect(one.stdout, plain.stdout);
      expect(one.exitCode, plain.exitCode);
    });

    /// Sends TERM to a run of `worlds` once `waits` of them are waiting, or
    /// `after` it started, and asks that nothing of it lives on.
    Future<void> stopped(
      List<String> worlds,
      Map<String, String> environment, {
      int waits = 0,
      Duration after = Duration.zero,
      Duration? again,
      String? killJob,
    }) async {
      final pids = File('${root.path}/.pids');
      if (pids.existsSync()) pids.deleteSync();
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...worlds],
        environment: {...base, ...jobs, 'SLOW': '30', ...environment},
      );
      await Future<void>.delayed(after);
      for (var i = 0; i < 100 && waits > 0; i++) {
        if (pids.existsSync() && pids.readAsLinesSync().length >= waits) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (waits > 0) expect(pids.readAsLinesSync(), hasLength(waits));
      if (killJob != null) {
        // Its shell only: what it started is left to the run.
        final job = File('${root.path}/.jobs')
            .readAsLinesSync()
            .lastWhere((line) => line.startsWith('$killJob '))
            .split(' ')
            .last;
        await Process.run('kill', ['-KILL', job]);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      process.kill(ProcessSignal.sigterm);
      if (again != null) {
        await Future<void>.delayed(again);
        process.kill(ProcessSignal.sigint);
      }
      // Before its trap is set the run has started no world: TERM ends it
      // as any process.
      expect(
        await process.exitCode,
        after == Duration.zero ? 130 : anyOf(130, -15),
      );
      // A wait that started after TERM writes its pid too.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      for (final pid
          in pids.existsSync() ? pids.readAsLinesSync() : <String>[]) {
        final alive = await Process.run('kill', ['-0', pid]);
        if (alive.exitCode == 0) await Process.run('kill', [pid]);
        expect(alive.exitCode, isNot(0), reason: 'pid $pid lives on');
      }
      final build = Directory('$model/build');
      expect(
        (build.existsSync() ? build.listSync() : <FileSystemEntity>[])
            .map((entry) => entry.path.split('/').last)
            .where((name) => name.startsWith('copy.')),
        isEmpty,
      );
    }

    test('TERM stops every world and takes its copies away', () async {
      await stopped(all, {}, waits: 3);
    });

    test('the run ends after what it started, not before', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '30', 'LINGER': '1'},
      );
      final pids = File('${root.path}/.pids');
      for (var i = 0; i < 100; i++) {
        if (pids.existsSync() && pids.readAsLinesSync().length >= 3) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final waits = pids.readAsLinesSync();
      expect(waits, hasLength(3));
      process.kill(ProcessSignal.sigterm);
      expect(await process.exitCode, 130);
      // No delay: what the run started is gone as it exits.
      for (final pid in waits) {
        final alive = await Process.run('kill', ['-0', pid]);
        if (alive.exitCode == 0) await Process.run('kill', ['-KILL', pid]);
        expect(alive.exitCode, isNot(0), reason: 'pid $pid outlived the run');
      }
      // And it ended on its own, given time, not by a KILL straight away.
      expect(
        File('${root.path}/.pids.gone').readAsLinesSync().toSet(),
        waits.toSet(),
      );
    });

    test('a dead job whose group emptied gets no signal at a stop', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '30', 'KILLS': '1'},
      );
      final pids = File('${root.path}/.pids');
      for (var i = 0; i < 100; i++) {
        if (pids.existsSync() && pids.readAsLinesSync().length >= 3) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final other = File('${root.path}/.jobs')
          .readAsLinesSync()
          .lastWhere((line) => line.startsWith('other '))
          .split(' ')
          .last;
      // other's job and all in its group gone; fixed still holds the print.
      final group = await Process.run('pgrep', ['-g', other]);
      await Process.run('kill', ['-KILL', other]);
      for (final pid in (group.stdout as String).trim().split('\n')) {
        if (pid.isNotEmpty) await Process.run('kill', ['-KILL', pid]);
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
      process.kill(ProcessSignal.sigterm);
      expect(await process.exitCode, 130);
      final kills = File('${root.path}/.kills')
          .readAsLinesSync()
          .where((kill) => !kill.startsWith('-0 '));
      expect(kills, isNot(contains(endsWith(' -$other'))));
      for (final pid in pids.readAsLinesSync()) {
        final alive = await Process.run('kill', ['-0', pid]);
        if (alive.exitCode == 0) await Process.run('kill', ['-KILL', pid]);
      }
    });

    test('TERM stops what a later job started after its shell died', () async {
      // other's shell dies while fixed, ahead of it, holds the print.
      await stopped(all, {}, waits: 3, killJob: 'other');
    });

    test('the run waits for what a dead job left as it takes it off', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', 'fixed'],
        environment: {...base, ...jobs, 'SLOW': '30', 'LINGER': '1'},
      );
      final pids = File('${root.path}/.pids');
      for (var i = 0; i < 100; i++) {
        if (pids.existsSync() && pids.readAsLinesSync().isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final wait = pids.readAsLinesSync().single;
      final job = File('${root.path}/.jobs')
          .readAsLinesSync()
          .single
          .split(' ')
          .last;
      await Process.run('kill', ['-KILL', job]);
      expect(await process.exitCode, 1);
      final alive = await Process.run('kill', ['-0', wait]);
      if (alive.exitCode == 0) await Process.run('kill', ['-KILL', wait]);
      expect(alive.exitCode, isNot(0), reason: 'pid $wait outlived the run');
    });

    test('a world that ignores TERM is KILLed after ten seconds', () async {
      final watch = Stopwatch()..start();
      await stopped(['fixed', 'other'], {'DEAF': '1'}, waits: 2);
      expect(watch.elapsed, lessThan(const Duration(seconds: 40)));
    });

    test('a group gone empty gets no KILL meant for another', () async {
      // other's world ends on TERM, fixed's ignores it for ten seconds.
      await stopped(
        ['fixed', 'other'],
        {'DEAF': 'fixed', 'KILLS': '1'},
        waits: 2,
      );
      final other = File('${root.path}/.jobs')
          .readAsLinesSync()
          .lastWhere((line) => line.startsWith('other '))
          .split(' ')
          .last;
      final fixed = File('${root.path}/.jobs')
          .readAsLinesSync()
          .lastWhere((line) => line.startsWith('fixed '))
          .split(' ')
          .last;
      final kills = File('${root.path}/.kills').readAsLinesSync();
      expect(kills, contains('-KILL -- -$fixed'));
      expect(kills, isNot(contains('-KILL -- -$other')));
    });

    test('TERM stops what a job started after its shell died', () async {
      await stopped(all, {}, waits: 3, killJob: 'fixed');
    });

    test('TERM stops a run one at a time, and a run of one world', () async {
      await stopped(all, {'MODEL_JOBS': '1'}, waits: 1);
      await stopped(['other'], {}, waits: 1);
    });

    test('INT on top of TERM leaves nothing stopped', () async {
      // The INT comes as the run sends its TERMs, and as it sends its CONTs.
      for (final again in ['TERM', 'CONT']) {
        // stopped asks that each of the run's waits is gone: a stopped one
        // is alive.
        await stopped(['fixed', 'other'], {'AGAIN': again}, waits: 2);
      }
    });

    test('TERM as the worlds start leaves nothing either', () async {
      for (final ms in [150, 300, 450, 600, 750]) {
        await stopped(all, {}, after: Duration(milliseconds: ms));
      }
    });

    test('TERM stops a world that forks as it stops', () async {
      await stopped(
        ['fixed', 'other'],
        {'SPAWN': '1', 'SLOW': '0'},
        after: const Duration(milliseconds: 1500),
      );
    });

    test('TERM leaves alone a job that is done and not printed', () async {
      // other is done after two seconds, fixed holds the print for six.
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '2', 'KILLS': '1'},
      );
      // Done: other's code written (it is the second world), and a moment
      // for the run to take it off.
      var done = false;
      for (var i = 0; i < 100 && !done; i++) {
        final build = Directory('$model/build');
        if (build.existsSync()) {
          done = build
              .listSync(recursive: true)
              .any(
                (entry) =>
                    entry.path.endsWith('/world.1.code') &&
                    File(entry.path).readAsStringSync().trim().isNotEmpty,
              );
        }
        if (!done) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      expect(done, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      process.kill(ProcessSignal.sigterm);
      expect(await process.exitCode, 130);
      final other = File('${root.path}/.jobs')
          .readAsLinesSync()
          .firstWhere((line) => line.startsWith('other '))
          .split(' ')
          .last;
      final kills = File('${root.path}/.kills').readAsLinesSync();
      expect(kills, contains(startsWith('-STOP ')));
      // The job's pid or its group, -pid, anywhere among a kill's words; a
      // kill -0 only asks whether anyone is there, and sends nothing.
      for (final kill in kills.where((kill) => !kill.startsWith('-0 '))) {
        expect(
          kill.split(' ').map((word) => word.replaceFirst(RegExp('^-'), '')),
          isNot(contains(other)),
          reason: kill,
        );
      }
    });

    test('the passes file keeps its mode as it is cut', () async {
      final passed = File('${root.path}/.git/model-passed');
      for (final (mode, umask, gnu) in [
        (0x1b4, '077', ''),
        (0x180, '022', ''),
        (0x1b4, '077', '1'),
      ]) {
        passed.writeAsStringSync(
          List.generate(2001, (i) => 'toy_model old$i x when where\n').join(),
        );
        await Process.run('chmod', [mode.toRadixString(8), passed.path]);
        final result = await Process.run(
          'bash',
          [
            '-c',
            'umask $umask; exec bash "\$@"',
            'bash',
            '$model/check.sh',
            '--fresh',
            ...all,
          ],
          environment: {...base, ...jobs, 'FAKE_GNU_STAT': gnu},
        );
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect(
          passed.readAsLinesSync().length,
          lessThan(1010),
          reason: 'GNU stat: $gnu',
        );
        expect(passed.statSync().mode & 0x1ff, mode, reason: 'umask $umask');
        expect(
          Directory('${root.path}/.git').listSync().map((e) => e.path),
          everyElement(isNot(contains('model-passed.'))),
        );
      }
    });

    test(
      'files a dead run left under the same pid are not this run\'s',
      () async {
        // The run is the shell that writes them: exec keeps its pid. A code 0
        // of fixed's number stands ready, and fixed's job is killed.
        final process = await Process.start(
          'bash',
          [
            '-c',
            r'mkdir -p "$1/build"; echo 0 >"$1/build/copy.$$.0.code"; '
                r'touch "$1/build/copy.$$.0.log"; shift; exec bash "$@"',
            'bash',
            model,
            '$model/check.sh',
            'fixed',
            'other',
          ],
          environment: {...base, ...jobs, 'SLOW': '1'},
        );
        final jobFile = File('${root.path}/.jobs');
        for (var i = 0; i < 100; i++) {
          if (jobFile.existsSync() &&
              jobFile.readAsLinesSync().any((l) => l.startsWith('fixed '))) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final job = jobFile
            .readAsLinesSync()
            .firstWhere((line) => line.startsWith('fixed '))
            .split(' ')
            .last;
        final waits = await Process.run('pgrep', ['-P', job]);
        await Process.run('kill', ['-KILL', job]);
        for (final wait in (waits.stdout as String).trim().split('\n')) {
          if (wait.isNotEmpty) await Process.run('kill', [wait]);
        }
        final stdout = await process.stdout
            .transform(systemEncoding.decoder)
            .join();
        expect(await process.exitCode, 1, reason: stdout);
        expect(stdout, contains('fixed: its run died'));
        expect(stdout, isNot(contains('all checks passed')));
      },
    );

    test('the run writes the passes down, never a job', () async {
      final result = await Process.run(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(File('${root.path}/.records').readAsLinesSync(), [
        'run fixed',
        'run other',
        'run mutants/flip',
      ]);
    });

    test('no folder for the run, no world runs', () async {
      final result = await Process.run(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'FAIL_MKTEMP': '1'},
      );
      expect(result.exitCode, 1);
      expect(result.stdout, isNot(contains('ran ')));
      expect(result.stderr, contains('cannot make a folder for the run'));
    });

    test('a folder a dead run left under the same pid goes', () async {
      final result = await Process.run(
        'bash',
        [
          '-c',
          r'mkdir -p "$1/build/copy.$$.abcdef"; shift; exec bash "$@"',
          'bash',
          model,
          '$model/check.sh',
          ...all,
        ],
        environment: {...base, ...jobs},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(Directory('$model/build').listSync(), isEmpty);
    });

    test('a world killed from outside fails', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '2'},
      );
      final pids = File('${root.path}/.pids');
      for (var i = 0; i < 100; i++) {
        if (pids.existsSync() && pids.readAsLinesSync().isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      // The job that waits: the parent of the first wait.
      final wait = pids.readAsLinesSync().first;
      final parent = await Process.run('ps', ['-o', 'ppid=', '-p', wait]);
      await Process.run('kill', ['-KILL', (parent.stdout as String).trim()]);
      final stdout = await process.stdout
          .transform(systemEncoding.decoder)
          .join();
      expect(await process.exitCode, 1);
      expect(stdout, contains('its run died'));
      expect(stdout, isNot(contains('all checks passed')));
      // What the killed job started, the run ended.
      final alive = await Process.run('kill', ['-0', wait]);
      if (alive.exitCode == 0) await Process.run('kill', [wait]);
      expect(alive.exitCode, isNot(0), reason: 'pid $wait lives on');
    });

    test('a job killed after its code is not written down', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', 'fixed', 'other'],
        environment: {...base, ...jobs, 'HOLD': '1'},
      );
      // fixed's code written, its job held: kill it there.
      File? code;
      for (var i = 0; i < 100 && code == null; i++) {
        final build = Directory('$model/build');
        if (build.existsSync()) {
          for (final entry in build.listSync(recursive: true)) {
            if (entry.path.endsWith('/world.0.code') &&
                File(entry.path).readAsStringSync().trim() == '0') {
              code = File(entry.path);
            }
          }
        }
        if (code == null) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      expect(code, isNotNull);
      Future<String> held(String world) async {
        final file = File('${root.path}/.held');
        for (var i = 0; i < 100; i++) {
          if (file.existsSync()) {
            for (final line in file.readAsLinesSync()) {
              if (line.startsWith('$world ')) return line.split(' ').last;
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        fail('no job of $world held');
      }

      await Process.run('kill', ['-KILL', await held('fixed')]);
      // other goes on.
      await Process.run('pkill', ['-P', await held('other'), 'sleep']);
      final stdout = await process.stdout
          .transform(systemEncoding.decoder)
          .join();
      expect(await process.exitCode, 1, reason: stdout);
      expect(stdout, contains('fixed: its run died'));
      final passed = File('${root.path}/.git/model-passed');
      expect(
        passed.existsSync() ? passed.readAsLinesSync() : <String>[],
        isNot(contains(startsWith('toy_model fixed '))),
      );
      expect(await ran(['fixed']), {'fixed'});
    });

    test('the copies of a run alive under another user stay', () async {
      // launchd's pid: alive, and kill -0 says no to anyone but root.
      final theirs = Directory('$model/build/copy.1.abcdef')
        ..createSync(recursive: true);
      expect(
        (await Process.run(
          'bash',
          ['$model/check.sh', ...all],
          environment: {...base, ...jobs},
        )).exitCode,
        0,
      );
      expect(theirs.existsSync(), isTrue);
      theirs.deleteSync();
    });

    test('a world whose files went after it was taken off ends', () async {
      // other is done and taken off while fixed holds the print; then its
      // files go from under the run.
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '2'},
      );
      File? code;
      for (var i = 0; i < 100 && code == null; i++) {
        final build = Directory('$model/build');
        if (build.existsSync()) {
          for (final entry in build.listSync(recursive: true)) {
            if (entry.path.endsWith('/world.1.code') &&
                File(entry.path).readAsStringSync().trim().isNotEmpty) {
              code = File(entry.path);
            }
          }
        }
        if (code == null) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      expect(code, isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      code!.deleteSync();
      final exit = await process.exitCode.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      expect(exit, 0);
    });

    test('copies a dead run left go first', () async {
      final dead = Directory('$model/build/copy.999999.4')
        ..createSync(recursive: true);
      File('$model/build/copy.999999.4.log').createSync();
      expect(
        (await Process.run(
          'bash',
          ['$model/check.sh', ...all],
          environment: {...base, ...jobs},
        )).exitCode,
        0,
      );
      expect(dead.existsSync(), isFalse);
      expect(Directory('$model/build').listSync(), isEmpty);
    });

    test(
      'as many as cores, no more than 1.5 GiB shares of a quarter of memory',
      () async {
        Future<String> jobsOf(Map<String, String> environment) async {
          final result = await Process.run(
            'bash',
            [
              '-c',
              r'source "$1"; _model_jobs "$2"; echo "${MODEL_JOBS_NOW} ${MODEL_HEAP}"',
              'bash',
              '${root.path}/tla/model_check.sh',
              environment['WORLDS'] ?? '100',
            ],
            environment: {...base, ...environment},
          );
          expect(result.exitCode, 0, reason: '${result.stderr}');

          return (result.stdout as String).trim();
        }

        const gib = 1024 * 1024 * 1024;
        expect(
          await jobsOf({'FAKE_CORES': '14', 'FAKE_MEMORY': '${36 * gib}'}),
          '6 1536m',
        );
        expect(
          await jobsOf({'FAKE_CORES': '2', 'FAKE_MEMORY': '${36 * gib}'}),
          '2 4608m',
        );
        expect(
          await jobsOf({'FAKE_CORES': '8', 'FAKE_MEMORY': '${4 * gib}'}),
          '1 1024m',
        );
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            'MODEL_JOBS': '4',
          }),
          '4 2304m',
        );
        // MODEL_JOBS stands for the cores: the shares still bound it.
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            'MODEL_JOBS': '14',
          }),
          '6 1536m',
        );
        // One world takes the whole quarter.
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            'WORLDS': '1',
          }),
          '1 9216m',
        );
        expect((await jobsOf({})).split(' ').first, '1');
        // No memory known: no share to keep to, one at a time.
        expect(await jobsOf({'FAKE_CORES': '14', 'MODEL_JOBS': '4'}), '1');
        // _JAVA_OPTIONS outranks the command line: one at a time, with its
        // heap, its first heap or its java.io.tmpdir.
        // A Java that refuses the share: one at a time, Java's own heap.
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            'FAKE_JAVA_REFUSE': '1',
          }),
          '1',
        );
        // A file of options may set it unseen.
        for (final java in [
          {'JDK_JAVA_OPTIONS': '@${root.path}/.java-args-file'},
          {'_JAVA_OPTIONS': '-XX:VMOptionsFile=${root.path}/.vm'},
          {'JAVA_TOOL_OPTIONS': '-XX:Flags=${root.path}/.flags'},
          {'_JAVA_OPTIONS': '-XX:VMOpt"ions"File=${root.path}/.vm'},
        ]) {
          expect(
            await jobsOf({
              'FAKE_CORES': '14',
              'FAKE_MEMORY': '${36 * gib}',
              ...java,
            }),
            '1',
            reason: '$java',
          );
        }
        for (final variable in ['JAVA_TOOL_OPTIONS', 'JDK_JAVA_OPTIONS']) {
          expect(
            await jobsOf({
              'FAKE_CORES': '14',
              'FAKE_MEMORY': '${36 * gib}',
              variable: '-Xms1792m',
            }),
            '1',
            reason: variable,
          );
        }
        for (final options in ['-Xms2g', '-Djava.io.tmpdir=/tmp/one']) {
          expect(
            await jobsOf({
              'FAKE_CORES': '14',
              'FAKE_MEMORY': '${36 * gib}',
              '_JAVA_OPTIONS': options,
            }),
            '1',
            reason: options,
          );
        }
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            '_JAVA_OPTIONS': '-Xmx2304m',
          }),
          '1',
        );
        // Linux: no sysctl memory, /proc/meminfo in kB.
        File('${root.path}/.meminfo')
            .writeAsStringSync('MemTotal:       37748736 kB\nMemFree: 1 kB\n');
        expect(await jobsOf({'FAKE_CORES': '14'}), '6 1536m');
      },
    );
  });

  test(
    'the tracker\'s mutants run at once, TLC with its heap',
    () async {
      // Real TLC on two quick mutants of the real model, in a repository of
      // their own; only where Java and TLC's jar are.
      final tool = Directory('tool').absolute.path;
      final jar = File('$tool/lease_model/build/tla2tools.jar');
      final java = (await Process.run('which', [
        'java',
      ])).stdout.toString().trim();
      if (!jar.existsSync() || java.isEmpty) {
        markTestSkipped('needs Java and $jar');
        return;
      }
      final copy = await Process.run('rsync', [
        '-a',
        '--exclude',
        'build/',
        '$tool/tracker_model',
        '$tool/tla',
        '${root.path}/tool/',
      ]);
      expect(copy.exitCode, 0, reason: '${copy.stderr}');
      // The queue the run stands in, where the library looks for it.
      File('scripts/check_queue.sh').copySync(
        (File(
          '${root.path}/scripts/check_queue.sh',
        )..createSync(recursive: true)).path,
      );
      jar.copySync(
        (File(
          '${root.path}/tool/lease_model/build/tla2tools.jar',
        )..createSync(recursive: true)).path,
      );
      final bin = Directory('${root.path}/.java')..createSync();
      File('${bin.path}/java').writeAsStringSync(
        '#!/bin/bash\n'
        'echo "\$*" >>"${root.path}/.java-args"\n'
        'for a in "\$@"; do\n'
        '  [[ "\$a" == -Djava.io.tmpdir=* ]] && echo "\${a#*=}" >>"${root.path}/.java-tmp"\n'
        'done\n'
        'if [[ "\$*" == *tlc2.TLC* ]]; then\n'
        '  echo start >>"${root.path}/.java-order"\n'
        '  for i in \$(seq 200); do\n'
        '    [[ \$(grep -c start "${root.path}/.java-order") -ge 2 ]] && break\n'
        '    sleep 0.1\n'
        '  done\n'
        '  "$java" "\$@"\n'
        '  code=\$?\n'
        '  echo end >>"${root.path}/.java-order"\n'
        '  exit \$code\n'
        'fi\n'
        'exec "$java" "\$@"\n',
      );
      await Process.run('chmod', ['+x', '${bin.path}/java']);
      final result = await Process.run(
        'bash',
        [
          '${root.path}/tool/tracker_model/check.sh',
          'mutants',
          'waits-cycle-allowed',
          'accept-gives-no-word',
        ],
        environment: {
          // The machine as room for two shares says, whatever it is.
          'PATH':
              '${bin.path}:${root.path}/.bin:${Platform.environment['PATH']}',
          'FAKE_CORES': '14',
          'FAKE_MEMORY': '38654705664',
          'MODEL_MEMINFO': '${root.path}/.meminfo',
          'MODEL_JOBS': '2',
          '_JAVA_OPTIONS': '',
          'JAVA_TOOL_OPTIONS': '',
          'JDK_JAVA_OPTIONS': '',
          // A queue of the case's own, which the run stands in.
          'CHECK_QUEUE_DIR': '${root.path}/.queue',
          'CHECK_QUEUE_OUTER': '',
          'CHECK_SLOTS': '',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final lines = (result.stdout as String).trim().split('\n');
      expect(lines.first, startsWith('check slot 1 of 2 taken after '));
      expect(lines.skip(1), [
        "TLC's share of the machine: 7 workers, heap 9216m",
        'mutant waits-cycle-allowed: NoWaitCycle violated',
        'mutant accept-gives-no-word: AcceptOnTheLastStage violated',
        'all mutants caught',
      ]);
      final runs = File('${root.path}/.java-args')
          .readAsLinesSync()
          .where((line) => line.contains('tlc2.TLC'));
      expect(runs, hasLength(2));
      // The place's heap, split between the two at once.
      expect(runs, everyElement(contains('-Xmx4608m ')));
      // A java.io.tmpdir of its own for each TLC, as java was given it.
      final temps = File('${root.path}/.java-tmp').readAsLinesSync();
      expect(temps, hasLength(runs.length));
      expect(temps.toSet(), hasLength(2));
      // Both started before either ended.
      expect(File('${root.path}/.java-order').readAsLinesSync().take(2), [
        'start',
        'start',
      ]);
    },
    // Real TLC on a machine other sessions load: three minutes were too
    // few at a load of 60.
    timeout: const Timeout(Duration(minutes: 10)),
  );

  group('two tiers', () {
    const tiers = {'TIERS': '1'};

    Future<ProcessResult> run(List<String> words) => Process.run(
      'bash',
      ['$model/check.sh', ...words],
      environment: {...base, ...tiers},
    );

    test('no word runs the fast tier and says what it left', () async {
      final result = await run([]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final lines = (result.stdout as String).trim().split('\n');
      expect(lines.where((line) => line.startsWith('ran ')), [
        'ran fixed',
        'ran other',
      ]);
      expect(
        lines,
        contains(
          'fast level; left to the full level (check.sh full): mutants/flip',
        ),
      );
      expect(lines.last, 'all checks passed');
    });

    test('fast is the same as no word', () async {
      final result = await run(['fast']);
      expect(
        (result.stdout as String)
            .split('\n')
            .where((l) => l.startsWith('ran ')),
        ['ran fixed', 'ran other'],
      );
    });

    test(
      'full runs the full tier, and what fast passed is not run again',
      () async {
        expect((await run([])).exitCode, 0);
        final result = await run(['full']);
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        final lines = (result.stdout as String).trim().split('\n');
        expect(lines.where((line) => line.startsWith('ran ')), [
          'ran mutants/flip',
        ]);
        expect(lines, contains(startsWith('fixed: passed before')));
        expect(lines, contains(startsWith('other: passed before')));
        expect(lines, contains('full level'));
        expect(lines, isNot(contains(startsWith('fast level'))));
      },
    );

    test('worlds named run as they are, and leave nothing to say', () async {
      final result = await run(['other']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final lines = (result.stdout as String).trim().split('\n');
      expect(lines.where((line) => line.startsWith('ran ')), ['ran other']);
      expect(lines, isNot(contains(contains('level'))));
    });

    test('fast and full stand alone', () async {
      for (final words in [
        ['fast', 'fixed'],
        ['full', 'fixed'],
        [''],
        ['fixed', 'fast'],
        ['fixed', 'full'],
        ['fixed', ''],
      ]) {
        final result = await run(words);
        expect(result.exitCode, 2, reason: '$words');
        expect(result.stdout, isNot(contains('ran ')), reason: '$words');
      }
    });

    test('a model whose tiers are the same says so', () async {
      final result = await Process.run('bash', [
        '-c',
        r'source "$1"; MODEL_TIER=fast; FAST_WORLDS=(a b); FULL_WORLDS=(a b); '
            r'model_tier_say',
        'bash',
        '${root.path}/tla/model_check.sh',
      ]);
      expect(result.stdout, 'fast level, the same worlds as the full one\n');
    });

    group('the scripts of the tracker and the lease', () {
      // Their scripts as they are, over a library whose runs of worlds and
      // mutants only say what they were given: no TLC.
      late String tool;

      setUp(() async {
        tool = '${root.path}/tool';
        final copy = await Process.run('rsync', [
          '-a',
          '--exclude',
          'build/',
          '${Directory('tool').absolute.path}/tracker_model',
          '${Directory('tool').absolute.path}/lease_model',
          '${Directory('tool').absolute.path}/tla',
          '$tool/',
        ]);
        expect(copy.exitCode, 0, reason: '${copy.stderr}');
        File('$tool/tla/model_check.sh').writeAsStringSync(
          '\n'
          'model_setup() { model_begin "\$@"; }\n'
          'model_run_worlds() {\n'
          '  echo "worlds: \$*"\n'
          '  MODEL_FAILED=()\n'
          '  ((\${STUB_WORLDS:-0})) && MODEL_FAILED=(\$1)\n'
          '  return "\${STUB_WORLDS:-0}"\n'
          '}\n'
          'model_run_worlds_jobs() {\n'
          '  echo "mutants: \$#"\n'
          '  return "\${STUB_MUTANTS:-0}"\n'
          '}\n',
          mode: FileMode.append,
        );
      });

      Future<ProcessResult> run(
        String model,
        List<String> words, [
        Map<String, String> environment = const {},
      ]) => Process.run(
        'bash',
        ['$tool/${model}_model/check.sh', ...words],
        environment: {...base, ...environment},
      );

      // The worlds each tier runs, whole: the tracker's default before task
      // 144 was its fast tier with the stages worlds; the lease's, its fast
      // tier. Task 179 adds resume_before to the tracker's fast tier and
      // resume to its full one. Task 143 puts the small worlds of the stages
      // model in the fast tier; its whole worlds run by name only.
      const trackerFast =
          'worlds: claude claude_restart codex codex_rules codex_restart '
          'codex_forgetful before resume_before stages_l stages_l_trial '
          'stages_l_gone stages_t stages_t_trial stages_e stages_broken '
          'stages_selfclose stages_earlyword releases releases_broken waits '
          'offers limits';
      const leaseFast =
          'worlds: no_restart restart coverage patient late writes_fail '
          'lost_drop lost_take lost_rekey forgetful two_callers traces';

      List<String> linesOf(ProcessResult result) => (result.stdout as String)
          .trim()
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .toList();

      test('the tracker: fast leaves resume and the mutants', () async {
        final result = await run('tracker', []);
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        final lines = linesOf(result);
        expect(lines.first, trackerFast);
        expect(lines, isNot(contains(startsWith('mutants: '))));
        expect(lines.sublist(1), [
          'fast level; left to the full level (check.sh full): '
              'resume mutants',
          'all checks passed',
        ]);
      });

      test(
        'the tracker: full runs them, the mutants after the worlds',
        () async {
          final mutants = Directory('$tool/tracker_model/mutants')
              .listSync()
              .where((entry) => entry.path.endsWith('.mutant'))
              .length;
          final result = await run('tracker', ['full']);
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}${result.stderr}',
          );
          final lines = linesOf(result);
          expect(lines.first, '$trackerFast resume');
          expect(lines.sublist(1), [
            'full level',
            'all checks passed',
            'mutants: $mutants',
            'all mutants caught',
          ]);
        },
      );

      test(
        'the tracker: full fails when its mutants or its worlds do',
        () async {
          final mutants = await run('tracker', ['full'], {'STUB_MUTANTS': '1'});
          expect(mutants.exitCode, 1);
          expect(mutants.stdout, isNot(contains('all mutants caught')));
          final worlds = await run('tracker', ['full'], {'STUB_WORLDS': '1'});
          expect(worlds.exitCode, 1);
          expect(worlds.stdout, isNot(contains('all checks passed')));
          // The tier is said whether the worlds passed or not.
          expect(linesOf(worlds), contains('full level'));
        },
      );

      test('the tracker: mutants alone run as before', () async {
        final result = await run('tracker', ['mutants']);
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect(linesOf(result).first, startsWith('mutants: '));
        expect(result.stdout, isNot(contains('worlds: ')));
      });

      test('the lease: full adds the wide worlds, wide names them', () async {
        final fast = await run('lease', []);
        expect(linesOf(fast).first, leaseFast);
        expect(
          fast.stdout,
          contains(
            'fast level; left to the full level (check.sh full): '
            'wide_phones wide_procs wide_time',
          ),
        );
        final full = await run('lease', ['full']);
        expect(
          linesOf(full).first,
          '$leaseFast wide_phones wide_procs wide_time',
        );
        final failed = await run('lease', ['full'], {'STUB_WORLDS': '1'});
        expect(failed.exitCode, 1);
        expect(linesOf(failed), contains('full level'));
        final wide = await run('lease', ['wide']);
        expect(linesOf(wide).first, 'worlds: wide_phones wide_procs wide_time');
      });
    });
  });

  group('the check queue', () {
    // The real library, whose queue is scripts/check_queue.sh, over a queue
    // folder of the case's own; the machine and Java as base fakes them.
    late Map<String, String> queue;
    const gib = 1024 * 1024 * 1024;

    setUp(() {
      queue = {
        ...base,
        'CHECK_QUEUE_DIR': '${root.path}/.queue',
        'CHECK_QUEUE_OUTER': '',
        'CHECK_SLOTS': '',
        'FAKE_CORES': '14',
        'FAKE_MEMORY': '${36 * gib}',
      };
    });

    // A run as model_setup takes it up, saying its share and its priority;
    // its holder's pid goes to HOLDER, and it holds its place until the file
    // RELEASE stands.
    const script =
        // Under set -u, as the models' scripts run.
        r'set -u; source "$1"; shift; model_begin "$PWD" "$@"; model_queue; '
        r'echo "share $MODEL_WORKERS $MODEL_TLC_HEAP"; '
        r'echo "nice $(ps -o nice= -p $$ | tr -d " ")"; '
        r'[[ -n "${HOLDER:-}" ]] && echo "${CHECK_SLOT_HOLDER:-}" >"${HOLDER}"; '
        r'while [[ -n "${RELEASE:-}" && ! -f "${RELEASE}" ]]; do sleep 0.1; done';

    Future<ProcessResult> take(
      Map<String, String> environment, [
      List<String> words = const [],
    ]) => Process.run(
      'bash',
      ['-c', script, 'check.sh', library, ...words],
      workingDirectory: model,
      environment: {...queue, ...environment},
    );

    Future<Process> hold(Map<String, String> environment) async {
      final process = await Process.start(
        'bash',
        ['-c', script, 'check.sh', library],
        workingDirectory: model,
        environment: {...queue, ...environment},
      );
      addTearDown(process.kill);
      // Read to its end: a stream let go of mid-way leaves the run writing
      // into a pipe nobody reads.
      final said = StringBuffer();
      process.stdout
          .transform(const SystemEncoding().decoder)
          .listen(said.write);
      for (var i = 0; i < 200; i++) {
        if (said.toString().contains('\nnice ')) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(said.toString(), contains('taken after'));

      return process;
    }

    int waited(String output) =>
        int.parse(RegExp(r'taken after \d+m(\d+)s').firstMatch(output)![1]!);

    // A run that waits for the only place, and what it has said so far.
    Future<(Process, StringBuffer)> waiting() async {
      final process = await Process.start(
        'bash',
        ['-c', script, 'check.sh', library],
        workingDirectory: model,
        environment: {...queue, 'CHECK_SLOTS': '1'},
      );
      addTearDown(process.kill);
      final said = StringBuffer();
      process.stdout
          .transform(const SystemEncoding().decoder)
          .listen(said.write);
      for (var i = 0; i < 100; i++) {
        if (said.toString().contains('waiting for a check slot')) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(said.toString(), contains('waiting for a check slot'));

      return (process, said);
    }

    test('a run takes a place, holds it to its end, and lets it go', () async {
      final release = '${root.path}/.release';
      final first = await hold({'CHECK_SLOTS': '1', 'RELEASE': release});
      final (second, said) = await waiting();
      File(release).createSync();
      expect(await first.exitCode, 0);
      expect(await second.exitCode, 0);
      expect(waited(said.toString()), greaterThanOrEqualTo(2));
      final third = await take({'CHECK_SLOTS': '1'});
      expect(waited(third.stdout as String), lessThanOrEqualTo(1));
      expect(
        File('${root.path}/.queue/1').readAsStringSync(),
        startsWith('model toy_model fast, '),
      );
    });

    test('a TERM to the run\'s group leaves its place to the run', () async {
      final release = '${root.path}/.release';
      final holder = '${root.path}/.holder';
      final first = await hold({
        'CHECK_SLOTS': '1',
        'RELEASE': release,
        'HOLDER': holder,
      });
      for (var i = 0; i < 50 && !File(holder).existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final pid = File(holder).readAsStringSync().trim();
      for (final signal in ['-TERM', '-INT', '-HUP']) {
        await Process.run('kill', [signal, pid]);
      }
      // Still the run's: another waits for it.
      final (second, said) = await waiting();
      File(release).createSync();
      expect(await first.exitCode, 0);
      expect(await second.exitCode, 0);
      expect(waited(said.toString()), greaterThanOrEqualTo(2));
    });

    test(
      'a run killed before its holder looks leaves no place taken',
      () async {
        // A perl that says it started and waits for the gate: the run is
        // killed between the two.
        final slow = Directory('${root.path}/.slow')..createSync();
        final started = File('${slow.path}/started');
        final gate = File('${slow.path}/gate');
        final perl = (await Process.run('which', [
          'perl',
        ])).stdout.toString().trim();
        File('${slow.path}/perl').writeAsStringSync(
          '#!/bin/bash\necho \$\$ >"${started.path}.tmp"\n'
          'mv "${started.path}.tmp" "${started.path}"\n'
          'while [[ ! -f "${gate.path}" ]]; do sleep 0.1; done\n'
          'exec "$perl" "\$@"\n',
        );
        await Process.run('chmod', ['+x', '${slow.path}/perl']);
        final killed = await Process.start(
          'bash',
          ['-c', script, 'check.sh', library],
          workingDirectory: model,
          environment: {
            ...queue,
            'CHECK_SLOTS': '1',
            'PATH': '${slow.path}:${queue['PATH']}',
          },
        );
        for (var i = 0; i < 100 && !started.existsSync(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(started.existsSync(), isTrue);
        final holder = started.readAsStringSync().trim();
        addTearDown(() => Process.run('kill', ['-KILL', holder]));
        killed.kill(ProcessSignal.sigkill);
        await killed.exitCode;
        gate.createSync();
        // The orphan holder goes by itself, without a place.
        var gone = false;
        for (var i = 0; i < 100 && !gone; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          gone = (await Process.run('kill', ['-0', holder])).exitCode != 0;
        }
        expect(gone, isTrue, reason: 'the orphan holder still runs');
        final next = await take({'CHECK_SLOTS': '1'})
            .timeout(const Duration(seconds: 10));
        expect(waited(next.stdout as String), lessThanOrEqualTo(1));
      },
    );

    test('a run in a subshell takes its place and holds it', () async {
      // The holder's owner is the shell that takes the place: in a subshell
      // $$ names its parent, and in a background command BASHPID its child.
      final result = await Process.run(
        'bash',
        [
          '-c',
          r'source "$1"; model_begin "$PWD"; '
              r'(model_queue >/dev/null; echo "slot ${CHECK_SLOT:-none}"; '
              r'sleep 2; kill -0 "${CHECK_SLOT_HOLDER}" && echo held)',
          'check.sh',
          library,
        ],
        workingDirectory: model,
        environment: {...queue, 'CHECK_SLOTS': '1'},
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('slot 1\n'));
      expect(result.stdout, isNot(contains('unavailable')));
      // Its holder still holds it two seconds on.
      expect(result.stdout, contains('held'));
    });

    test('two subshells of one run take one place in turn', () async {
      // A perl that says each holder's ready file and owner: two subshells
      // share the run's \$\$, and their holders must not share a file.
      final said = Directory('${root.path}/.said')..createSync();
      final perl = (await Process.run('which', [
        'perl',
      ])).stdout.toString().trim();
      File('${said.path}/perl').writeAsStringSync(
        '#!/bin/bash\necho "\$7 \$5" >>"${said.path}/holders"\n'
        'exec "$perl" "\$@"\n',
      );
      await Process.run('chmod', ['+x', '${said.path}/perl']);
      final result = await Process.run(
        'bash',
        [
          '-c',
          r'source "$1"; model_begin "$PWD"; '
              r'for name in A B; do (MODEL_NAME=$name; model_queue >/dev/null; '
              r'echo "$name $(head -1 "${CHECK_QUEUE_DIR}/${CHECK_SLOT}")"; '
              r'sleep 1) & done; wait',
          'check.sh',
          library,
        ],
        workingDirectory: model,
        environment: {
          ...queue,
          'CHECK_SLOTS': '1',
          'PATH': '${said.path}:${queue['PATH']}',
        },
      ).timeout(const Duration(seconds: 20));
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, matches(RegExp(r'^A model A ', multiLine: true)));
      expect(result.stdout, matches(RegExp(r'^B model B ', multiLine: true)));
      final holders = File('${said.path}/holders').readAsLinesSync();
      expect(holders, hasLength(2));
      for (final holder in holders) {
        final [owner, ready] = holder.split(' ');
        expect(ready, endsWith('/ready.$owner'));
      }
      expect(holders[0].split(' ')[0], isNot(holders[1].split(' ')[0]));
    });

    test('a run without HOME takes its place', () async {
      final result = await Process.run(
        'env',
        ['-u', 'HOME', 'bash', '-c', script, 'check.sh', library],
        workingDirectory: model,
        environment: queue,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('check slot 1 of 2 taken'));
    });

    test('a run inside a check takes no place of its own', () async {
      await hold({'CHECK_SLOTS': '1', 'RELEASE': '${root.path}/.never'});
      final inside = await take({'CHECK_SLOTS': '1', 'CHECK_QUEUE_OUTER': '1'})
          .timeout(const Duration(seconds: 10));
      expect(inside.stdout, contains("inside a check's slot"));
      expect(inside.stdout, isNot(contains('check slot')));
      expect(inside.stdout, contains('share 14 18432m'));
    });

    test('--no-queue goes past it, and TLC takes every core', () async {
      final result = await take({}, ['--no-queue']);
      expect(result.stdout, contains('check queue off (--no-queue)'));
      expect(result.stdout, contains('share auto \n'));
      expect(Directory('${root.path}/.queue').existsSync(), isFalse);
    });

    test('a share is the cores and half the memory over the places', () async {
      Future<String> share(Map<String, String> environment) async {
        final result = await take(environment);
        expect(result.exitCode, 0, reason: '${result.stderr}');

        return RegExp(
          r'^share (.*)$',
          multiLine: true,
        ).firstMatch(result.stdout as String)![1]!;
      }

      expect(await share({}), '7 9216m');
      expect(await share({'CHECK_SLOTS': '3'}), '4 6144m');
      expect(await share({'CHECK_SLOTS': '20'}), '1 921m');
      expect(await share({'CHECK_SLOTS': 'two'}), '7 9216m');
      // A machine that does not say: every core, Java's own heap.
      expect(await share({'FAKE_CORES': '', 'FAKE_MEMORY': ''}), 'auto ');
      // Java refusing the heap keeps its own.
      expect(await share({'FAKE_JAVA_REFUSE': '1'}), '7 ');
      // A heap Java keeps over -Xmx is TLC's, and no share is named.
      final outranked = {
        '_JAVA_OPTIONS': '-XX:Max"Hea"pSize=2147483648',
        'FAKE_JAVA_HEAP': '${2 * gib}',
      };
      expect(await share(outranked), '7 ');
      expect(
        (await take(outranked)).stdout,
        contains('Java keeps a heap of 2048m, its options outrank -Xmx'),
      );
      // Rounded to Java's alignment, it is the share: 585m kept as 592m.
      final seven = {
        'CHECK_SLOTS': '7',
        'FAKE_MEMORY': '${8 * gib}',
        'FAKE_JAVA_ALIGN': '${8 * 1024 * 1024}',
      };
      expect(await share(seven), '2 585m');
      // A Java that does not say keeps the share, and the run says so.
      expect(await share({'FAKE_JAVA_NOFLAGS': '1'}), '7 9216m');
      expect(
        (await take({'FAKE_JAVA_NOFLAGS': '1'})).stdout,
        contains('heap 9216m asked (Java does not say the heap it keeps)'),
      );
    });

    test('the real Java says what heap it keeps', () async {
      // The real java before the fake one; the machine still as faked. A
      // launcher with no JDK behind it, as macOS has, is no Java.
      final which = await Process.run('which', ['java']);
      final java = which.stdout.toString().trim();
      final flags = which.exitCode == 0 && java.isNotEmpty
          ? await Process.run(java, ['-XX:+PrintFlagsFinal', '-version'])
          : null;
      if (flags == null ||
          flags.exitCode != 0 ||
          !(flags.stdout as String).contains(' MaxHeapSize ')) {
        markTestSkipped('no Java that names its heap');

        return;
      }
      final real = Directory('${root.path}/.java')..createSync();
      await Process.run('ln', ['-s', java, '${real.path}/java']);
      Future<String> share(
        String options, [
        Map<String, String> environment = const {},
      ]) async {
        final result = await take({
          'PATH': '${real.path}:${queue['PATH']}',
          '_JAVA_OPTIONS': options,
          ...environment,
        });
        expect(result.exitCode, 0, reason: '${result.stderr}');

        return RegExp(
          r'^share (.*)$',
          multiLine: true,
        ).firstMatch(result.stdout as String)![1]!;
      }

      // -Xmx outranks the ergonomics: the share stands.
      expect(await share('-XX:MaxRAMPercentage=35.0'), '7 9216m');
      // A heap _JAVA_OPTIONS sets, in any spelling Java reads, is TLC's.
      expect(await share('-Xmx2048m'), '7 ');
      expect(await share('-XX:Max"Hea"pSize=2147483648'), '7 ');
      // Java's alignment is no setting: 585m, kept as 592m, is the share.
      expect(
        await share('', {'CHECK_SLOTS': '7', 'FAKE_MEMORY': '${8 * gib}'}),
        '2 585m',
      );
    });

    test('a run goes below the window, at nice 10', () async {
      final result = await take({});
      expect(result.stdout, contains('nice 10\n'));
    });

    test('mutants at once share the place, not the machine', () async {
      Future<String> jobs(Map<String, String> environment) async {
        final result = await Process.run(
          'bash',
          [
            '-c',
            r'source "$1"; model_begin "$PWD"; model_queue >/dev/null; '
                r'_model_jobs 100; echo "$MODEL_JOBS_NOW $MODEL_HEAP"',
            'check.sh',
            library,
          ],
          workingDirectory: model,
          environment: {...queue, ...environment},
        );
        expect(result.exitCode, 0, reason: '${result.stderr}');

        return (result.stdout as String).trim();
      }

      expect(await jobs({}), '6 1536m');
      expect(await jobs({'CHECK_SLOTS': '3'}), '4 1536m');
      expect(await jobs({'MODEL_JOBS': '2'}), '2 4608m');
      // One at a time, each in the place's heap.
      expect(await jobs({'JAVA_TOOL_OPTIONS': '-Xms64m'}), '1 9216m');
      // A heap Java keeps of its options, in a spelling no list knows: one
      // at a time, in that heap.
      expect(
        await jobs({
          '_JAVA_OPTIONS': '-XX:Max"Hea"pSize=4294967296',
          'FAKE_JAVA_HEAP': '${4 * gib}',
        }),
        '1',
      );
    });

    test('every TLC of the models takes the share', () {
      final scripts = Directory('tool')
          .listSync()
          .whereType<Directory>()
          .where((folder) => folder.path.endsWith('_model'))
          .map((folder) => File('${folder.path}/check.sh'));
      expect(scripts, hasLength(8));
      for (final script in scripts) {
        final lines = script.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.contains('java -XX:+UseParallelGC')) {
            expect(
              '$line ${lines[i + 1]}',
              matches(RegExp('MODEL_TLC_HEAP|MODEL_HEAP')),
              reason: '${script.path}:${i + 1}',
            );
          }
          for (final match in RegExp(r'-workers (\S+)').allMatches(line)) {
            expect(
              match[1],
              anyOf('1', r'"${MODEL_WORKERS}"', r'"${workers}"'),
              reason: '${script.path}:${i + 1}',
            );
          }
          for (final match in RegExp(r'\bworkers=(\S+)').allMatches(line)) {
            expect(
              match[1],
              anyOf('1', r'"${MODEL_WORKERS}"'),
              reason: '${script.path}:${i + 1}',
            );
          }
        }
      }
    });

    test('a check lowers itself, and its models take no place', () {
      final check = File('scripts/check.sh').readAsStringSync();
      final renice = check.indexOf(r'renice 10 -p $$');
      final outer = check.indexOf('export CHECK_QUEUE_OUTER=1');
      final take = check.indexOf('take_check_slot "');
      expect(renice, greaterThan(0));
      expect(outer, greaterThan(0));
      expect(take, greaterThan(outer));
      expect(take, greaterThan(renice));
    });
  });
}
