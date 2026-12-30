import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A repository of a case's own for `scripts/land.sh` and `scripts/show.sh`:
/// the main checkout, a worktree for each branch, and stand-ins for `flutter`,
/// `swift`, `saqlume-run` and the two restarts, which write down that they were
/// called. Nothing of the owner's window, helper, queues or `main` is reached.
class LandingRepo {
  LandingRepo() {
    write('calls', '', into: root);
    // `on-<what>`, when the case gives one, is what happens during the call.
    for (final (name, what) in [('flutter', r'$1'), ('swift', 'swift')]) {
      standIn('bin/$name', '''
echo "$what" >>"${root.path}/calls"
if [[ -e "${root.path}/on-$what" ]]; then source "${root.path}/on-$what"; fi
''', into: root);
    }
    // The code of each call is a line of `helper` or `window`, taken in turn,
    // 0 once they run out.
    String restart(String name) =>
        '''
echo "$name\${*:+ \$*}" >>"${root.path}/calls"
if [[ -e "${root.path}/on-$name" ]]; then source "${root.path}/on-$name"; fi
code="\$(sed -n 1p "${root.path}/$name" 2>/dev/null)"
sed 1d "${root.path}/$name" >"${root.path}/$name.rest" 2>/dev/null &&
  mv "${root.path}/$name.rest" "${root.path}/$name"
echo "log \${SAQLUME_APP_LOG:-none}" >>"${root.path}/$name.env"
exit "\${code:-0}"
''';
    standIn('bin/saqlume-run', _wrapper, into: root);
    standIn('bin/getconf', 'echo "${root.path}/tmp/"\n', into: root);
    standIn('scripts/restart-helper.sh', restart('helper'));
    standIn('scripts/restart-app.sh', restart('window'));
    for (final script in [
      'land.sh',
      'landing_check.sh',
      'queue.sh',
      'show.sh',
      'native_inputs.sh',
    ]) {
      link('scripts/$script', 'scripts/$script');
    }
    for (final path in _inputs.keys) {
      write(path, '');
    }
    write(list, '${_inputs.values.join('\n')}\n');
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'case']);
    git(['config', 'user.email', 'case@example.invalid']);
    git(['config', 'core.hooksPath', '/dev/null']);
    git(['config', 'commit.gpgsign', 'false']);
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'start']);
  }

  /// What `saqlume-run` does for the scripts, without a helper: queues of one
  /// place in the order of coming, and a landing by a rebase. A queue `x` is
  /// not allowed while there is a file `no-x`. The real one has its own cases
  /// in `native/`.
  String get _wrapper =>
      '''
root="${root.path}"
'''
      r'''
queue="" label="" branch="" child="" ticket=""
while (($#)); do
  case "$1" in
    --queue) queue="$2"; shift 2 ;;
    --label) label="$2"; shift 2 ;;
    --waits) shift 2 ;;
    --into) shift 2 ;;
    --land) queue=@main branch="$2" label="land $2"; shift 2 ;;
    --) shift; break ;;
    *) echo "usage: --queue NAME [--waits owner|none] | --land BRANCH" >&2; exit 2 ;;
  esac
done
if [[ -e "$root/no-$queue" ]]; then
  echo "refused: the owner has not allowed $queue" >&2
  exit 75
fi

came=""
trap '[[ -z "$ticket" ]] || rm -f "$ticket"' EXIT
trap 'came=1; [[ -z "$child" ]] && exit 143; kill -TERM "$child"' TERM HUP
if [[ " $INSIDE " != *" $queue "* ]]; then
  mkdir -p "$root/queues/$queue"
  cd "$root/queues/$queue"
  until mkdir lock 2>/dev/null; do sleep 0.01; done
  number=$(($(cat next 2>/dev/null || echo 1000) + 1))
  echo "$number" >next
  echo "$$" >"$number"
  ticket="$PWD/$number"
  rmdir lock
  echo "$queue: $label" >>"$root/arrivals"
  for ahead in [0-9]*; do
    ((ahead < number)) || continue
    while [[ -e "$ahead" ]] && kill -0 "$(cat "$ahead" 2>/dev/null)" 2>/dev/null; do
      sleep 0.02
    done
  done
  cd "$OLDPWD"
fi

land() {
  local copy from base
  git rev-parse -q --verify "refs/heads/$branch" >/dev/null || { echo "there is no branch $branch" >&2; exit 2; }
  copy="$root/copies/${branch//\//-}"
  for _ in 1 2 3; do
    from="$(git rev-parse main)"
    git merge-base --is-ancestor "$branch" main && exit 0
    base="$(git merge-base "$branch" main)"
    git -C "$copy" rebase -q main >&2 || { git -C "$copy" rebase --abort; echo "a conflict" >&2; exit 9; }
    (cd "$copy" && SAQLUME_LANDING_BASE="$base" SAQLUME_LANDING_FROM="$from" \
      SAQLUME_LANDING_TO="$(git rev-parse HEAD)" scripts/landing_check.sh) || exit 10
    [[ "$(git rev-parse main)" == "$from" ]] || continue
    git -C "$root/copy" merge -q --ff-only "$branch" && exit 0
    exit 2
  done
}

if [[ -n "$branch" ]]; then land & else INSIDE="$INSIDE $queue" "$@" & fi
child=$!
wait "$child"
code=$?
while [[ -n "$came" ]]; do
  came=""
  wait "$child" 2>/dev/null
  again=$?
  ((again == 127)) || code=$again
done
exit "$code"
''';
  static const list = 'macos/Flutter/NativeInputs.xcfilelist';
  static const _inputs = {
    'native/Package.swift': r'$(SRCROOT)/../native/Package.swift',
    'native/Sources/One.swift': r'$(SRCROOT)/../native/Sources/One.swift',
    'scripts/build_native.sh': r'$(SRCROOT)/../scripts/build_native.sh',
    'scripts/install-lid-grant.sh':
        r'$(SRCROOT)/../scripts/install-lid-grant.sh',
    'scripts/agent-versions.sh': r'$(SRCROOT)/../scripts/agent-versions.sh',
    'README.md': r'$(SRCROOT)/../README.md',
    'README.ru.md': r'$(SRCROOT)/../README.ru.md',
    'macos/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist':
        r'$(SRCROOT)/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist',
  };

  final Directory root = Directory(
    Directory.systemTemp.createTempSync('landing-').resolveSymbolicLinksSync(),
  );

  /// The main checkout.
  late final Directory copy = Directory('${root.path}/copy')..createSync();

  /// The worktree of [branch].
  Directory copyOf(String branch) =>
      Directory('${root.path}/copies/${branch.replaceAll('/', '-')}');

  void dispose() => root.deleteSync(recursive: true);

  String read(String path) => File('${root.path}/$path').readAsStringSync();

  void write(String path, String text, {Directory? into}) {
    final file = File('${(into ?? copy).path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (text.startsWith('#!')) Process.runSync('chmod', ['+x', file.path]);
  }

  /// A link at [path] to [target] of this repository: a file macOS has looked
  /// over already, see `stand_in.sh`.
  void link(String path, String target, {Directory? into}) {
    Link('${(into ?? copy).path}/$path')
        .createSync(File(target).absolute.path, recursive: true);
  }

  /// A program at [path] that does [body], in bash.
  void standIn(String path, String body, {Directory? into}) {
    write('$path.body', body, into: into);
    link(path, 'test/scripts/stand_in.sh', into: into);
  }

  /// What the stand-in of [what] does while it runs, in bash.
  void during(String what, String body) => write('on-$what', body, into: root);

  String git(List<String> arguments, {Directory? into}) {
    final result = Process.runSync('git', [
      '-C',
      (into ?? copy).path,
      ...arguments,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trim();
  }

  String at(String ref) => git(['rev-parse', ref]);

  void commit(String message, Map<String, String> files, {Directory? into}) {
    files.forEach((path, text) => write(path, text, into: into));
    git(['add', '-A'], into: into);
    git(['commit', '-q', '-m', message], into: into);
  }

  /// Commits [files] on [name], made from `main`, in a worktree of its own.
  void branch(String name, Map<String, String> files) {
    git(['worktree', 'add', '-q', '-b', name, copyOf(name).path, 'main']);
    commit(name, files, into: copyOf(name));
  }

  Map<String, String> get environment => {
    'PATH': '${root.path}/bin:/usr/bin:/bin:/usr/sbin:/sbin',
    'HOME': '${root.path}/home',
    'TMPDIR': root.path,
    'SAQLUME_RUN_BIN': '${root.path}/bin/saqlume-run',
    'SAQLUME_SHOW_PAUSE': '0.1',
  };

  /// Runs [script] with [environment] and [more], a null in which takes the
  /// variable away.
  ProcessResult run(
    String script,
    List<String> arguments, {
    Map<String, String?> more = const {},
  }) => Process.runSync(
    '/bin/bash',
    ['${copy.path}/scripts/$script', ...arguments],
    workingDirectory: copy.path,
    environment: {
      for (final MapEntry(:key, :value) in {...environment, ...more}.entries)
        key: ?value,
    },
    includeParentEnvironment: false,
  );

  Future<LandingRun> start(String script, List<String> arguments) async {
    final run = LandingRun(
      await Process.start(
        '/bin/bash',
        ['${copy.path}/scripts/$script', ...arguments],
        workingDirectory: copy.path,
        environment: environment,
        includeParentEnvironment: false,
      ),
    );
    // A case that failed half-way leaves it waiting at a gate.
    addTearDown(run.process.kill);
    return run;
  }

  List<String> get calls =>
      read('calls').split('\n').where((line) => line.isNotEmpty).toList();

  /// Who came to stand in a queue, in the order of coming: `<queue>: <label>`.
  List<String> get arrivals => exists('arrivals')
      ? read('arrivals').split('\n').where((line) => line.isNotEmpty).toList()
      : [];

  Future<void> arrived(String line, {int times = 1}) =>
      until(() => arrivals.where((arrival) => arrival == line).length >= times);

  /// Takes the place of [queue] and holds it till [open] is called with it.
  Future<void> hold(String queue) async {
    final holder = await Process.start(
      '${root.path}/bin/saqlume-run',
      [
        '--queue',
        queue,
        '--label',
        'held',
        '--',
        '/bin/bash',
        '-c',
        gate(queue),
      ],
      environment: environment,
      includeParentEnvironment: false,
    );
    addTearDown(holder.kill);
    await reached(queue);
  }

  bool exists(String path) =>
      FileSystemEntity.typeSync('${root.path}/$path') !=
      FileSystemEntityType.notFound;

  /// The pid of the show whose turn it is. The subshells of the script say its
  /// command line too, so it is the one no other of them started.
  int get turnPid {
    final list = Process.runSync('ps', ['-axww', '-o', 'pid=,ppid=,command=']);
    final turns = {
      for (final line in const LineSplitter().convert('${list.stdout}'))
        if (RegExp(r'^\s*(\d+)\s+(\d+)\s+(.*)$').firstMatch(line)
            case final found?
            when found[3]!.startsWith(
              RegExp(
                '\\S*bash \\S*${RegExp.escape(copy.path)}'
                '/scripts/show\\.sh --turn ',
              ),
            ))
          int.parse(found[1]!): int.parse(found[2]!),
    };
    return turns.keys.singleWhere((pid) => !turns.containsKey(turns[pid]));
  }

  /// Bash that says it is at [name] and stays there till [open] is called.
  String gate(String name) =>
      '''
touch "${root.path}/at-$name"
until [[ -e "${root.path}/open-$name" ]]; do sleep 0.05; done
''';

  Future<void> reached(String name) => until(() => exists('at-$name'));

  void open(String name) => write('open-$name', '', into: root);

  /// Bash that commits a file to `main` past every lock and ends the call with
  /// [code], once.
  String mergePast(String file, {int code = 0}) =>
      '''
if [[ ! -e "${root.path}/moved" ]]; then
  touch "${root.path}/moved"
  mkdir -p "\$(dirname "${copy.path}/$file")"
  echo past >"${copy.path}/$file"
  git -C "${copy.path}" add "$file"
  git -C "${copy.path}" commit -q -m past
  exit $code
fi
''';
}

/// A script under way, its output read as it comes.
class LandingRun {
  LandingRun(this.process) {
    for (final stream in [process.stdout, process.stderr]) {
      stream.transform(systemEncoding.decoder).listen(_output.write);
    }
  }

  final Process process;
  final _output = StringBuffer();

  String get output => '$_output';

  Future<void> says(String text) => until(() => output.contains(text));
}

/// Waits for [done], and fails after a minute without it.
Future<void> until(bool Function() done) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > const Duration(minutes: 1)) {
      fail('it did not come in a minute');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
