@TestOn('mac-os')
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'landing_repo.dart' show until;

/// `scripts/check_main.sh`: one full check of `main` for every session whose
/// work is in it. A case has a repository of its own, a queue that is a real
/// lock, and a `scripts/check.sh` that stands at a gate till the case opens it
/// and ends with the code the case gave. Nothing of the owner's is reached.
void main() {
  late _Repo repo;

  setUp(() {
    repo = _Repo();
    addTearDown(repo.dispose);
  });

  test('those who landed before the start share one check', () async {
    repo
      ..land('one')
      ..land('two');
    final one = await repo.check('one');
    await repo.checking(1);
    final two = await repo.check('two');
    repo.finish(1);
    expect(await one.code, 0);
    expect(await two.code, 0);
    expect(two.output, contains('your work is in it'));
    expect(repo.checks, hasLength(1));
    // And whoever comes later is answered with no queue at all.
    expect(await (await repo.check('one', queue: false)).code, 0);
  });

  test('what landed during a check waits for the next', () async {
    repo.land('one');
    final one = await repo.check('one');
    await repo.checking(1);
    repo.land('two');
    final two = await repo.check('two');
    repo.finish(1);
    expect(await one.code, 0);
    await repo.checking(2);
    expect(two.output, isNot(contains('main is green')));
    repo.finish(2);
    expect(await two.code, 0);
    expect(repo.checks, [repo.landed['one'], repo.landed['two']]);
  });

  test('main is read once the place among the runs is had', () async {
    repo
      ..land('one')
      ..write('slot-gate', '');
    final one = await repo.check('one');
    await until(() => repo.exists('slot-asked'));
    repo
      ..land('two')
      ..write('slot-open', '');
    await repo.checking(1);
    repo.finish(1);
    expect(await one.code, 0);
    expect(repo.checks, [repo.landed['two']]);
  });

  test('one whose work was checked leaves the queue past the others', () async {
    repo.land('one');
    final one = await repo.check('one');
    await repo.checking(1);
    repo.land('late');
    final late = await repo.check('late');
    await repo.waiting(1);
    final two = await repo.check('one');
    await repo.waiting(2);
    repo.finish(1);
    expect(await one.code, 0);
    // The check of `late` goes or waits, and nobody opened its gate.
    expect(await two.code, 0);
    await repo.checking(2);
    repo.finish(2);
    expect(await late.code, 0);
  });

  test('code that is not in main is refused, documents are not', () async {
    repo.land('one');
    final copy = repo.copyOf('one');
    repo
      ..write('docs/handoff/one.md', 'landed\n', into: copy)
      ..write('passed', '');
    expect(await (await repo.check('one')).code, 0);
    repo.write('lib/new.dart', '// new\n', into: copy);
    final untracked = await repo.check('one');
    expect(await untracked.code, 2);
    expect(untracked.output, contains('lib/new.dart'));
    repo.commit('more', into: copy);
    expect(await (await repo.check('one')).code, 2);
    // Named by its branch from another copy too: a group of tasks.
    repo.land('two');
    expect(await (await repo.check('two', works: ['two', 'one'])).code, 2);
  });

  test('code passed before is green with no place among the runs', () async {
    repo
      ..land('one')
      ..write('passed', '');
    expect(await (await repo.check('one')).code, 0);
    expect(repo.checks, isEmpty);
    expect(repo.exists('slot-asked'), isFalse);
  });

  group('red', () {
    late _Run first;
    late _Run second;
    late String id;

    setUp(() async {
      repo.land('zero');
      final green = await repo.check('zero');
      await repo.checking(1);
      repo.finish(1);
      expect(await green.code, 0);
      repo
        ..land('one')
        ..land('two');
      first = await repo.check('one');
      await repo.checking(2);
      second = await repo.check('two');
      repo.finish(2, code: 1);
      expect(await first.code, 1);
      id = repo.results.last.first;
    });

    test('its runner is told what failed and what landed', () async {
      expect(first.output, contains('failed: flutter test'));
      expect(first.output, contains('a_test.dart: a case [E]'));
      expect(first.output, isNot(contains('b_test.dart')));
      expect(first.output, isNot(contains('shard 2')));
      expect(
        first.output,
        contains('passed on the second try: flutter analyze\n  a fancy\n'),
      );
      expect(first.output, contains(' one\n'));
      expect(first.output, contains(' two\n'));
      expect(
        first.output,
        isNot(contains(RegExp(r'^  \w+ zero$', multiLine: true))),
      );
      expect(first.output, contains('--brought-by $id'));
      expect(await repo.verdict('one', ['--brought-by', id, 'two']), 0);
    });

    test('those who wait hear whose work it was, one or several', () async {
      await second.says('waiting for one');
      expect(await repo.verdict('one', ['--brought-by', id, 'one', 'two']), 0);
      expect(await second.code, 3);
      expect(second.output, contains(' one\n'));
      expect(second.output, contains(' two\n'));
      // Asked again, the same check answers.
      expect(await (await repo.check('two')).code, 3);
      expect(repo.checks, hasLength(2));
    });

    test('a green check that comes meanwhile answers those who wait', () async {
      await second.says('waiting for one');
      repo.land('three');
      final third = await repo.check('three');
      await repo.checking(3);
      repo.finish(3);
      expect(await third.code, 0);
      expect(await second.code, 0);
      expect(second.output, contains('main is green'));
    });

    test(
      'two checks one work broke tell its task once, in any order',
      () async {
        repo.land('three');
        final third = await repo.check('three');
        await repo.checking(3);
        repo.finish(3, code: 1);
        expect(await third.code, 1);
        final later = repo.results.last.first;
        expect(await repo.verdict('three', ['--brought-by', later, 'one']), 0);
        expect(repo.said, contains('tell its task once'));
        expect(await repo.verdict('one', ['--brought-by', id, 'one']), 0);
        expect(repo.said, contains('do NOT write to its task again'));
        expect(repo.said, isNot(contains('tell its task once')));
      },
    );

    test('of two verdicts the second is refused', () async {
      final codes = await Future.wait([
        repo.verdict('one', ['--brought-by', id, 'one']),
        repo.verdict('two', ['--not-the-code', id, 'a full disk']),
      ]);
      expect(codes, unorderedEquals([0, 2]));
    });

    test('a commit of the green check, or of none, broke nothing', () async {
      expect(await repo.verdict('one', ['--brought-by', id, 'zero']), 2);
      repo.land('later');
      expect(await repo.verdict('one', ['--brought-by', id, 'later']), 2);
      expect(await repo.verdict('one', ['--brought-by', 'none', 'one']), 2);
      expect(await repo.verdict('one', ['--brought-by', id]), 2);
    });

    test('not the code: those who wait get another check', () async {
      await second.says('waiting for one');
      final spoken = ['--not-the-code', id, 'a full disk'];
      expect(await repo.verdict('one', spoken), 0);
      await repo.checking(3);
      repo.finish(3, code: 1);
      // It ran this one itself, and the same commit has a check of its own.
      expect(await second.code, 1);
      final [_, before, after] = repo.results;
      expect(after[1], before[1]);
      expect(after.first, isNot(before.first));
      expect(
        await repo.verdict('two', ['--brought-by', after.first, 'one']),
        0,
      );
      expect(repo.exists('copy/.git/main-check/logs/$id.log'), isTrue);
    });

    test('red again: the one named before is not written to again', () async {
      expect(await repo.verdict('one', ['--brought-by', id, 'one']), 0);
      expect(repo.said, contains('tell its task once'));
      expect(await second.code, 3);
      repo.land('three');
      final third = await repo.check('three');
      await repo.checking(3);
      repo.finish(3, code: 1);
      expect(await third.code, 1);
      expect(
        third.output,
        contains('red before it, and no green since: check $id'),
      );
      final next = repo.results.last.first;
      expect(
        await repo.verdict('three', ['--brought-by', next, 'one', 'three']),
        0,
      );
      final lines = repo.said.split('\n');
      expect(
        lines.singleWhere((line) => line.contains(' one:')),
        contains('do NOT write to its task again'),
      );
      expect(
        lines.singleWhere((line) => line.contains(' three:')),
        contains('tell its task once'),
      );
    });
  });

  test('red with no verdict in time: whoever waits looks itself', () async {
    repo
      ..land('one')
      ..land('two');
    final one = await repo.check('one');
    await repo.checking(1);
    final two = await repo.check(
      'two',
      environment: {'CHECK_MAIN_VERDICT_WAIT': '1'},
    );
    repo.finish(1, code: 1);
    expect(await one.code, 1);
    expect(await two.code, 4);
    expect(two.output, contains('nobody said whose work it was'));
  });

  group('cut short', () {
    /// The next in line, which has to check anew and in a clean copy.
    Future<void> nextIsGreen() async {
      final before = repo.checks.length;
      final two = await repo.check('two');
      await repo.checking(before + 1);
      repo.finish(before + 1);
      expect(await two.code, 0);
      expect(repo.results, hasLength(1));
    }

    setUp(() {
      repo
        ..land('one')
        ..land('two');
    });

    test('by a signal: the check ends with it', () async {
      final one = await repo.check('one');
      final pid = await repo.checking(1);
      one.process.kill();
      expect(await one.code, 143);
      expect(alive(pid), isFalse);
      await nextIsGreen();
    });

    test('by the death of the caller', () async {
      final one = await repo.check('one');
      final pid = await repo.checking(1);
      one.process.kill(ProcessSignal.sigkill);
      await until(() => !alive(pid));
      await nextIsGreen();
    });

    test('by the death of the holder: the next ends what it left', () async {
      final one = await repo.check('one');
      final pid = await repo.checking(1);
      // Not the wrapper, whose command line has it too.
      final holder = await Process.run('pgrep', [
        '-f',
        '^/bin/bash ${repo.copyOf('one').path}/scripts/check_main.sh --run',
      ]);
      for (final found in '${holder.stdout}'.trim().split('\n')) {
        Process.killPid(int.parse(found), ProcessSignal.sigkill);
      }
      expect(await one.code, 5);
      expect(alive(pid), isTrue);
      await nextIsGreen();
      expect(alive(pid), isFalse);
    });

    test('by the limit of time', () async {
      final one = await repo.check(
        'one',
        environment: {'CHECK_MAIN_LIMIT': '1'},
      );
      final pid = await repo.checking(1);
      expect(await one.code, 5);
      expect(one.output, contains('scripts/check.sh'));
      expect(alive(pid), isFalse);
      await nextIsGreen();
    });
  });

  test('stopped by the owner: no check of its own is advised', () async {
    repo
      ..land('one')
      // As the wrapper ends a command the owner stopped.
      ..write('stopped', '');
    final one = await repo.check('one');
    expect(await one.code, 6);
    expect(one.output, contains('without their word'));
    expect(one.output, isNot(contains('scripts/check.sh')));
    expect(repo.results, isEmpty);
  });

  test('ended by a signal of nobody known: its own check', () async {
    repo
      ..land('one')
      ..write('signalled', '');
    expect(await (await repo.check('one')).code, 5);
  });

  test('a check that ends with no word of a failure is no result', () async {
    repo.land('one');
    final one = await repo.check('one');
    await repo.checking(1);
    repo.finish(1, code: 2);
    expect(await one.code, 5);
    expect(repo.results, isEmpty);
  });

  test('nothing left in the copy is checked', () async {
    repo.land('one');
    final one = await repo.check('one');
    await repo.checking(1);
    repo.finish(1);
    expect(await one.code, 0);
    final copy = Directory('${repo.copy.path}/.claude/worktrees/main-check');
    repo
      ..write('lib/one.dart', 'edited\n', into: copy)
      ..write('lib/stray.dart', 'stray\n', into: copy)
      ..write('build/cache', 'kept\n', into: copy)
      ..land('two');
    final two = await repo.check('two');
    await repo.checking(2);
    expect(File('${copy.path}/lib/one.dart').readAsStringSync(), 'one\n');
    expect(File('${copy.path}/lib/stray.dart').existsSync(), isFalse);
    expect(File('${copy.path}/build/cache').existsSync(), isTrue);
    repo.finish(2);
    expect(await two.code, 0);
  });

  test('no queue: the session is sent to its own check', () async {
    repo.land('one');
    final one = await repo.check('one', queue: false);
    expect(await one.code, 5);
    expect(one.output, contains('scripts/check.sh'));
  });
}

bool alive(int pid) => Process.runSync('ps', [
  '-o',
  'stat=',
  '-p',
  '$pid',
]).stdout.toString().trim().replaceAll(RegExp('^Z.*'), '').isNotEmpty;

class _Repo {
  _Repo() {
    write('calls', '');
    // The queue: one place, a folder made by whoever comes first and dropped
    // when the command ends, as the wrapper's own lock is.
    write('bin/saqlume-run', '''
$_bash
[[ "\$1" == --queue && "\$2" == main-check ]] || exit 64
if [[ -e "${root.path}/stopped" ]]; then
  echo "saqlume-run: stopped by the owner" >&2
  exit 143
fi
[[ ! -e "${root.path}/signalled" ]] || exit 143
while [[ "\$1" != -- ]]; do shift; done
shift
echo "\$\$" >>"${root.path}/waited"
trap 'exit 143' TERM
until mkdir "${root.path}/place" 2>/dev/null; do sleep 0.05; done
"\$@" &
command=\$!
trap 'kill -TERM \$command' TERM
code=0
wait \$command || code=\$?
while kill -0 \$command 2>/dev/null; do wait \$command; code=\$?; done
rmdir "${root.path}/place"
exit \$code
''');
    write('scripts/check_main.sh', _script('check_main.sh'), into: copy);
    write('scripts/check_queue.sh', '''
CHECK_SLOT_CPUS=""
take_check_slot() {
  touch "${root.path}/slot-asked"
  if [[ -e "${root.path}/slot-gate" ]]; then
    until [[ -e "${root.path}/slot-open" ]]; do sleep 0.05; done
  fi
  CHECK_SLOT_CPUS=3
}
release_check_slot() { :; }
''', into: copy);
    write('scripts/check_cache.sh', '''
CHECK_PARTS=(all)
_check_is_document() { [[ "\$1" == docs/* ]]; }
check_fingerprints() { :; }
check_passed_before() { [[ ! -e "${root.path}/passed" ]] || echo passed; }
''', into: copy);
    write('scripts/check.sh', '''
$_bash
[[ "\$*" == "--no-queue --retry" && "\$SWIFT_TEST_SHARDS" == 3 ]] || exit 9
echo "\$\$ \$(git rev-parse HEAD)" >>"${root.path}/calls"
n="\$(grep -c . "${root.path}/calls")"
until [[ -e "${root.path}/end-\$n" ]]; do sleep 0.05; done
code="\$(cat "${root.path}/end-\$n")"
if [[ "\$code" == 1 ]]; then
  # As the real one: a shard's own word, much after it, then the summary.
  echo "failed: shard 2 of 7"
  echo "00:01 +1 -1: test/b_test.dart: a passing fancy [E]"
  for ((line = 0; line < 20000; line++)); do echo "00:02 +\$line: a case"; done
  printf '\\033[33mpassed on the second try: flutter analyze\\n  a fancy\\033[0m\\n'
  printf '\\033[31mfailed: flutter test\\033[0m\\n'
  echo "00:01 +1 -1: test/a_test.dart: a case [E]"
  echo "  full output: .check.log"
fi
exit "\$code"
''', into: copy);
    write('.gitignore', '/build/\n/.claude/worktrees/\n', into: copy);
    _git(['init', '-q', '-b', 'main']);
    _git(['config', 'user.name', 'case']);
    _git(['config', 'user.email', 'case@example.invalid']);
    _git(['config', 'core.hooksPath', '/dev/null']);
    _git(['config', 'commit.gpgsign', 'false']);
    commit('start');
  }

  static const _bash = '#!/bin/bash';
  static String _script(String name) =>
      File('scripts/$name').readAsStringSync();

  final Directory root = Directory(
    Directory.systemTemp
        .createTempSync('check-main-')
        .resolveSymbolicLinksSync(),
  );
  late final Directory copy = Directory('${root.path}/copy')..createSync();
  final Map<String, String> landed = {};

  /// What the last verdict's command said.
  String said = '';

  Directory copyOf(String branch) => Directory('${root.path}/copies/$branch');

  void dispose() {
    // A case that failed half-way leaves them at their gates.
    Process.runSync('pkill', ['-KILL', '-f', root.path]);
    root.deleteSync(recursive: true);
  }

  void write(String path, String text, {Directory? into}) {
    final file = File('${(into ?? root).path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (text.startsWith('#!')) Process.runSync('chmod', ['+x', file.path]);
  }

  bool exists(String path) => File('${root.path}/$path').existsSync();

  String _git(List<String> arguments, {Directory? into}) {
    final result = Process.runSync('git', [
      '-C',
      (into ?? copy).path,
      ...arguments,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return '${result.stdout}'.trim();
  }

  void commit(String message, {Directory? into}) {
    _git(['add', '-A'], into: into);
    _git(['commit', '-q', '-m', message], into: into);
  }

  /// A branch with a file of its own, in a copy of its own, in `main`.
  void land(String name) {
    _git(['worktree', 'add', '-q', '-b', name, copyOf(name).path, 'main']);
    write('lib/$name.dart', '$name\n', into: copyOf(name));
    commit(name, into: copyOf(name));
    _git(['merge', '-q', '--ff-only', name]);
    landed[name] = _git(['rev-parse', 'main']);
  }

  Map<String, String> _environment({bool queue = true}) => {
    'PATH': '/usr/bin:/bin:/usr/sbin:/sbin',
    'HOME': root.path,
    'SAQLUME_RUN_BIN': queue ? '${root.path}/bin/saqlume-run' : '',
    'CHECK_MAIN_POLL': '0.1',
    'CHECK_MAIN_VERDICT_WAIT': '60',
  };

  Future<_Run> check(
    String name, {
    List<String> works = const [],
    bool queue = true,
    Map<String, String> environment = const {},
  }) async => _Run(
    await Process.start(
      '/bin/bash',
      ['${copyOf(name).path}/scripts/check_main.sh', ...works],
      environment: {
        ..._environment(queue: queue),
        ...environment,
      },
      includeParentEnvironment: false,
    ),
  );

  Future<int> verdict(String name, List<String> arguments) async {
    final result = await Process.run(
      '/bin/bash',
      ['${copyOf(name).path}/scripts/check_main.sh', ...arguments],
      environment: _environment(),
      includeParentEnvironment: false,
    );
    said = '${result.stdout}${result.stderr}';
    return result.exitCode;
  }

  List<List<String>> _lines(String path, String by) => [
    if (exists(path))
      for (final line in File('${root.path}/$path').readAsLinesSync())
        if (line.isNotEmpty) line.split(by),
  ];

  /// The commits checked so far.
  List<String> get checks => [for (final call in _lines('calls', ' ')) call[1]];

  List<List<String>> get results =>
      _lines('copy/.git/main-check/results', '\t');

  /// Waits for the check number [n] to stand at its gate; its pid.
  Future<int> checking(int n) async {
    await until(() => checks.length >= n);
    return int.parse(_lines('calls', ' ')[n - 1].first);
  }

  /// Waits till [n] stand in the queue beside the one with the place.
  Future<void> waiting(int n) =>
      until(() => _lines('waited', ' ').length >= n + 1);

  void finish(int n, {int code = 0}) => write('end-$n', '$code');
}

class _Run {
  _Run(this.process) {
    for (final stream in [process.stdout, process.stderr]) {
      stream.transform(systemEncoding.decoder).listen(_output.write);
    }
  }

  final Process process;
  final _output = StringBuffer();

  String get output => '$_output';

  /// The code it ended with, once its last words are read.
  Future<int> get code async {
    final code = await process.exitCode.timeout(const Duration(seconds: 60));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return code;
  }

  Future<void> says(String text) => until(() => output.contains(text));
}
