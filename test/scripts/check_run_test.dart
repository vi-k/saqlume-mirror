@TestOn('mac-os')
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'landing_repo.dart' show LandingRun, until;

/// `scripts/check.sh` itself, on a repository of the case's own, with stand-ins
/// for the tools it calls: which steps it runs, which it runs twice, and what
/// it leaves out because another run passed the same code.
void main() {
  late Directory root;
  late Directory copy;

  void write(String path, String text) {
    final file = File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (text.startsWith('#!')) Process.runSync('chmod', ['+x', file.path]);
  }

  void git(List<String> arguments) {
    final result = Process.runSync('git', ['-C', copy.path, ...arguments]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  setUp(() {
    root = Directory(
      Directory.systemTemp
          .createTempSync('check-run-')
          .resolveSymbolicLinksSync(),
    );
    addTearDown(() => root.deleteSync(recursive: true));
    copy = Directory('${root.path}/copy');
    // Each writes down its name and words; `on-<words>`, when the case gives
    // one, is what happens during the call.
    String standIn(String name) =>
        '''
#!/bin/bash
words="$name\${*:+ \$*}"
[[ "\$words" == *version ]] && exit 0
echo "\$words" >>"${root.path}/calls"
on="${root.path}/on-\${words// /-}"
if [[ -e "\$on" ]]; then source "\$on"; fi
exit 0
''';
    write('calls', '');
    for (final tool in ['flutter', 'dart', 'swift', 'xcodebuild']) {
      write('bin/$tool', standIn(tool));
    }
    for (final script in [
      'prewarm_hook.sh',
      'reap_test_helpers.sh',
      'verify_bundle.sh',
    ]) {
      write('copy/scripts/$script', '#!/bin/bash\n');
    }
    write(
      'copy/scripts/swift_test_shards.sh',
      '#!/bin/bash\necho "shards \$SWIFT_TEST_SHARDS" >>"${root.path}/calls"\n',
    );
    for (final script in ['check.sh', 'check_cache.sh', 'check_queue.sh']) {
      write('copy/scripts/$script', File('scripts/$script').readAsStringSync());
    }
    write('copy/.gitignore', '.check.log\n');
    write('copy/lib/main.dart', '// main\n');
    write('copy/native/Core.swift', '// core\n');
    write('copy/packages/xterm2/core/pubspec.yaml', 'name: core\n');
    write('copy/packages/wayland_native_view/pubspec.yaml', 'name: wnv\n');
    // The tag not whole here: scripts/check.sh would take this very file for
    // one of the folder events' and run it a second time.
    const tag =
        'fs'
        'events';
    write('copy/test/events_test.dart', "@Tags(['$tag'])\n");
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'case']);
    git(['config', 'user.email', 'case@example.invalid']);
    git(['config', 'core.hooksPath', '/dev/null']);
    git(['config', 'commit.gpgsign', 'false']);
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'start']);
  });

  List<String> calls(String words) => [
    for (final line in File('${root.path}/calls').readAsLinesSync())
      if (line.startsWith(words)) line,
  ];

  Future<LandingRun> start(
    List<String> options, {
    String? at,
    Map<String, String> environment = const {},
  }) async {
    final run = LandingRun(
      await Process.start(
        '/bin/bash',
        ['${at ?? copy.path}/scripts/check.sh', '--no-coverage', ...options],
        environment: {
          'PATH': '${root.path}/bin:/usr/bin:/bin:/usr/sbin:/sbin',
          'HOME': root.path,
          'TMPDIR': root.path,
          'SAQLUME_RUN_BIN': '',
          'CHECK_QUEUE_DIR': '${root.path}/queue',
          'CHECK_SLOTS': '1',
          ...environment,
        },
        includeParentEnvironment: false,
      ),
    );
    addTearDown(run.process.kill);
    return run;
  }

  /// Makes the first call of [words] fail, or its first [times].
  void failing(String words, {int times = 1}) =>
      write('on-${words.replaceAll(' ', '-')}', '''
if ((\$(grep -cxF "\$words" "${root.path}/calls") <= $times)); then
  echo "00:01 +1 -1: test/a_test.dart: \$words [E]"
  exit 1
fi
''');

  const suite = 'flutter test --exclude-tags fsevents';

  test(
    'code another passed while the run waited is not checked again',
    () async {
      git(['worktree', 'add', '-q', '--detach', '${root.path}/other']);
      // The only place, held by a run of somebody's.
      final holder = await Process.start('perl', [
        '-e',
        r'use Fcntl qw(:flock O_RDWR O_CREAT); mkdir $ARGV[0]; '
            r'sysopen(my $f, "$ARGV[0]/1", O_RDWR | O_CREAT) or die; '
            r'flock($f, LOCK_EX) or die; $| = 1; print "held\n"; sleep 170;',
        '${root.path}/queue',
      ]);
      addTearDown(holder.kill);
      await holder.stdout.first;

      final waiting = await start([]);
      await waiting.says('waiting for a check slot');
      final other = await start(['--no-queue'], at: '${root.path}/other');
      expect(await other.process.exitCode, 0);
      expect(calls(suite), hasLength(1));
      holder.kill();

      expect(await waiting.process.exitCode, 0);
      await waiting.says('all checks passed');
      expect(waiting.output, contains('passed before on the same code'));
      expect(waiting.output, isNot(contains('▸')));
      expect(calls(suite), hasLength(1));
      expect(calls('xcodebuild test'), hasLength(1));
    },
  );

  test('changed code is checked by the parts that read it', () async {
    final first = await start(['--no-queue']);
    expect(await first.process.exitCode, 0);
    write('copy/lib/main.dart', '// edited\n');
    final second = await start(['--no-queue']);
    expect(await second.process.exitCode, 0);
    expect(calls(suite), hasLength(2));
    // The Swift part does not read it.
    expect(calls('shards'), hasLength(1));
  });

  test('--retry: what passed on the second try is named and counts', () async {
    failing(suite);
    failing('flutter analyze');
    final run = await start(['--no-queue', '--retry']);
    expect(await run.process.exitCode, 0);
    await run.says('all checks passed');
    expect(
      run.output,
      contains(
        'passed on the second try: flutter test\n'
        '  00:01 +1 -1: test/a_test.dart: $suite [E]',
      ),
    );
    expect(run.output, contains('passed on the second try: flutter analyze'));
    expect(calls(suite), hasLength(2));
    // Written down as passed.
    final again = await start(['--no-queue']);
    expect(await again.process.exitCode, 0);
    expect(calls(suite), hasLength(2));
  });

  test('--retry: what fails twice is red, and is tried no more', () async {
    failing(suite, times: 9);
    failing('flutter analyze');
    final run = await start(['--no-queue', '--retry']);
    expect(await run.process.exitCode, 1);
    await run.says('full output');
    expect(run.output, contains('failed: flutter test'));
    // Under it what failed for good, and not what passed after all.
    final summary = run.output.split('failed: flutter test').last;
    expect(summary, contains('a_test.dart: $suite [E]'));
    expect(summary, isNot(contains('flutter analyze [E]')));
    expect(calls(suite), hasLength(2));
  });

  test('without --retry a step is run once', () async {
    failing(suite);
    final run = await start(['--no-queue']);
    expect(await run.process.exitCode, 1);
    expect(calls(suite), hasLength(1));
  });

  test('--retry: a tester left behind stays a failure', () async {
    Link('${root.path}/bin/flutter_tester').createSync('/bin/sleep');
    write(
      'on-${suite.replaceAll(' ', '-')}',
      '("${root.path}/bin/flutter_tester" 60 >/dev/null 2>&1 &)\n',
    );
    final run = await start(['--no-queue', '--retry']);
    expect(await run.process.exitCode, 1);
    await run.says('failed: ');
    expect(run.output, contains('failed: no flutter_tester left behind'));
  });

  test('past the queue the shards are those the caller names', () async {
    final run = await start(
      ['--no-queue'],
      environment: {'SWIFT_TEST_SHARDS': '3', 'CHECK_SLOT_CPUS': '5'},
    );
    expect(await run.process.exitCode, 0);
    expect(calls('shards'), ['shards 3']);
  });

  test('the place is let go at the end', () async {
    final run = await start([]);
    expect(await run.process.exitCode, 0);
    await run.says('all checks passed');
    await until(
      () =>
          Process.runSync('pgrep', ['-f', '${root.path}/queue']).exitCode != 0,
    );
  });
}
