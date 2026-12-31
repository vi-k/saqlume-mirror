import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/cluster_test.py` on a repository of the case's own, with a
/// `cluster` and a `saqlume-run` that run their commands on this Mac. Their
/// home holds a made-up Flutter 9.9.9, which writes down the files it was
/// given and the machine. Nothing leaves this Mac.
///
/// What a case steers by lies in its folder: `busy-<machine>` keeps a machine
/// from giving a place, `cut-<machine>` holds back what its job says, and
/// `on-file` is run by the made-up Flutter at each file, `on-get` at `pub get`.
void main() {
  const golden = 'test/deep/golden_test.dart';
  const sandboxed = 'test/scripts/show_test.dart';
  const events = 'test/events_test.dart';
  final plain = [
    for (var i = 10; i < 58; i++)
      'test/${i.isEven ? 'even' : 'odd'}/t${i}_test.dart',
  ];
  late Directory root;
  late String repo;

  void write(String path, String text, {bool runs = false}) {
    File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (runs) Process.runSync('chmod', ['+x', '${root.path}/$path']);
  }

  String read(String path) {
    final file = File('${root.path}/$path');
    return file.existsSync() ? file.readAsStringSync() : '';
  }

  /// The files Flutter was given, all or those of [machine].
  List<String> given([String? machine]) => [
    for (final line in const LineSplitter().convert(read('given')))
      if (machine == null || line.startsWith('$machine ')) line.split(' ')[1],
  ];

  Map<String, String> environment(Map<String, String> more) => {
    for (final MapEntry(:key, :value) in Platform.environment.entries)
      if (!key.startsWith('SAQLUME_') && !key.startsWith('CHECK_')) key: value,
    'PATH': '${root.path}/bin:${Platform.environment['PATH']}',
    'HOME': '${root.path}/home',
    'CASE': root.path,
    'SAQLUME_RUN_BIN': '${root.path}/bin/saqlume-run',
    'CLUSTER_TEST_BEAT': '0.2',
    ...more,
  };

  Future<Process> start(
    List<String> arguments, {
    Map<String, String> more = const {},
  }) async {
    final script = await Process.start(
      '$repo/scripts/cluster_test.py',
      arguments,
      workingDirectory: repo,
      environment: environment(more),
      includeParentEnvironment: false,
    );
    // A case that ran out of time leaves it, and all it began.
    addTearDown(script.kill);
    return script;
  }

  Future<({int code, String said})> end(Process script) async {
    final said = await [
      script.stdout.transform(utf8.decoder).join(),
      script.stderr.transform(utf8.decoder).join(),
    ].wait;
    return (code: await script.exitCode, said: said.join());
  }

  Future<({int code, String said})> run(
    List<String> arguments, {
    Map<String, String> more = const {},
  }) async => end(await start(arguments, more: more));

  Future<void> until(bool Function() met, String what) async {
    final deadline = DateTime.now().add(const Duration(seconds: 40));
    while (!met()) {
      if (DateTime.now().isAfter(deadline)) fail('never: $what');
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }

  void commit() {
    for (final arguments in [
      ['init', '-q'],
      ['add', '-A'],
      [
        ...['-c', 'user.name=case', '-c', 'user.email=case@example.invalid'],
        ...['-c', 'core.hooksPath=/dev/null', '-c', 'commit.gpgsign=false'],
        ...['commit', '-q', '-m', 'start'],
      ],
    ]) {
      final git = Process.runSync('git', arguments, workingDirectory: repo);
      expect(git.exitCode, 0, reason: '${git.stderr}');
    }
  }

  setUp(() {
    root = Directory(
      Directory.systemTemp
          .createTempSync('cluster-test-case-')
          .resolveSymbolicLinksSync(),
    );
    repo = '${root.path}/repo';
    write('bin/cluster', r'''
#!/bin/bash
case "$1" in
  hosts)
    while [[ -e "$CASE/slow" && ! -e "$CASE/given" ]]; do sleep 0.03; done
    cat "$CASE/hosts"
    exit
    ;;
  stop)
    echo "stop $2" >>"$CASE/calls"
    [[ -e "$CASE/deaf" ]] && exit 1
    touch "$CASE/stopped-$2"
    # The run kills its call right after, and here the job is in its group: on
    # a Mac of its own the job lives on and cleans up after itself.
    for _ in {1..200}; do
      [[ -e "$CASE/ended-$2" ]] && break
      sleep 0.05
    done
    exit
    ;;
esac
mac="$2" command="$4" number=7
while ! mkdir "$CASE/job-$number" 2>/dev/null; do number=$((number + 1)); done
trap 'touch "$CASE/ended-$number"' EXIT
echo "$mac $number" >>"$CASE/jobs"
echo "[$number] ждёт свободный мак" >&2
while [[ -e "$CASE/busy-$mac" ]]; do
  if [[ -e "$CASE/stopped-$number" ]]; then
    echo "[$number] снята до старта" >&2
    exit 130
  fi
  sleep 0.05
done
echo "[$number] идёт на $mac" >&2
cp -R . "$CASE/job-$number/w"
cd "$CASE/job-$number/w"
[[ -d "$CASE/home-$mac" ]] && export HOME="$CASE/home-$mac"
CASE_MACHINE="$mac" bash -c "$command" > >(
  while IFS= read -r line; do
    while [[ -e "$CASE/cut-$mac" ]]; do sleep 0.05; done
    printf '%s\n' "$line"
  done
) &
job=$!
while kill -0 "$job" 2>/dev/null; do
  if [[ -e "$CASE/stopped-$number" ]]; then
    kill -TERM "$job"
    wait "$job"
    echo "[$number] остановлена" >&2
    exit 130
  fi
  sleep 0.05
done
wait "$job"
''', runs: true);
    write('bin/saqlume-run', r'''
#!/bin/bash
echo "saqlume-run $2" >>"$CASE/calls"
trap 'echo "left the queue" >>"$CASE/calls"; exit 143' TERM
while [[ -e "$CASE/busy-here" ]]; do sleep 0.05; done
trap - TERM
shift 3
if [[ -e "$CASE/outside" ]]; then
  export SAQLUME_RUN_STATE=outside
else
  export SAQLUME_RUN_PLACE=token
fi
CASE_MACHINE=here "$@" <&0 &
run=$!
trap 'kill -TERM $run; wait $run; echo "place given back" >>"$CASE/calls"; exit 143' TERM
while kill -0 "$run" 2>/dev/null; do
  if [[ -e "$CASE/owner-stops-here" ]]; then
    kill -TERM "$run"
    wait "$run"
    echo "saqlume-run: stopped by the owner" >&2
    exit 143
  fi
  sleep 0.05
done
wait "$run"
''', runs: true);
    write('home/fvm/versions/9.9.9/bin/flutter', r'''
#!/bin/bash
if [[ "$1" != test ]]; then
  if [[ -e "$CASE/on-get" ]]; then source "$CASE/on-get"; fi
  exit 0
fi
files=() id=0 code=0 success=true json=/dev/null alone=""
for argument in "$@"; do
  case "$argument" in
    json:*) json="${argument#json:}" ;;
    --concurrency=1) alone=" alone" ;;
    test/*) files+=("$argument") ;;
  esac
done
: >"$json"
for file in "${files[@]}"; do
  echo "$CASE_MACHINE $file$alone $TZ" >>"$CASE/given"
  result=success
  if [[ -e "$CASE/on-file" ]]; then source "$CASE/on-file"; fi
  id=$((id + 1))
  echo "{\"type\":\"suite\",\"suite\":{\"id\":$id,\"path\":\"$PWD/$file\"}}" >>"$json"
  [[ "$result" == none ]] && continue
  skipped=false
  [[ "$result" == skipped ]] && skipped=true result=success
  if [[ "$result" == failure ]]; then
    code=1 success=false
    echo "+0 -1: $PWD/$file: the one [E]"
  fi
  echo "{\"type\":\"testStart\",\"test\":{\"id\":$id,\"suiteID\":$id,\"name\":\"the one\"},\"time\":0}" >>"$json"
  echo "{\"type\":\"testDone\",\"testID\":$id,\"result\":\"$result\",\"hidden\":false,\"skipped\":$skipped,\"time\":${time:-1000}}" >>"$json"
done
echo "{\"type\":\"done\",\"success\":$success}" >>"$json"
exit "$code"
''', runs: true);
    write('hosts', 'mac: свободен\nmac2: занят\n');
    write('repo/pubspec.yaml', 'dependencies:\n  flutter:\n    sdk: flutter\n');
    write('repo/.github/workflows/ci.yml', 'env:\n  FLUTTER_VERSION: 9.9.9\n');
    write('repo/.gitignore', 'secret\ntest/**/failures/\n');
    write('repo/.cluster-test-here', '# no ps there\n$sandboxed  # ps\n');
    for (final test in [...plain, sandboxed]) {
      write('repo/$test', 'void main() {}\n');
    }
    // In halves: whole, they would make this file a golden, and one of folder
    // events, to the script and to scripts/check.sh.
    write(
      'repo/$golden',
      "matchesGolden"
          "File('one.png');\n",
    );
    write(
      'repo/$events',
      "@Tags(['fs"
          "events'])\n",
    );
    for (final script in ['cluster_test.py', 'check_queue.sh']) {
      write(
        'repo/scripts/$script',
        File('scripts/$script').readAsStringSync(),
        runs: true,
      );
    }
    commit();
  });

  tearDown(() => root.deleteSync(recursive: true));

  /// Each machine's first file waits until all of [machines] are at work.
  String together(List<String> machines) =>
      'touch "\$CASE/up-\$CASE_MACHINE"\n'
      'for machine in ${machines.join(' ')}; do\n'
      '  until [[ -e "\$CASE/up-\$machine" ]]; do sleep 0.03; done\n'
      'done\n';

  test('the portions are dealt right, whatever the machines do', () async {
    final result = await Process.run('python3', [
      'test/scripts/cluster_test_deal.py',
      'scripts/cluster_test.py',
    ]);

    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, 'dealt\n');
  });

  test('three free machines share the suite', () async {
    write('on-file', together(['here', 'mac', 'mac2']));

    final result = await run([]);

    expect(result.code, 0, reason: result.said);
    // A Mac that came to a taken portion may have begun it.
    expect(given().toSet(), {...plain, golden, sandboxed, events});
    expect(given('here'), containsAll([sandboxed, events]));
    expect(given('mac2'), isNot(contains(golden)));
    expect(read('given'), contains('here $events alone UTC'));
    expect(
      read('given'),
      isNot(matches(RegExp(r'^mac.* alone', multiLine: true))),
    );
    expect(result.said, contains('all tests passed: files: 51, passed: 51'));
  });

  test('busy Macs are left once this one took all', () async {
    write('busy-mac', '');
    write('busy-mac2', '');
    write('on-file', r'until grep -q mac2 "$CASE/jobs"; do sleep 0.03; done');

    final result = await run([]);

    expect(result.code, 0, reason: result.said);
    expect(given('here'), hasLength(51));
    expect(read('calls'), allOf(contains('stop 7\n'), contains('stop 8\n')));
  });

  test('named late, a Mac still stands in its queue', () async {
    write('slow', '');
    write('on-file', r'until grep -q mac2 "$CASE/jobs"; do sleep 0.03; done');

    final result = await run(plain);

    expect(result.code, 0, reason: result.said);
  });

  test('with this Mac busy the others do all, and it leaves the queue '
      'before the last of them ends', () async {
    write('busy-here', '');
    write('on-file', r'''
if [[ "$file" == test/even/t10_test.dart ]]; then
  until grep -q 'left the queue' "$CASE/calls"; do sleep 0.03; done
fi
''');

    final result = await run(['test/even', 'test/odd', 'test/deep']);

    expect(result.code, 0, reason: result.said);
    expect(given().toSet(), {...plain, golden});
    expect(given('here'), isEmpty);
  });

  test('a Mac that comes to a portion of another is stopped', () async {
    // Four portions: the Mac does the last and comes to the three of this one,
    // which gets its place with the Mac at its first.
    write('busy-here', '');
    write('on-file', '''
${together(['here', 'mac'])}
if [[ "\$CASE_MACHINE" == here ]]; then
  until grep -q stop "\$CASE/calls"; do sleep 0.03; done
fi
''');
    final script = await start([
      ...['--on', 'here', '--on', 'mac'],
      ...plain.take(16),
    ]);
    final ended = end(script);
    await until(() => given('mac').isNotEmpty, 'the Mac begins');
    File('${root.path}/busy-here').deleteSync();

    final result = await ended;

    expect(result.code, 0, reason: result.said);
    expect(given().toSet(), plain.take(16).toSet());
    expect(given('here'), hasLength(12));
    expect(read('calls'), contains('stop 7\n'));
  });

  test('the portion of a silent Mac goes to another, and the first result '
      'is the one that counts', () async {
    write('on-file', r'''
if [[ "$CASE_MACHINE" == mac ]]; then
  touch "$CASE/cut-mac"
  until grep -q here "$CASE/given"; do sleep 0.03; done
  result=failure
fi
''');
    write('busy-here', '');
    final script = await start(
      ['--on', 'here', '--on', 'mac', plain.first],
      more: {'CLUSTER_TEST_LOST': '1'},
    );
    final ended = end(script);
    await until(() => given('mac').isNotEmpty, 'the Mac begins');
    File('${root.path}/busy-here').deleteSync();

    final result = await ended;

    expect(result.code, 0, reason: result.said);
    expect(given(), [plain.first, plain.first]);
    expect(result.said, contains('mac: silent for 1 s'));
    expect(read('calls'), contains('stop 7\n'));
  });

  test('a Mac silent for good is not waited for', () async {
    write('on-file', r'''
touch "$CASE/cut-mac"
until grep -q stop "$CASE/calls"; do sleep 0.03; done
''');

    final result = await run(
      ['--on', 'mac', plain.first],
      more: {'CLUSTER_TEST_LOST': '1', 'CLUSTER_TEST_GONE': '2'},
    );

    expect(result.code, 2, reason: result.said);
    expect(result.said, contains('NO RESULT ${plain.first}'));
    expect(result.said, contains('mac: out of this run: silent for 2 s'));
  });

  test('a Mac that cannot get the packages is sent nothing more', () async {
    write('hosts', 'mac: свободен\n');
    write('busy-here', '');
    write('on-get', r'''
if [[ "$CASE_MACHINE" == mac ]]; then touch "$CASE/got"; exit 1; fi
''');
    final script = await start([plain.first]);
    final ended = end(script);
    await until(() => File('${root.path}/got').existsSync(), 'it tries');
    // Time enough for one more job, were it sent.
    await Future<void>.delayed(const Duration(seconds: 2));
    File('${root.path}/busy-here').deleteSync();

    final result = await ended;

    expect(result.code, 0, reason: result.said);
    expect(given(), [plain.first]);
    expect(read('jobs'), 'mac 7\n');
  });

  test(
    'this Mac gives its place back once it cannot get the packages',
    () async {
      write('on-get', r'''
if [[ "$CASE_MACHINE" == here ]]; then touch "$CASE/got"; exit 1; fi
until [[ -e "$CASE/got" ]]; do sleep 0.03; done
''');
      write('on-file', r'''
until grep -q "place given back" "$CASE/calls"; do sleep 0.03; done
''');

      final result = await run([
        ...['--on', 'here', '--on', 'mac'],
        ...plain.take(16),
      ]);

      expect(result.code, 0, reason: result.said);
      expect(given('here'), isEmpty);
      expect(result.said, contains('here: out of this run: flutter pub get'));
    },
  );

  test('a job that could not be stopped is named', () async {
    write('deaf', '');
    write('busy-mac', '');
    write('on-file', r'until grep -q mac "$CASE/jobs"; do sleep 0.03; done');

    final result = await run(['--on', 'here', '--on', 'mac', plain.first]);

    expect(result.code, 0, reason: result.said);
    expect(
      result.said,
      contains('mac: job 7 may still go there: cluster stop 7'),
    );
  });

  for (final (where, order) in [
    ('here', r'touch "$CASE/owner-stops-here"'),
    ('mac', r'touch "$CASE/stopped-7"'),
  ]) {
    test('the owner stopped it on $where: all of it ends', () async {
      write('on-file', '''
${together(['here', 'mac'])}
[[ "\$CASE_MACHINE" == $where ]] && $order
exec sleep 60
''');

      final result = await run(['--on', 'here', '--on', 'mac', ...plain]);

      expect(result.code, 143, reason: result.said);
      expect(result.said, contains('the owner stopped the run on $where'));
      expect(read('jobs'), 'mac 7\n');
      expect('saqlume-run'.allMatches(read('calls')), hasLength(1));
      if (where == 'here') expect(read('calls'), contains('stop 7\n'));
    });
  }

  test('interrupted, it stops all it began and leaves no folder', () async {
    write('on-file', '''
${together(['here', 'mac'])}
echo \$\$ >>"\$CASE/pids"
exec sleep 60
''');
    write('tmp/.keep', '');
    final script = await start(
      ['--on', 'here', '--on', 'mac', ...plain],
      more: {'TMPDIR': '${root.path}/tmp'},
    );
    final ended = end(script);
    List<String> pids() => const LineSplitter().convert(read('pids'));
    // Three lanes of this Mac and the other one.
    await until(() => pids().length == 4, 'all at work');

    script.kill();

    final result = await ended;
    expect(result.code, 143, reason: result.said);
    expect(read('calls'), contains('stop 7\n'));
    await until(
      () => pids().every(
        (pid) => Process.runSync('kill', ['-0', pid]).exitCode != 0,
      ),
      'what it began is gone',
    );
    expect(Directory('${root.path}/tmp').listSync().map((e) => e.path), [
      '${root.path}/tmp/.keep',
    ]);
  });

  test('a failed case is named with its machine, log and picture', () async {
    write('on-file', r'''
if [[ "$file" == *golden* ]]; then
  mkdir -p test/deep/failures && echo pixels >test/deep/failures/one.png
  result=failure
fi
''');

    final result = await run(['--on', 'mac', golden, plain.first]);

    expect(result.code, 1, reason: result.said);
    expect(
      result.said,
      matches(
        RegExp(
          'FAILED $golden on mac, (.*/cluster-test/.*-mac.log)\n  the one\n',
        ),
      ),
    );
    expect(
      result.said,
      contains('tests failed: files: 2, passed: 1, failed: 1'),
    );
    final log = RegExp(r'on mac, (\S+)').firstMatch(result.said)!.group(1)!;
    expect(File(log).readAsStringSync(), contains('the one [E]'));
    expect(read('repo/test/deep/failures/one.png'), 'pixels\n');
  });

  test('a run that broke off is given to another machine', () async {
    write('on-file', r'[[ "$CASE_MACHINE" == mac ]] && exit 1');
    write('busy-here', '');
    final script = await start(['--on', 'here', '--on', 'mac', plain.first]);
    final ended = end(script);
    await until(() => given('mac').isNotEmpty, 'the Mac begins');
    File('${root.path}/busy-here').deleteSync();

    final result = await ended;

    expect(result.code, 0, reason: result.said);
    expect(given('here'), [plain.first]);
    expect(given('mac'), [plain.first]);
  });

  test('broken off twice, it is no pass', () async {
    write('on-file', 'exit 0\n');

    final result = await run(['--on', 'here', plain.first]);

    expect(result.code, 2, reason: result.said);
    expect(given(), hasLength(2));
    expect(
      result.said,
      contains('NO RESULT ${plain.first}: the run broke off twice'),
    );
  });

  test(
    'broken off on two machines, the later log is named, with its end',
    () async {
      write('on-file', r'''
echo "broken on $CASE_MACHINE"
exit 1
''');
      write('busy-here', '');
      final script = await start(['--on', 'here', '--on', 'mac', plain.first]);
      final ended = end(script);
      await until(() => given('mac').isNotEmpty, 'the Mac begins');
      File('${root.path}/busy-here').deleteSync();

      final result = await ended;

      expect(result.code, 2, reason: result.said);
      expect(
        result.said,
        matches(RegExp('NO RESULT ${plain.first}: .*/01-here.log')),
      );
      expect(result.said, contains('\n  broken on here\n'));
    },
  );

  test('a worker that fails itself says so', () async {
    write('on-file', r'chmod -x "$0"');

    final result = await run(['--on', 'here', ...plain.take(20)]);

    expect(result.code, 2, reason: result.said);
    expect(result.said, contains('the run broke off twice'));
  });

  test('a file where no case ran is no pass, unless it is for another '
      'system', () async {
    write('repo/$golden', "@TestOn('linux')\nlibrary;\n");
    write('on-file', r'[[ "$file" == *golden* ]] && result=none');

    final foreign = await run(['--on', 'here', golden, plain.first]);
    expect(foreign.code, 0, reason: foreign.said);
    expect(
      foreign.said,
      contains('for another system (@TestOn), not run: $golden'),
    );

    write('on-file', r'[[ "$file" == *t10* ]] && result=none');
    final silent = await run(['--on', 'here', golden, plain.first]);
    expect(silent.code, 2, reason: silent.said);
    expect(
      silent.said,
      contains('NO RESULT ${plain.first}: no case ran on here'),
    );
  });

  test('the files that took longest are parted and go first', () async {
    // Of one size, so nothing but the time tells them apart.
    final long = [plain[3], plain[6]];
    write('on-file', """
time=1000
[[ "\$file" == ${long[0]} || "\$file" == ${long[1]} ]] && time=90000
""");
    final files = ['--on', 'mac', ...plain.take(8)];
    expect((await run(files)).code, 0);
    expect(
      read('repo/.git/cluster-test/times.json'),
      contains('"${long[0]}": 90.0'),
    );
    File('${root.path}/given').deleteSync();

    final result = await run(files);

    expect(result.code, 0, reason: result.said);
    expect({given()[0], given()[4]}, long.toSet());
  });

  test('skipped cases are counted', () async {
    write('on-file', 'result=skipped\n');

    final result = await run(['--on', 'here', plain.first]);

    expect(result.code, 0, reason: result.said);
    expect(result.said, contains('files: 1, passed: 0, skipped: 1'));
  });

  test('what no machine of the run may take is no pass', () async {
    final result = await run(['--on', 'mac2', golden, sandboxed, plain.first]);

    expect(result.code, 2, reason: result.said);
    expect(given(), [plain.first]);
    expect(
      result.said,
      contains('NO RESULT $golden: no machine could take it'),
    );
    expect(
      result.said,
      contains('NO RESULT $sandboxed: no machine could take it'),
    );
  });

  test('git settings name files of this Mac too', () async {
    Process.runSync('git', [
      ...['config', '--add', 'cluster-test.here', plain.first],
    ], workingDirectory: repo);

    final result = await run(['--on', 'mac', plain.first, plain.last]);

    expect(result.code, 2, reason: result.said);
    expect(given('mac'), [plain.last]);
  });

  test('all test the code of the start, without what git ignores', () async {
    write('repo/${plain[0]}', '// edited\n');
    write('repo/test/even/new_test.dart', '// new\n');
    write('repo/secret', 'mine\n');
    File('$repo/${plain[2]}').deleteSync();
    write('busy-here', '');
    write('on-file', r'cat "$file" >>"$CASE/seen-$CASE_MACHINE"');
    final script = await start([
      '--on',
      'here',
      plain[0],
      'test/even/new_test.dart',
    ]);
    final ended = end(script);
    await until(() => read('calls').isNotEmpty, 'it waits for a place');
    write('repo/${plain[0]}', '// edited later\n');
    File('${root.path}/busy-here').deleteSync();

    final here = await ended;
    expect(here.code, 0, reason: here.said);
    expect(read('seen-here'), '// edited\n// new\n');

    write('repo/${plain[0]}', '// edited\n');
    final mac = await run(['--on', 'mac']);
    expect(mac.code, 2, reason: mac.said);
    expect(given('mac'), isNot(contains(plain[2])));
    expect(File('${root.path}/job-7/w/pubspec.yaml').existsSync(), isTrue);
    expect(File('${root.path}/job-7/w/secret').existsSync(), isFalse);
  });

  test('git answers about the snapshot, and the copy of the owner stays as '
      'it is', () async {
    write('repo/test/even/new_test.dart', '// new\n');
    write('repo/.gitignore', 'secret\nnot_*\n');
    write('repo/not_ignored', 'known to git all the same\n');
    Process.runSync('git', [
      'add',
      '-f',
      'not_ignored',
    ], workingDirectory: repo);
    final index = File('$repo/.git/index').readAsBytesSync();
    final head = File('$repo/.git/HEAD').readAsStringSync();
    write('on-file', r'''
{ git ls-files; echo "changed: $(git status --short)"; git log --format=%s; } \
  >"$CASE/git-$CASE_MACHINE" 2>&1
''');

    for (final machine in ['here', 'mac']) {
      final result = await run(
        ['--on', machine, plain.first],
        // As a hook of git calls it.
        more: {'GIT_DIR': '$repo/.git', 'GIT_INDEX_FILE': '$repo/.git/index'},
      );

      expect(result.code, 0, reason: result.said);
      final said = const LineSplitter().convert(read('git-$machine'));
      expect(
        said,
        containsAll([
          plain.first,
          'test/even/new_test.dart',
          'not_ignored',
          'changed: ',
          'snapshot',
        ]),
      );
    }
    expect(File('$repo/.git/index').readAsBytesSync(), index);
    expect(File('$repo/.git/HEAD').readAsStringSync(), head);
    expect(Directory('${root.path}/job-7/w/.git').existsSync(), isFalse);
  });

  test('two runs of one copy keep their logs apart', () async {
    write('on-file', r'''
echo x >>"$CASE/both"
until (($(wc -l <"$CASE/both") >= 2)); do sleep 0.03; done
''');

    final results = await [
      run(['--on', 'here', plain.first]),
      run(['--on', 'here', plain.first]),
    ].wait;

    expect(results.map((r) => r.code), [0, 0], reason: results.first.said);
    final logs = {
      for (final r in results)
        RegExp(r'logs: (\S+)').firstMatch(r.said)!.group(1),
    };
    expect(logs, hasLength(2));
    expect(
      logs.every((path) => Directory(path!).listSync().length == 1),
      isTrue,
    );
  });

  test('from a plain terminal it stands in the queue of files', () async {
    write('outside', '');

    final result = await run(
      ['--on', 'here', plain.first],
      more: {'CHECK_QUEUE_DIR': '${root.path}/slots', 'CHECK_SLOTS': '1'},
    );

    expect(result.code, 0, reason: result.said);
    expect(result.said, contains('here: check slot 1 of 1 taken'));
    expect(read('slots/1'), 'tests of repo\n');
  });

  test('a Mac without that Flutter is out, and the rest go on', () async {
    write('home-mac/.keep', '');
    write(
      'bin/flutter',
      '#!/bin/bash\ntouch "\$CASE/asked"\necho "Flutter 1.0.0"\n',
      runs: true,
    );
    write('on-file', r'''
until [[ -e "$CASE/asked" ]]; do sleep 0.03; done
sleep 0.2
''');

    final result = await run(['--on', 'here', '--on', 'mac', ...plain]);

    expect(result.code, 0, reason: result.said);
    expect(result.said, contains('mac took no part or left: no Flutter 9.9.9'));
    expect(result.said, contains('cluster --on mac fvm install 9.9.9'));
  });

  test('without `cluster` this Mac does it alone', () async {
    write('hosts', '');

    final result = await run([plain.first]);

    expect(result.code, 0, reason: result.said);
    expect(given('here'), [plain.first]);
  });

  test('only the projects allowed leave this Mac', () async {
    final other = Directory('${root.path}/work/other')
      ..createSync(recursive: true);
    Process.runSync('git', ['init', '-q'], workingDirectory: other.path);
    write(
      'work/other/pubspec.yaml',
      'dependencies:\n  flutter:\n    sdk: flutter\n',
    );
    write('work/other/.fvmrc', '{"flutter": "9.9.9"}\n');
    write('work/other/test/a_test.dart', 'void main() {}\n');
    Future<ProcessResult> there(Map<String, String> more) => Process.run(
      '$repo/scripts/cluster_test.py',
      ['--on', 'mac'],
      workingDirectory: other.path,
      environment: environment(more),
      includeParentEnvironment: false,
    );

    final refused = await there({});
    expect(refused.exitCode, 2);
    expect(refused.stderr, contains('ask the owner'));
    expect(read('jobs'), isEmpty);

    final taken = await there({'CLUSTER_TEST_PROJECTS': '${root.path}/work'});
    expect(taken.exitCode, 0, reason: '${taken.stdout}${taken.stderr}');
    expect(given('mac'), ['test/a_test.dart']);
  });
}
