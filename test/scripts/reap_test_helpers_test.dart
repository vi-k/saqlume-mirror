@TestOn('mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/reap_test_helpers.sh` on a temporary root of the case's own: which
/// helpers and homes it takes for left behind (task 589). A helper is a copy
/// of `nc` by its name that listens where the real one does; a killed run's is
/// started by a shell that ends at once, so that launchd takes it over.
void main() {
  const socket = 'Library/Application Support/Saqlume/run/helper.sock';

  late Directory root;
  late String program;
  final started = <int>[];

  setUp(() {
    // Not in systemTemp: a socket's path holds 104 bytes.
    root = Directory('/private/tmp').createTempSync('rt-');
    program = '${root.path}/SaqlumeHelper';
    File('/usr/bin/nc').copySync(program);
    // A copy of a program of the system's runs only signed anew.
    final signed = Process.runSync('codesign', ['-f', '-s', '-', program]);
    expect(signed.exitCode, 0, reason: '${signed.stderr}');
  });

  tearDown(() {
    for (final helper in started) {
      Process.killPid(helper, ProcessSignal.sigkill);
    }
    started.clear();
    root.deleteSync(recursive: true);
  });

  Directory home(String name) {
    final home = Directory('${root.path}/$name');
    File('${home.path}/$socket').parent.createSync(recursive: true);
    return home;
  }

  Future<void> listens(Directory home) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (FileSystemEntity.typeSync('${home.path}/$socket') ==
        FileSystemEntityType.notFound) {
      if (DateTime.now().isAfter(deadline)) fail('the helper never listened');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// This process's own helper in [home], as a run still going has it.
  Future<int> ownHelper(Directory home) async {
    final helper = await Process.start(program, [
      '-lkU',
      '${home.path}/$socket',
    ]);
    started.add(helper.pid);
    await listens(home);
    return helper.pid;
  }

  /// A helper in [home] whose run is gone.
  Future<int> strayHelper(Directory home) async {
    final said = await Process.run('/bin/bash', [
      '-c',
      '"\$0" -lkU "\$1" </dev/null >/dev/null 2>&1 & echo \$!',
      program,
      '${home.path}/$socket',
    ]);
    final helper = int.parse((said.stdout as String).trim());
    started.add(helper);
    await listens(home);
    return helper;
  }

  bool runs(int process) =>
      Process.runSync('kill', ['-0', '$process']).exitCode == 0;

  String reap({String? path}) {
    final result = Process.runSync(
      'scripts/reap_test_helpers.sh',
      const [],
      environment: {'SAQLUME_REAP_ROOT': root.path, 'PATH': ?path},
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stderr, isEmpty);
    return (result.stdout as String).trim();
  }

  /// A pid nobody has: that of a program that has ended.
  int gone() => Process.runSync('/bin/bash', ['-c', r'echo $$']).pid;

  test("a killed run's helper goes, and its home with it", () async {
    final left = home('sq-lifecycle-${gone()}-a');
    final helper = await strayHelper(left);

    expect(reap(), 'reaped 1 stray helper(s), removed 1 temporary home(s)');
    expect(runs(helper), isFalse);
    expect(left.existsSync(), isFalse);
  });

  test('the helper of a run still going stays, with its home', () async {
    // By a branch from before the names had a pid too: its child is enough.
    final named = home('sq-$pid-b');
    final unnamed = home('sq-ABCDEF');
    final helpers = [await ownHelper(named), await ownHelper(unnamed)];
    final left = await strayHelper(home('sq-FEDCBA'));

    expect(reap(), 'reaped 1 stray helper(s), removed 1 temporary home(s)');
    expect(helpers.map(runs), [true, true]);
    expect(runs(left), isFalse);
    expect(named.existsSync(), isTrue);
    expect(unnamed.existsSync(), isTrue);
  });

  test('a home whose helper is not up yet goes by the pid in its name', () {
    final live = home('sq-verify-$pid-c');
    final dead = home('sq-verify-${gone()}-c');

    expect(reap(), 'reaped 0 stray helper(s), removed 1 temporary home(s)');
    expect(live.existsSync(), isTrue);
    expect(dead.existsSync(), isFalse);
  });

  /// As the homes of these cases lie for a run beside this one.
  test('a helper deeper than the root is none of its own', () async {
    final helper = await strayHelper(home('rt-x/sq-${gone()}-d'));

    expect(reap(), isEmpty);
    expect(runs(helper), isTrue);
  });

  /// Codex's sandbox forbids `ps`: whose child a helper is, is not known.
  test('nothing goes where ps says nothing', () {
    final live = home('sq-$pid-e');
    final dead = home('sq-${gone()}-e');
    final bin = Directory('${root.path}/bin')..createSync();
    Link('${bin.path}/ps').createSync('/usr/bin/false');

    expect(reap(path: '${bin.path}:${Platform.environment['PATH']}'), isEmpty);
    expect(live.existsSync(), isTrue);
    expect(dead.existsSync(), isTrue);
  });

  test('a home with no pid in its name waits a day', () {
    final fresh = home('sq-verify-123456');
    final old = home('sq-A1B2C3');
    final touched = Process.runSync('touch', ['-t', '202601010000', old.path]);
    expect(touched.exitCode, 0);

    expect(reap(), 'reaped 0 stray helper(s), removed 1 temporary home(s)');
    expect(fresh.existsSync(), isTrue);
    expect(old.existsSync(), isFalse);
  });
}
