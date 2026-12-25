import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/swift_test_shards.sh` runs the native package's XCTest cases in
/// shards, one xctest process each, all at once (task 145). These cases stand
/// the script in a folder of its own with a made-up `swift` and `xcrun` first
/// in PATH: the list is theirs, and each xctest call writes down what it was
/// given, so a case reads how the cases were dealt and what each process was
/// told. TrackerWatchEventsTests is not dealt: it runs after the shards,
/// alone (task 253). The fakes write each case's end as the real ones do,
/// and the sources declare the list, for the inventory reads both (task
/// 108); its self-check's calls are written apart.
void main() {
  final script = File('scripts/swift_test_shards.sh').absolute.path;
  late Directory root;
  late String bin;
  late String calls;

  /// Written by a fake that hangs, once it does.
  late String hung;

  /// Written by a child deaf to TERM that came to its own end.
  late String outlived;

  /// The pid of that child's own sleep.
  late String deafSleep;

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

  /// The inventory's probes: a case of each library its self-check skips.
  const probe =
      'SaqlumeCoreTests.TestInventoryProbeTests/testSkipsWhenTheRunAsksItTo';
  const swiftProbe =
      'SaqlumeCoreTests.TestInventorySwiftProbe/skipsWhenTheRunAsksItTo()';

  /// Stands the bundle's list and the sources that declare it, the probes
  /// with them: the inventory checks the one against the other.
  void stand(List<String> names) {
    final all = [...names, probe, swiftProbe];
    File('${root.path}/list').writeAsStringSync('${all.join('\n')}\n');
    final types = <String, List<String>>{};
    for (final name in all) {
      final [type, function] = name.split('.').last.split('/');
      (types[type] ??= []).add(function);
    }
    final tests = Directory('${root.path}/native/Tests')
      ..createSync(recursive: true);
    File('${tests.path}/macos-only.txt').writeAsStringSync('');
    File('${tests.path}/allowed-skips.txt').writeAsStringSync('');
    File('${tests.path}/Cases.swift').writeAsStringSync(
      [
        for (final MapEntry(key: type, value: functions) in types.entries)
          if (functions.first.endsWith('()'))
            'struct $type {\n'
                '${functions.map((f) => '    @Test func $f {}\n').join()}}\n'
          else
            'final class $type: XCTestCase {\n'
                '${functions.map((f) => '    func $f() {}\n').join()}}\n',
      ].join('\n'),
    );
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('shards-');
    bin = '${root.path}/native/.build/debug';
    calls = '${root.path}/calls';
    hung = '${root.path}/hung';
    outlived = '${root.path}/outlived';
    deafSleep = '${root.path}/deaf-sleep';
    Directory('$bin/SaqlumeNativePackageTests.xctest')
        .createSync(recursive: true);
    Directory(calls).createSync();
    File('${root.path}/scripts/swift_test_shards.sh')
      ..createSync(recursive: true)
      ..writeAsStringSync(File(script).readAsStringSync());
    File(
      '${root.path}/scripts/test_inventory.py',
    ).writeAsStringSync(File('scripts/test_inventory.py').readAsStringSync());
    stand([...cases, alone, ...swiftTesting]);
    // swift: the bin path, the list, Swift Testing and the serial run, each
    // written down with the profile it was given, each case's end written
    // as swift test writes it. Asked to skip, the probes' run is the
    // self-check's, written apart.
    final fakes = Directory('${root.path}/fakes')..createSync();
    File('${fakes.path}/swift')
      ..writeAsStringSync('''
#!/bin/bash
list="${root.path}/list"
filter= previous=
for argument in "\$@"; do
  [[ "\$previous" == --filter ]] && filter="\$argument"
  previous="\$argument"
done
xctest_ends() {
  grep -v '(' "\$list" | while IFS= read -r c; do
    echo "Test Case '-[\${c/\\// }]' passed (0.001 seconds)."
  done
}
swift_ends() {
  grep '(' "\$list" | grep -F -- "\$filter" | while IFS= read -r c; do
    if [[ -n "\${SAQLUME_TEST_INVENTORY_PROBE:-}" ]]; then
      echo "➜ Test \${c##*/} skipped."
    else
      echo "✔ Test \${c##*/} passed after 0.001 seconds."
    fi
  done
}
case " \$* " in
  *" --show-bin-path "*) echo "$bin" ;;
  *" --list-tests "*)
    echo "list \${LLVM_PROFILE_FILE:-unset}" >"$calls/list"
    cat "\$list" ;;
  *" --disable-xctest "*)
    if [[ -n "\${SAQLUME_TEST_INVENTORY_PROBE:-}" ]]; then
      echo "\$*" >"$calls/probe-swift-testing"
    else
      echo "swift-testing \${LLVM_PROFILE_FILE:-unset} \$*" >"$calls/swift-testing"
      [[ -n "\${FAKE_TESTING_FAILS:-}" ]] && { echo "✘ Test run failed"; exit 1; }
      if [[ -n "\${FAKE_TESTING_HANGS:-}" ]]; then
        echo "\$\$" >"$calls/hung-swift-testing"
        echo '◇ Test "A case with a title" started.'
        : >"$hung"
        sleep 30
      fi
    fi
    swift_ends
    echo "✔ Test run passed" ;;
  *" test "*)
    echo "serial \${LLVM_PROFILE_FILE:-unset} \$*" >"$calls/serial"
    if [[ -n "\${FAKE_SERIAL_HANGS:-}" ]]; then
      first=\$(head -n 1 "\$list")
      echo "Test Case '-[\${first/\\// }]' started."
      # A child deaf to TERM, holding the output the serial run tees; its
      # own sleep, as deaf, holds none, so the run does not wait for it.
      if [[ -n "\${FAKE_DEAF_CHILD:-}" ]]; then
        bash -c 'trap "" TERM; sleep 120 >/dev/null 2>&1 &
          echo \$! >"$deafSleep"; : >"$hung"; wait; : >"$outlived"' &
      else
        : >"$hung"
      fi
      sleep 30
    fi
    xctest_ends
    swift_ends ;;
  *) echo "unexpected swift \$*" >&2; exit 9 ;;
esac
''')
      ..createSync();
    // xcrun xctest -XCTest <spec> <bundle>: a file a call, named by its pid,
    // written whole and then renamed: a case watching the folder never reads
    // half of one.
    // A case named Fail fails it; FAKE_SHORT runs one case fewer; FAKE_HANG
    // keeps it running; FAKE_HANG_CASE hangs on that case, started. The
    // self-check's call, asked to skip, is written apart, and skips.
    File('${fakes.path}/xcrun')
      ..writeAsStringSync('''
#!/bin/bash
[[ "\$1" == xctest && "\$2" == -XCTest ]] || { echo "unexpected xcrun \$*" >&2; exit 9; }
spec="\$3"
if [[ -n "\${SAQLUME_TEST_INVENTORY_PROBE:-}" ]]; then
  echo "\$spec" >"$calls/probe-\$\$"
  for c in \${spec//,/ }; do echo "Test Case '-[\${c/\\// }]' skipped (0.000 seconds)."; done
  [[ -n "\${FAKE_PROBE_HANGS:-}" ]] && { : >"$hung"; sleep 30; }
  exit 0
fi
printf '%s\\n%s\\n%s\\n' "\$spec" "\${LLVM_PROFILE_FILE:-unset}" "\$4" >"$calls/.part-\$\$"
mv "$calls/.part-\$\$" "$calls/xctest-\$\$"
echo "start \$spec" >>"$calls/order"
[[ -n "\${FAKE_HANG:-}" ]] && sleep 30
if [[ -n "\${FAKE_HANG_CASE:-}" && "\$spec" == *"\$FAKE_HANG_CASE"* ]]; then
  for c in \${spec//,/ }; do
    echo "Test Case '-[\${c/\\// }]' started."
    [[ "\$c" == *"\$FAKE_HANG_CASE" ]] && { : >"$hung"; sleep 30; }
    echo "Test Case '-[\${c/\\// }]' passed (0.001 seconds)."
  done
fi
sleep 0.2
n=\$(tr ',' '\\n' <<<"\$spec" | wc -l | tr -d ' ')
[[ -n "\${FAKE_SHORT:-}" && "\$spec" == *testThree* ]] && n=\$((n - 1))
tr ',' '\\n' <<<"\$spec" | head -n "\$n" | while IFS= read -r c; do
  status=passed
  [[ "\$c" == *Fail* ]] && status=failed
  echo "Test Case '-[\${c/\\// }]' \$status (0.001 seconds)."
done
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
    // sleep: a step's watcher counts its limit in sleeps of a second, from
    // the start of the process. Under a whole check the fakes took longer
    // than the limit's two seconds to start, and every shard was stopped
    // before it reached a case (task 456). The count waits here till a fake
    // says it hangs: ten seconds at most, and no longer than the case's
    // folder is there.
    File('${fakes.path}/sleep')
      ..writeAsStringSync('''
#!/bin/bash
if [[ "\$1" == 1 && -n "\${SAQLUME_SWIFT_STEP_LIMIT:-}" ]]; then
  for ((i = 0; i < 200; i++)); do
    [[ -e "$hung" || ! -d "$calls" ]] && break
    /bin/sleep 0.05
  done
fi
exec /bin/sleep "\$@"
''')
      ..createSync();
    // uname: the script takes macOS's way here on Linux too, the one whose
    // xcrun these cases watch.
    File('${fakes.path}/uname')
      ..writeAsStringSync('#!/bin/bash\necho Darwin\n')
      ..createSync();
    for (final fake in ['swift', 'xcrun', 'sleep', 'uname']) {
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

  /// The arguments that have Swift Testing write its events as it goes,
  /// to the stream named [name] (task 438).
  String events(String name) =>
      '--event-stream-version 0 --event-stream-output-path '
      '$bin/shards/$name.jsonl';

  /// The xctest calls of the shards, without the one of the class alone.
  Iterable<({List<String> cases, String profile, String bundle})> dealt() =>
      xctests().where((call) => !call.cases.contains(alone));

  test('deals the XCTest cases round-robin, one xctest a shard', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '3'});
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');

    final shards = dealt().map((call) => call.cases.toSet()).toSet();
    expect(shards, {
      {cases[0], cases[3], cases[6]},
      {cases[1], cases[4], probe},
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
        '9 XCTest cases: 8 in 3 shards, then 1 of TrackerWatchEventsTests; '
        '3 Swift Testing beside',
      ),
    );
    expect(stdout, contains('── shard 3 of 3'));
    expect(
      stdout.trim().split('\n').last,
      '9 XCTest cases passed in 3 shards and TrackerWatchEventsTests',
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
    stand([...cases, failing, ...swiftTesting]);
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '3'});
    expect(result.exitCode, 1);
    expect(
      result.stdout,
      contains('failed: TrackerWatchEventsTests (shards of 3, or '),
    );
  });

  test('a list without the class alone is refused', () async {
    stand([...cases, ...swiftTesting]);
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
      '--disable-xctest ${events('swift-testing')}',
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
        '--disable-xctest --enable-code-coverage ${events('swift-testing')}',
      );
      // The list's run of the binary still writes nothing.
      expect(File('$calls/list').readAsStringSync().trim(), 'list /dev/null');
      expect(stale.existsSync(), isFalse, reason: 'an earlier run counts too');
    },
  );

  test('a failing shard fails the run, and every log is printed', () async {
    stand([...cases, 'SaqlumeCoreTests.DTests/testFail', alone]);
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
          'the shards and TrackerWatchEventsTests ran 8 XCTest cases of 9',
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
      '--enable-code-coverage ${events('serial')}',
    );
    expect(xctests(), isEmpty);
  });

  test('one shard without coverage writes no profile', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '1'});
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(
      File('$calls/serial').readAsStringSync().trim(),
      'serial /dev/null test --package-path native --skip-build '
      '${events('serial')}',
    );
  });

  test('more shards than cases runs a shard a case', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': '40'});
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(dealt(), hasLength(cases.length + 1));
    expect(result.stdout, contains('9 XCTest cases: 8 in 8 shards'));
  });

  test('a shard count that is no number is refused', () async {
    final result = await run(environment: {'SWIFT_TEST_SHARDS': 'all'});
    expect(result.exitCode, 2);
    expect(result.stderr, contains('SWIFT_TEST_SHARDS is no count: all'));
    expect(xctests(), isEmpty);
  });

  test(
    'a shard past its limit is stopped and names the case it hung on',
    () async {
      final result = await run(
        environment: {
          'SWIFT_TEST_SHARDS': '3',
          'SAQLUME_SWIFT_STEP_LIMIT': '2',
          'FAKE_HANG_CASE': 'ATests/testTwo',
        },
      );
      expect(result.exitCode, 1);
      final stdout = result.stdout as String;
      // The second case goes to the second shard, with the fifth and the
      // probe: it hung on the first of them, and never reached two.
      expect(
        stdout,
        contains(
          'timed out after 2 s: shard 2 of 3; hung: ATests.testTwo; '
          'not reached: 2 of its 3 cases',
        ),
      );
      final hung = [
        for (final call in xctests())
          if (call.cases.contains(cases[1])) call,
      ];
      expect(hung, hasLength(1));
      for (final file in Directory(calls).listSync()) {
        final name = file.uri.pathSegments.last;
        if (!name.startsWith('xctest-')) continue;
        final pid = name.substring('xctest-'.length);
        final alive = Process.runSync('kill', ['-0', pid]).exitCode == 0;
        expect(alive, isFalse, reason: 'xctest $pid still runs');
      }
    },
  );

  test('Swift Testing past its limit names its case by the title', () async {
    final result = await run(
      environment: {
        'SWIFT_TEST_SHARDS': '3',
        'SAQLUME_SWIFT_STEP_LIMIT': '2',
        'FAKE_TESTING_HANGS': '1',
      },
    );
    expect(result.exitCode, 1);
    final stdout = result.stdout as String;
    expect(
      stdout,
      contains(
        'timed out after 2 s: Swift Testing; '
        'hung: "A case with a title"; not reached: 2 of its 3 cases',
      ),
    );
    expect(stdout, contains('Swift Testing failed'));
    final pid = File('$calls/hung-swift-testing').readAsStringSync().trim();
    expect(Process.runSync('kill', ['-0', pid]).exitCode, isNot(0));
  });

  test('the serial run past its limit is stopped and says so', () async {
    final result = await run(
      environment: {
        'SWIFT_TEST_SHARDS': '1',
        'SAQLUME_SWIFT_STEP_LIMIT': '2',
        'FAKE_SERIAL_HANGS': '1',
      },
    );
    expect(result.exitCode, 1);
    expect(
      result.stdout,
      contains('timed out after 2 s: the serial run; hung: ATests.testOne;'),
    );
  });

  test('the hung line reads Linux\'s XCTest and Swift Testing names', () {
    File('${root.path}/hung.list').writeAsStringSync(
      '${[cases[0], cases[1], cases[2], ...swiftTesting].join('\n')}\n',
    );
    File('${root.path}/hung.log').writeAsStringSync(
      [
        "Test Case 'ATests.testOne' started at 2026-12-23 12:15:05.461",
        "Test Case 'ATests.testOne' passed (0.1 seconds)",
        "Test Case 'ATests.testTwo' started at 2026-12-23 12:15:05.562",
        // Another part's case cut short in the same shard's log: not this
        // step's, so not named.
        "Test Case 'DTests.testElsewhere' started at 2026-12-23 12:16:00.000",
        '◇ Test first() started.',
        '✔ Test first() passed after 0.001 seconds.',
        '◇ Test second() started.',
      ].join('\n'),
    );
    // Swift Testing's event stream, as the run writes it: the case with a
    // title started and never ended.
    String record(String kind, Map<String, Object> payload) =>
        '{"kind":"$kind","payload":${jsonEncode(payload)},"version":0}';
    File('${root.path}/hung.jsonl').writeAsStringSync(
      [
        record('test', {
          'kind': 'function',
          'id': 'Mod.Suite/titled()/Cases.swift:3:6',
          'name': 'titled()',
          'displayName': 'A case with a title',
        }),
        record('event', {
          'kind': 'testStarted',
          'testID': 'Mod.Suite/titled()/Cases.swift:3:6',
        }),
      ].join('\n'),
    );
    final result = Process.runSync('python3', [
      '${root.path}/scripts/test_inventory.py',
      'hung',
      '--listed',
      '${root.path}/hung.list',
      '${root.path}/hung.log',
      '${root.path}/hung.jsonl',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(
      (result.stdout as String).trim(),
      'hung: ATests.testTwo, second(), "A case with a title"; '
      'not reached: 1 of its 5 cases',
    );
  });

  test(
    'a child deaf to TERM gets the KILL',
    timeout: const Timeout(Duration(minutes: 5)),
    () async {
      final result = await run(
        environment: {
          'SWIFT_TEST_SHARDS': '1',
          'SAQLUME_SWIFT_STEP_LIMIT': '2',
          'FAKE_SERIAL_HANGS': '1',
          'FAKE_DEAF_CHILD': '1',
        },
      );
      expect(result.exitCode, 1);
      expect(result.stdout, contains('timed out after 2 s: the serial run;'));
      // The limit, then ten seconds to TERM, then the KILL: without it the
      // run waits for the child's own end, two minutes on. What the child
      // did says which, not the clock: a run under load took 56 s in all
      // (task 466).
      expect(File(outlived).existsSync(), isFalse);
      // The KILL goes to the whole tree: the child's sleep is gone too. One
      // killed is a moment from gone, one missed sleeps on.
      final pid = File(deafSleep).readAsStringSync().trim();
      Future<bool> alive() async =>
          (await Process.run('/bin/kill', ['-0', pid])).exitCode == 0;
      for (var i = 0; i < 50 && await alive(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final left = await alive();
      if (left) await Process.run('/bin/kill', ['-KILL', pid]);
      expect(left, isFalse, reason: 'pid $pid lives on');
    },
  );

  test('the self-check past its limit fails the run and says so', () async {
    final result = await run(
      environment: {
        'SWIFT_TEST_SHARDS': '3',
        'SAQLUME_SWIFT_STEP_LIMIT': '2',
        'FAKE_PROBE_HANGS': '1',
      },
    );
    expect(result.exitCode, 1);
    expect(
      result.stdout,
      contains('timed out after 2 s: the self-check\'s XCTest probe;'),
    );
    expect(result.stdout, isNot(contains('passed in 3 shards')));
  });

  test('a limit that is no count of seconds is refused', () async {
    final result = await run(environment: {'SAQLUME_SWIFT_STEP_LIMIT': 'soon'});
    expect(result.exitCode, 2);
    expect(
      result.stderr,
      contains('SAQLUME_SWIFT_STEP_LIMIT is no count of seconds: soon'),
    );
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
