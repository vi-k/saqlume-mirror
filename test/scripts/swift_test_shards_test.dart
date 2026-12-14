import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/swift_test_shards.sh` runs the native package's XCTest cases in
/// shards, one xctest process each, all at once (task 145). These cases stand
/// the script in a folder of its own with a made-up `swift` and `xcrun` first
/// in PATH: the list is theirs, and each xctest call writes down what it was
/// given, so a case reads how the cases were dealt and what each process was
/// told. TrackerWatchEventsTests is not dealt: it runs after the shards,
/// alone (task 253).
void main() {
  final script = File('scripts/swift_test_shards.sh').absolute.path;
  late Directory root;
  late String bin;
  late String calls;

  const cases = [
    'SaqlumeCoreTests.ATests/testOne',
    'SaqlumeCoreTests.ATests/testTwo',
    'SaqlumeCoreTests.ATests/testThree',
    'SaqlumeCoreTests.BTests/testOne',
    'SaqlumeCoreTests.BTests/testTwo',
    'SaqlumeCoreTests.CTests/testOne',
    'SaqlumeCoreTests.CTests/testTwo',
  ];

  /// The class that runs alone, after the shards.
  const alone = 'SaqlumeCoreTests.TrackerWatchEventsTests/testHears';
  const swiftTesting = [
    'SaqlumeCoreTests.Suite/first()',
    'SaqlumeCoreTests.Suite/second()',
  ];

  setUp(() {
    root = Directory.systemTemp.createTempSync('shards-');
    bin = '${root.path}/native/.build/debug';
    calls = '${root.path}/calls';
    Directory('$bin/SaqlumeNativePackageTests.xctest')
        .createSync(recursive: true);
    Directory(calls).createSync();
    File('${root.path}/scripts/swift_test_shards.sh')
      ..createSync(recursive: true)
      ..writeAsStringSync(File(script).readAsStringSync());
    File(
      '${root.path}/list',
    ).writeAsStringSync('${[...cases, alone, ...swiftTesting].join('\n')}\n');
    // swift: the bin path, the list, Swift Testing and the serial run, each
    // written down with the profile it was given.
    final fakes = Directory('${root.path}/fakes')..createSync();
    File('${fakes.path}/swift')
      ..writeAsStringSync('''
#!/bin/bash
case " \$* " in
  *" --show-bin-path "*) echo "$bin" ;;
  *" --list-tests "*)
    echo "list \${LLVM_PROFILE_FILE:-unset}" >"$calls/list"
    cat "${root.path}/list" ;;
  *" --disable-xctest "*)
    echo "swift-testing \${LLVM_PROFILE_FILE:-unset} \$*" >"$calls/swift-testing"
    [[ -n "\${FAKE_TESTING_FAILS:-}" ]] && { echo "✘ Test run failed"; exit 1; }
    echo "✔ Test run with 2 tests in 1 suite passed" ;;
  *" test "*) echo "serial \${LLVM_PROFILE_FILE:-unset} \$*" >"$calls/serial" ;;
  *) echo "unexpected swift \$*" >&2; exit 9 ;;
esac
''')
      ..createSync();
    // xcrun xctest -XCTest <spec> <bundle>: a file a call, named by its pid,
    // written whole and then renamed: a case watching the folder never reads
    // half of one.
    // A case named Fail fails it; FAKE_SHORT runs one case fewer; FAKE_HANG
    // keeps it running.
    File('${fakes.path}/xcrun')
      ..writeAsStringSync('''
#!/bin/bash
[[ "\$1" == xctest && "\$2" == -XCTest ]] || { echo "unexpected xcrun \$*" >&2; exit 9; }
spec="\$3"
printf '%s\\n%s\\n%s\\n' "\$spec" "\${LLVM_PROFILE_FILE:-unset}" "\$4" >"$calls/.part-\$\$"
mv "$calls/.part-\$\$" "$calls/xctest-\$\$"
echo "start \$spec" >>"$calls/order"
[[ -n "\${FAKE_HANG:-}" ]] && sleep 30
sleep 0.2
n=\$(tr ',' '\\n' <<<"\$spec" | wc -l | tr -d ' ')
[[ -n "\${FAKE_SHORT:-}" && "\$spec" == *testThree* ]] && n=\$((n - 1))
if [[ "\$spec" == *Fail* ]]; then
  echo "error: -[Fail] : failed"
  echo "\t Executed \$n tests, with 1 failure (0 unexpected) in 0.1 (0.1) seconds"
  echo "end \$spec" >>"$calls/order"
  exit 1
fi
echo "end \$spec" >>"$calls/order"
echo "\t Executed \$n tests, with 0 failures (0 unexpected) in 0.1 (0.1) seconds"
''')
      ..createSync();
    for (final fake in ['swift', 'xcrun']) {
      Process.runSync('chmod', ['+x', '${fakes.path}/$fake']);
    }
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<ProcessResult> run({
    List<String> arguments = const [],
    Map<String, String> environment = const {},
  }) => Process.run(
    'bash',
    ['${root.path}/scripts/swift_test_shards.sh', ...arguments],
    environment: {
      'PATH': '${root.path}/fakes:${Platform.environment['PATH']}',
      ...environment,
    },
  );

  /// What each xctest process was given: its cases, its profile, its bundle.
  List<({List<String> cases, String profile, String bundle})> xctests() => [
    for (final file in Directory(calls).listSync().whereType<File>())
      if (file.uri.pathSegments.last.startsWith('xctest-'))
        switch (file.readAsLinesSync()) {
          [final spec, final profile, final bundle] => (
            cases: spec.split(','),
            profile: profile,
            bundle: bundle,
          ),
          _ => throw StateError('a call written wrong: $file'),
        },
  ];

  /// The xctest calls of the shards, without the one of the class alone.
  Iterable<({List<String> cases, String profile, String bundle})> dealt() =>
      xctests().where((call) => !call.cases.contains(alone));

  test('deals the XCTest cases round-robin, one xctest a shard', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '3'});
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');

    final shards = dealt().map((call) => call.cases.toSet()).toSet();
    expect(shards, {
      {cases[0], cases[3], cases[6]},
      {cases[1], cases[4]},
      {cases[2], cases[5]},
    });
    for (final call in xctests()) {
      expect(call.bundle, '$bin/SaqlumeNativePackageTests.xctest');
    }
    // Swift Testing runs through swift test beside them, not through xctest.
    expect(File('$calls/swift-testing').existsSync(), isTrue);
    final stdout = result.stdout as String;
    expect(
      stdout,
      contains(
        '8 XCTest cases: 7 in 3 shards, then 1 of TrackerWatchEventsTests; '
        '2 Swift Testing beside',
      ),
    );
    expect(stdout, contains('── shard 3 of 3'));
    expect(
      stdout.trim().split('\n').last,
      '8 XCTest cases passed in 3 shards and TrackerWatchEventsTests',
    );
  });

  test(
    'the class that hears macOS\'s events runs alone, after the shards',
    () async {
      final result = await run(environment: {'SWIFT_TEST_SHARDS': '3'});
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');

      final runs = xctests().where((call) => call.cases.contains(alone));
      expect(runs.single.cases, [alone]);
      final order = File('$calls/order').readAsLinesSync();
      expect(order.last, 'end $alone');
      expect(order[order.length - 2], 'start $alone', reason: order.join('\n'));
      expect(result.stdout, contains('── TrackerWatchEventsTests, alone'));
    },
  );

  test('the class alone failing fails the run', () async {
    const failing = 'SaqlumeCoreTests.TrackerWatchEventsTests/testFail';
    File(
      '${root.path}/list',
    ).writeAsStringSync('${[...cases, failing, ...swiftTesting].join('\n')}\n');
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '3'});
    expect(result.exitCode, 1);
    expect(
      result.stdout,
      contains('failed: TrackerWatchEventsTests (shards of 3, or '),
    );
  });

  test('a list without the class alone is refused', () async {
    File('${root.path}/list')
        .writeAsStringSync('${[...cases, ...swiftTesting].join('\n')}\n');
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '3'});
    expect(result.exitCode, 1);
    expect(
      result.stderr,
      contains('no case of TrackerWatchEventsTests listed'),
    );
    expect(xctests(), isEmpty);
  });

  test('without coverage nothing writes a profile', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '2'});
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');

    expect(File('$calls/list').readAsStringSync().trim(), 'list /dev/null');
    expect(xctests().map((call) => call.profile).toSet(), {'/dev/null'});
    expect(
      File('$calls/swift-testing').readAsStringSync().trim(),
      'swift-testing /dev/null test --package-path native --skip-build '
      '--disable-xctest',
    );
  });

  test(
    'with coverage each shard writes its own profile where the step reads',
    () async {
      final stale = File('$bin/codecov/XCTest-old.1.profraw')
        ..createSync(recursive: true);
      final result = await run(
        arguments: ['--enable-code-coverage'],
        environment: {'SWIFT_TEST_SHARDS': '2'},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');

      expect(xctests().map((call) => call.profile).toSet(), {
        '$bin/codecov/XCTest%m.%p.profraw',
      });
      // swift test names Swift Testing's profile itself.
      expect(
        File('$calls/swift-testing').readAsStringSync().trim(),
        'swift-testing unset test --package-path native --skip-build '
        '--disable-xctest --enable-code-coverage',
      );
      // The list's run of the binary still writes nothing.
      expect(File('$calls/list').readAsStringSync().trim(), 'list /dev/null');
      expect(stale.existsSync(), isFalse, reason: 'an earlier run counts too');
    },
  );

  test('a failing shard fails the run, and every log is printed', () async {
    File('${root.path}/list').writeAsStringSync(
      '${[...cases, 'SaqlumeCoreTests.DTests/testFail', alone].join('\n')}\n',
    );
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '3'});
    expect(result.exitCode, 1);

    final stdout = result.stdout as String;
    // The eighth case goes to the second shard.
    expect(
      stdout,
      contains('failed: 2 (shards of 3, or TrackerWatchEventsTests)'),
    );
    expect(stdout, contains('error: -[Fail] : failed'));
    for (final k in [1, 2, 3]) {
      expect(stdout, contains('── shard $k of 3'));
    }
    expect(stdout, isNot(contains('passed in 3 shards')));
  });

  test(
    'a shard that runs fewer cases than it was dealt fails the run',
    () async {
      final result = await run(
        environment: {'SWIFT_TEST_SHARDS': '3', 'FAKE_SHORT': '1'},
      );
      expect(result.exitCode, 1);
      expect(
        result.stdout,
        contains(
          'the shards and TrackerWatchEventsTests ran 7 XCTest cases of 8',
        ),
      );
    },
  );

  test('Swift Testing failing fails the run before any shard', () async {
    final result = await run(
      environment: {'SWIFT_TEST_SHARDS': '3', 'FAKE_TESTING_FAILS': '1'},
    );
    expect(result.exitCode, 1);
    expect(result.stdout, contains('Swift Testing failed'));
    expect(xctests(), isEmpty);
  });

  test('one shard is the serial swift test, coverage and all', () async {
    final result = await run(
      arguments: ['--enable-code-coverage'],
      environment: {'SWIFT_TEST_SHARDS': '1'},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(
      File('$calls/serial').readAsStringSync().trim(),
      'serial unset test --package-path native --skip-build '
      '--enable-code-coverage',
    );
    expect(xctests(), isEmpty);
  });

  test('one shard without coverage writes no profile', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '1'});
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(
      File('$calls/serial').readAsStringSync().trim(),
      'serial /dev/null test --package-path native --skip-build',
    );
  });

  test('more shards than cases runs a shard a case', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '40'});
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(dealt(), hasLength(cases.length));
    expect(result.stdout, contains('8 XCTest cases: 7 in 7 shards'));
  });

  test('a shard count that is no number is refused', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': 'all'});
    expect(result.exitCode, 2);
    expect(result.stderr, contains('SWIFT_TEST_SHARDS is no count: all'));
    expect(xctests(), isEmpty);
  });

  test('a TERM to the run leaves no shard running', () async {
    final run = await Process.start(
      'bash',
      ['${root.path}/scripts/swift_test_shards.sh'],
      environment: {
        'PATH': '${root.path}/fakes:${Platform.environment['PATH']}',
        'SWIFT_TEST_SHARDS': '3',
        'FAKE_HANG': '1',
      },
    );
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (dealt().length < 3) {
      if (DateTime.now().isAfter(deadline)) fail('the shards never started');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final pids = [
      for (final file in Directory(calls).listSync())
        if (file.uri.pathSegments.last.startsWith('xctest-'))
          int.parse(file.uri.pathSegments.last.substring('xctest-'.length)),
    ];
    run.kill();
    expect(await run.exitCode, 143);
    for (final pid in pids) {
      final alive = Process.runSync('kill', ['-0', '$pid']).exitCode == 0;
      expect(alive, isFalse, reason: 'shard $pid still runs');
    }
  });
}
