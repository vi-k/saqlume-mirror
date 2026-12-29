import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/cluster_test.py` on a repository of the case's own, with a
/// `cluster` that runs the job in a copy of the folder on this Mac: its home
/// holds a made-up Flutter 9.9.9, which writes down the files it was given.
/// Nothing leaves this Mac.
void main() {
  const plain = [
    'test/a_test.dart',
    'test/b_test.dart',
    'test/deep/c_test.dart',
    'test/deep/d_test.dart',
    'test/deep/e_test.dart',
  ];
  const golden = 'test/deep/golden_test.dart';
  const sandboxed = 'test/scripts/show_test.dart';
  const events = 'test/events_test.dart';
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

  void hosts({required bool mac, required bool mac2}) {
    String state(bool free) => free ? 'свободен' : 'занят';
    write('hosts', 'mac: ${state(mac)}\nmac2: ${state(mac2)}\n');
  }

  /// The files Flutter was given on [mac].
  List<String> given(String mac) =>
      const LineSplitter().convert(read('given-$mac'));

  Map<String, String> environment() => {
    'PATH': '${root.path}/bin:${Platform.environment['PATH']}',
    'CASE': root.path,
  };

  Future<ProcessResult> run([List<String> arguments = const []]) => Process.run(
    '$repo/scripts/cluster_test.py',
    arguments,
    workingDirectory: repo,
    environment: environment(),
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('cluster-test-case-');
    repo = '${root.path}/repo';
    write('bin/cluster', r'''
#!/bin/bash
case "$1" in
  hosts) cat "$CASE/hosts" ;;
  stop) echo "stop $2" >>"$CASE/calls" ;;
  --on)
    echo "[7] идёт на $2"
    cp -R . "$CASE/job-$2"
    (cd "$CASE/job-$2" && CASE_MAC="$2" HOME="$CASE/home" bash -c "$3")
    code=$?
    mkdir -p cluster-out && cp -R "$CASE/job-$2/cluster-out/." cluster-out
    (cd "$CASE/job-$2" && find . -path '*/failures/*' -type f) |
      while read -r file; do
        mkdir -p "$(dirname "$file")" && cp "$CASE/job-$2/$file" "$file"
      done
    exit "$code"
    ;;
esac
''', runs: true);
    write('home/fvm/versions/9.9.9/bin/flutter', r'''
#!/bin/bash
[[ "$1" == test ]] || exit 0
for argument in "$@"; do
  [[ "$argument" == test/* ]] && echo "$argument" >>"$CASE/given-$CASE_MAC"
done
if [[ -e "$CASE/on-test" ]]; then source "$CASE/on-test"; fi
echo '+3: All tests passed!'
''', runs: true);
    hosts(mac: true, mac2: true);
    write('repo/.github/workflows/ci.yml', 'env:\n  FLUTTER_VERSION: 9.9.9\n');
    write('repo/.gitignore', '/build/\nsecret\ntest/**/failures/\n');
    for (final test in [...plain, sandboxed]) {
      write('repo/$test', 'void main() {}\n');
    }
    write('repo/$golden', "matchesGoldenFile('one.png');\n");
    write('repo/$events', "@Tags(['fsevents'])\n");
    write(
      'repo/scripts/cluster_test.py',
      File('scripts/cluster_test.py').readAsStringSync(),
      runs: true,
    );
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
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('two free Macs share the suite, and what stays is named', () async {
    final result = await run();

    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect([...given('mac'), ...given('mac2')]..sort(), [...plain, golden]);
    expect(given('mac2'), isNotEmpty);
    expect(given('mac'), contains(golden));
    expect(result.stdout, contains('$sandboxed (the sandbox of cluster)'));
    expect(result.stdout, contains('$events (folder events, run alone)'));
  });

  test('the code goes as it stands, without what git ignores', () async {
    write('repo/test/a_test.dart', '// edited\n');
    write('repo/test/new_test.dart', '// new\n');
    write('repo/secret', 'mine\n');
    File('$repo/test/b_test.dart').deleteSync();

    final result = await run(['--on', 'mac']);

    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(read('job-mac/test/a_test.dart'), '// edited\n');
    expect(given('mac'), contains('test/new_test.dart'));
    expect(given('mac'), isNot(contains('test/b_test.dart')));
    expect(File('${root.path}/job-mac/secret').existsSync(), isFalse);
  });

  test('a failed case is named, its log and picture come back', () async {
    write('on-test', r'''
if [[ "$CASE_MAC" == mac ]]; then
  mkdir -p test/deep/failures && echo pixels >test/deep/failures/one.png
  echo "+1 -1: /Users/x/jobs/7/w/test/deep/golden_test.dart: the one [E]"
  echo '+2 -1: Some tests failed.'
  exit 1
fi
''');

    final result = await run();

    expect(result.exitCode, 1, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, contains('  test/deep/golden_test.dart: the one\n'));
    expect(result.stdout, contains('mac2: +3: All tests passed!'));
    expect(read('repo/build/cluster-test/mac.log'), contains('the one [E]'));
    expect(read('repo/test/deep/failures/one.png'), 'pixels\n');
  });

  test('a pass with cases skipped is a pass, and says so', () async {
    write('on-test', r'''
echo '+3 ~5: 5 skipped tests.'
echo '+3 ~5: All other tests passed!'
exit 0
''');

    final result = await run(['--on', 'mac', plain.first]);

    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, contains('mac: +3 ~5: All other tests passed!'));
  });

  test('a run cut short is no pass', () async {
    write('on-test', 'exit 0\n');

    final result = await run([plain.first]);

    expect(result.exitCode, 2, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, contains('no result'));
  });

  test('goldens wait for their Mac while it is busy', () async {
    hosts(mac: false, mac2: true);

    final result = await run();

    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(given('mac'), contains(golden));
    expect(given('mac2'), isNot(contains(golden)));
    expect(given('mac2'), isNotEmpty);
  });

  test('no Flutter of that version there: no run, and how to get it', () async {
    Directory('${root.path}/home/fvm').deleteSync(recursive: true);

    final result = await run([plain.first]);

    expect(result.exitCode, 2, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, contains('fvm install 9.9.9'));
  });

  test('files that cannot run there are refused, not skipped', () async {
    final result = await run([sandboxed]);

    expect(result.exitCode, 2);
    expect(result.stderr, contains(sandboxed));
    expect(given('mac'), isEmpty);
  });

  test('stopped, it stops its job', () async {
    write('on-test', r'''
echo up >"$CASE/up"
for ((i = 0; i < 300; i++)); do
  [[ -e "$CASE/calls" ]] && exit 1
  sleep 0.1
done
''');
    final script = await Process.start(
      '$repo/scripts/cluster_test.py',
      ['--on', 'mac', plain.first],
      workingDirectory: repo,
      environment: environment(),
    );
    final said = [
      script.stdout.drain<void>(),
      script.stderr.drain<void>(),
    ].wait;
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!File('${root.path}/up').existsSync()) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'no job');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    script.kill();

    expect(await script.exitCode, 143);
    await said;
    expect(read('calls'), 'stop 7\n');
  });
}
