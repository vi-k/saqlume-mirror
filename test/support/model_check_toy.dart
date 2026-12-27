/// The toy model the cases of `tool/tla/model_check.sh` and of
/// `tool/tla/model_world.sh`, which it loads, stand: a model of
/// their own in a repository of their own, with a script that checks a
/// world by saying so instead of running TLC, a `java` that says the
/// version a case asks for and a jar standing for TLC's (task 141).
///
/// The cases are four files, `test/scripts/model_check*_test.dart`, so that
/// `flutter test` runs them side by side: one file took the step's last
/// minutes alone (task 146). Each file runs in an isolate of its own, and
/// what is here is that file's.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final library = File('tool/tla/model_check.sh').absolute.path;
final worldLibrary = File('tool/tla/model_world.sh').absolute.path;
late Directory root;
late String model;
late Map<String, String> base;

/// No place of the load desk and no wrapper to reach it (task 148): a check
/// that took a place through the desk exports it to what it runs, and a run
/// inside a place takes none of the queue a case stands its run in.
const noLoadDesk = {
  'SAQLUME_RUN_STATE': '',
  'SAQLUME_RUN_PLACE': '',
  'SAQLUME_RUN_CPUS': '',
  'SAQLUME_RUN_MEMORY_MB': '',
  'SAQLUME_RUN_BIN': '',
};

void write(String path, String text) {
  File('$model/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
}

/// How long a case waits for a run to get somewhere. A toy run takes up to
/// ten seconds to start its worlds at a load of 40, and more under the load
/// of a full check: the ten seconds the cases waited ran out (task 254).
const patience = Duration(seconds: 60);

/// What [found] gives once it is not null, asked every tenth of a second
/// for [patience]; fails naming [what] when it never is.
Future<T> until<T extends Object>(
  String what,
  FutureOr<T?> Function() found,
) async {
  final watch = Stopwatch()..start();
  while (true) {
    if (await found() case final T value) return value;
    if (watch.elapsed > patience) {
      fail('no $what in ${patience.inSeconds} s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// What is in the model's build/ but the outputs of the checks, which stay
/// to be read (build/logs, task 244).
List<FileSystemEntity> leftInBuild() =>
    Directory('$model/build')
        .listSync()
        .where((entry) => entry.path.split('/').last != 'logs')
        .toList();

/// The lines of [file], none while it is not there.
List<String> linesOf(File file) =>
    file.existsSync() ? file.readAsLinesSync() : const [];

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

/// Stands the toy model up afresh before each case of the file.
void setUpToyModel() {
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
      ..writeAsStringSync(File(library).readAsStringSync());
    File('${root.path}/tla/model_world.sh').writeAsStringSync(
      File(worldLibrary).readAsStringSync().replaceFirst(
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
    // ps refusing every look while FAKE_PS_DENY is set, as in Codex's
    // sandbox (task 244).
    File('${bin.path}/ps').writeAsStringSync('''
#!/bin/bash
if [[ -n "\${FAKE_PS_DENY:-}" ]]; then
  echo "ps: Operation not permitted" >&2
  exit 1
fi
exec /bin/ps "\$@"
''');
    await Process.run('chmod', ['+x', '${bin.path}/ps']);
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
      // Nor the load desk's place of the check that runs them (task 148).
      ...noLoadDesk,
    };
    // A world fails while a file .fail-<world> stands beside the model, out of
    // what any world reads. As fixed runs, DO changes: live, the model's
    // traces.jsonl; own, the one of the copy it runs on; script, the model's
    // script; java, the version Java says; jar, TLC's jar. What other runs
    // besides TLC is TOOL.
    write(
      'check.sh',
      r'''
#!/bin/bash
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "${HERE}" || exit 2
source "${LIB}"
# SHELL_SET: how the run's shell is set, as an edit of the library may (task
# 578).
eval "${SHELL_SET:-}"
'''
          '$_runWrappers'
          r'''model_begin "${HERE}" "$@"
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
      sh -c 'trap "sleep 0.5; exit 0" TERM; echo $$ >>"$1"; sleep "$2" & wait' \
        sh "${HERE}/../.pids" \
        "$([[ "$1" == fixed ]] && echo "$((SLOW * 3))" || echo "${SLOW}")"
    else
      sh -c 'echo $$ >>"$1"; exec sleep "$2"' sh "${HERE}/../.pids" \
        "$([[ "$1" == fixed ]] && echo "$((SLOW * 3))" || echo "${SLOW}")"
    fi
    echo "end $1" >>"${HERE}/../.journal"
  fi
  # .say-<world>: what its check prints besides; .tlc-<world>: what its
  # TLC wrote, as <world>.out in its output (task 152).
  [[ -f "${HERE}/../.say-${1//\//-}" ]] && cat "${HERE}/../.say-${1//\//-}"
  [[ -f "${HERE}/../.tlc-${1//\//-}" ]] &&
    cp "${HERE}/../.tlc-${1//\//-}" "${BUILD}/${1//\//-}.out"
  # .tlc2-<world>: what a second TLC of the world wrote after the first, as
  # the lease's coverage runs two.
  if [[ -f "${HERE}/../.tlc2-${1//\//-}" ]]; then
    touch -t 202001010000 "${BUILD}/${1//\//-}.out"
    cp "${HERE}/../.tlc2-${1//\//-}" "${BUILD}/${1//\//-}-second.out"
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
''',
    );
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
}

const all = ['fixed', 'other', 'mutants/flip'];

/// Sets the knobs a world of the toy with files of its own check reads:
/// none of the run's environment reaches it (task 244), so they stand in a
/// file beside the model, out of what any world reads.
void knobs(Map<String, String> values) => File('${root.path}/.knobs')
    .writeAsStringSync(
      [for (final MapEntry(:key, :value) in values.entries) "$key='$value'"]
          .join('\n'),
    );

/// Gives the toy model files of its own check (task 244): `check.sh` loads
/// a copy of the library, as the tracker's does, and keeps only the order
/// of the run; `check_world.sh` checks the worlds and `check_mutant.sh` the
/// mutants, each in a process of its own. A world does what
/// [setUpToyModel]'s does, the knobs from [knobs]; besides, OWN: the world
/// writes its pid to its output and fails when it reads another's back;
/// FAIL_INPUTS: world_inputs fails for that world; DO=world or DO=lib:
/// fixed edits the model's check_world.sh or the library as it runs, and
/// any world says LIB-EDITED when the library it loaded was edited.
void useCheckFiles() {
  final r = root.path;
  write('check.sh', '''
#!/bin/bash
set -uo pipefail
HERE="\$(cd "\$(dirname "\$0")" && pwd)"
cd "\${HERE}" || exit 2
mkdir -p "build/run.\$\$" &&
  cp "\${LIB}" "\$(dirname "\${LIB}")/model_world.sh" "build/run.\$\$/" || exit 2
MODEL_LIB_HOME="\$(dirname "\${LIB}")"
source "build/run.\$\$/model_check.sh"
${_runWrappers}model_begin "\${HERE}" "\$@"
set -- \${MODEL_ARGS[@]+"\${MODEL_ARGS[@]}"}
# SHARE_WORKERS, SHARE_HEAP: the share of the machine the queue would set.
[[ -n "\${SHARE_WORKERS:-}" ]] && MODEL_WORKERS="\${SHARE_WORKERS}"
[[ -n "\${SHARE_HEAP:-}" ]] && MODEL_TLC_HEAP="\${SHARE_HEAP}"
if [[ -n "\${JOBS:-}" ]]; then
  model_run_worlds_jobs "\$@" && echo "all checks passed"
else
  model_run_worlds "\$@" && echo "all checks passed"
fi
''');
  String check(String inputs) =>
      '''
set -uo pipefail
[[ -f "$r/.knobs" ]] && source "$r/.knobs"
[[ -n "\${TOY_LEAK:-}" ]] && echo "TOY_LEAK" >>"$r/.leak"
declare -F toy_hook >/dev/null && toy_hook
check_world() {
  echo "ran \$1"
  echo "said \$1" >&2
  [[ -n "\${LIB_EDITED:-}" ]] && echo LIB-EDITED
  if [[ -n "\${SLOW:-}" ]]; then
    sh -c 'echo "\$1 \$PPID"' sh "\$1" >>"$r/.jobs"
    echo "start \$1" >>"$r/.journal"
    sh -c 'echo \$\$ >>"\$1"; exec sleep "\$2"' sh "$r/.pids" "\${SLOW}"
    echo "end \$1" >>"$r/.journal"
  fi
  if [[ -n "\${OWN:-}" ]]; then
    echo "\$\$" >"\${BUILD}/mine"
    sleep "\${OWN}"
    [[ "\$(cat "\${BUILD}/mine")" == "\$\$" ]] || {
      echo "\$1 read another's output"
      return 1
    }
    echo "\$1 output: \${BUILD}/mine"
  fi
  [[ -f "\${JAR}" ]] || return 1
  cat ./*.tla >/dev/null || return 1
  if [[ "\$1" == fixed ]]; then
    case "\${DO:-}" in
      own) echo touched >>traces.jsonl ;;
      world) echo "# edited" >>"$r/toy_model/check_world.sh" ;;
      lib) echo "LIB_EDITED=1" >>"$r/tla/model_world.sh" ;;
    esac
  fi
  [[ ! -e "$r/.fail-\${1//\\//-}" ]]
}
world_tools() {
  [[ "\$1" == other ]] && echo "\${TOOL:-a}"
  return 0
}
world_inputs() {
  [[ "\${FAIL_INPUTS:-}" == "\$1" ]] && return 1
$inputs
}
''';
  write(
    'check_world.sh',
    check('''
  case "\$1" in
    other) printf '%s\\n' Other.tla other.cfg ;;
    *) printf '%s\\n' MC.tla "\$1.cfg" ;;
  esac'''),
  );
  write(
    'check_mutant.sh',
    check('''  printf '%s\\n' MC.tla fixed.cfg "\$1.mutant"'''),
  );
}

/// What the run of either toy does besides its worlds: KILLS, AGAIN, the
/// passes written to `.records`, HOLD.
const _runWrappers = r'''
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
''';
