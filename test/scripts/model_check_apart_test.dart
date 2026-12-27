@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/model_check_toy.dart';

/// A model whose worlds are checked by a file of their own, each world in a
/// process of its own (task 244): an edit of the model's script runs no
/// world again, an edit of the file runs again the worlds it checks. The
/// toy model is `test/support/model_check_toy.dart`, here with its files of
/// the check (`useCheckFiles`).
void main() {
  setUpToyModel();
  setUp(useCheckFiles);
  trackerCheck();
  trackerRun();

  String script() => File('$model/check.sh').readAsStringSync();
  void edit(String path, String line) =>
      File('$model/$path').writeAsStringSync(line, mode: FileMode.append);

  group('a change runs again the worlds that read it, and only them:', () {
    final changes = <String, (void Function(), Set<String>)>{
      'its root module': (
        () => write('MC.tla', '---- MODULE MC ----\nEXTENDS Core\nY == 2\n'),
        {'fixed', 'mutants/flip'},
      ),
      'a module its root extends': (
        () => write('Core.tla', '---- MODULE Core ----\nX == 1\n'),
        {'fixed', 'mutants/flip'},
      ),
      'another root module': (
        () => write('Other.tla', '---- MODULE Other ----\nZ == 3\n'),
        {'other'},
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
      'the file that checks the worlds': (
        () => edit('check_world.sh', '# edit\n'),
        {'fixed', 'other'},
      ),
      'the file that checks the mutants': (
        () => edit('check_mutant.sh', '# edit\n'),
        {'mutants/flip'},
      ),
      'what checks the worlds of every model': (
        () =>
            File('${root.path}/tla/model_world.sh')
                .writeAsStringSync('# edit\n', mode: FileMode.append),
        all.toSet(),
      ),
      // Task 578: four lines of the queue cost a night of every model.
      'what orders the runs of every model': (
        () =>
            File('${root.path}/tla/model_check.sh')
                .writeAsStringSync('# edit\n', mode: FileMode.append),
        <String>{},
      ),
      'a comment in the model\'s script': (
        () => edit('check.sh', '# edit\n'),
        <String>{},
      ),
      'a function, a list and a trap of the model\'s script': (
        () => write(
          'check.sh',
          script().replaceFirst(
            'model_begin',
            'spare() { echo spare; }\nTIERS_OF_THE_SCRIPT=(a b)\n'
                'trap : USR1\nmodel_begin',
          ),
        ),
        <String>{},
      ),
      'a document': (() => write('README.md', '# Toy model\n'), <String>{}),
      'what TLC left in build/': (
        () => write('build/fixed.out', 'states\n'),
        <String>{},
      ),
    };
    for (final MapEntry(key: what, value: (change, worlds))
        in changes.entries) {
      test(what, () async {
        expect(await ran(all), all.toSet(), reason: 'the first run');
        change();
        expect(await ran(all), worlds, reason: what);
      });
    }
  });

  test(
    'a world whose inputs cannot be said runs, and is not written down',
    () async {
      knobs({'FAIL_INPUTS': 'fixed'});
      expect(await ran(all), all.toSet());
      expect(await ran(all), {'fixed'});
      File('${root.path}/.knobs').deleteSync();
      expect(await ran(all), {'fixed'});
      expect(await ran(all), <String>{});
    },
  );

  test('two runs of one world side by side read each their own output, and '
      'the output named stays', () async {
    knobs({'OWN': '2'});
    final runs = [
      for (var i = 0; i < 2; i++)
        Process.run('bash', [
          '$model/check.sh',
          '--fresh',
          'fixed',
        ], environment: base),
    ];
    final paths = <String>[];
    for (final result in await Future.wait(runs)) {
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final named = RegExp(
        r'^fixed output: (\S+)$',
        multiLine: true,
      ).firstMatch(result.stdout as String);
      expect(named, isNotNull, reason: '${result.stdout}');
      paths.add(named![1]!);
    }
    expect(paths.toSet(), hasLength(2));
    expect(await ran(['--fresh', 'fixed']), {'fixed'});
    for (final path in paths) {
      expect(File(path).existsSync(), isTrue, reason: path);
    }
    // And what TLC wrote is in build/ too, to be read.
    expect(File('$model/build/mine').existsSync(), isTrue);
  });

  test(
    'another share of the machine runs the worlds again, the same not',
    () async {
      final four = {'SHARE_WORKERS': '4', 'SHARE_HEAP': '2048m'};
      expect(await ran(all, environment: four), all.toSet());
      expect(await ran(all, environment: four), <String>{});
      expect(await ran(all, environment: {...four, 'SHARE_WORKERS': '2'}), {
        'fixed',
        'other',
      });
      expect(await ran(all, environment: {...four, 'SHARE_HEAP': '1024m'}), {
        'fixed',
        'other',
      });
      // A mutant's heap is the one the jobs give it.
      const jobs = {'JOBS': '1', 'MODEL_JOBS': '1'};
      expect(
        await ran(all, environment: {...jobs, 'FAKE_MEMORY': '38654705664'}),
        all.toSet(),
      );
      expect(
        await ran(all, environment: {...jobs, 'FAKE_MEMORY': '38654705664'}),
        <String>{},
      );
      expect(
        await ran(all, environment: {...jobs, 'FAKE_MEMORY': '19327352832'}),
        {'mutants/flip'},
      );
    },
  );

  test('the check file changed as the run goes: each world runs and hashes '
      'one version', () async {
    knobs({'DO': 'world'});
    expect(await ran(['fixed', 'other']), {'fixed', 'other'});
    File('${root.path}/.knobs').deleteSync();
    // fixed passed on the file as it was, other on the file edited.
    expect(await ran(['fixed', 'other']), {'fixed'});
  });

  test('the library changed as the run goes is the next run\'s', () async {
    knobs({'DO': 'lib'});
    final result = await Process.run('bash', [
      '$model/check.sh',
      'fixed',
      'other',
    ], environment: base);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, isNot(contains('LIB-EDITED')));
    File('${root.path}/.knobs').deleteSync();
    expect(await ran(all), all.toSet());
  });

  test('the run\'s environment does not reach the check', () async {
    final bashEnv = File('${root.path}/.bash_env')
      ..writeAsStringSync(
        '[[ "\$*" == *--world* ]] && echo BASH_ENV >>"${root.path}/.leak"\n',
      );
    expect(
      await ran(
        all,
        environment: {
          'BASH_ENV': bashEnv.path,
          'TOY_LEAK': '1',
          'BASH_FUNC_toy_hook%%':
              '() {  echo toy_hook >>"${root.path}/.leak"\n}',
        },
      ),
      all.toSet(),
    );
    expect(linesOf(File('${root.path}/.leak')), isEmpty);
  });

  test('a job killed after its code is not written down', () async {
    final process = await Process.start(
      'bash',
      ['$model/check.sh', 'fixed', 'other'],
      environment: {...base, 'JOBS': '1', 'MODEL_JOBS': '1', 'HOLD': '1'},
    );
    final job = await until(
      'a job of fixed held',
      () =>
          linesOf(File('${root.path}/.held'))
              .where((line) => line.startsWith('fixed '))
              .firstOrNull
              ?.split(' ')
              .last,
    );
    await Process.run('kill', ['-KILL', job]);
    final other = await until(
      'a job of other held',
      () =>
          linesOf(File('${root.path}/.held'))
              .where((line) => line.startsWith('other '))
              .firstOrNull
              ?.split(' ')
              .last,
    );
    await Process.run('pkill', ['-P', other, 'sleep']);
    final stdout = await process.stdout
        .transform(systemEncoding.decoder)
        .join();
    expect(await process.exitCode, 1, reason: stdout);
    expect(stdout, contains('fixed: its run died'));
    expect(linesOf(File('${root.path}/.records')), ['run other']);
    expect(await ran(['fixed', 'other']), {'fixed'});
  });

  test('a run where ps is refused clears nothing, its own copy of the '
      'library least', () async {
    final dead = Directory(
      '$model/build/logs/fixed.20261213-100000.99999.1/states',
    )..createSync(recursive: true);
    for (final jobs in [
      <String, String>{},
      {'JOBS': '1', 'MODEL_JOBS': '1'},
    ]) {
      expect(
        await ran(
          ['--fresh', ...all],
          environment: {'FAKE_PS_DENY': '1', ...jobs},
        ),
        all.toSet(),
      );
    }
    expect(dead.existsSync(), isTrue);
  });

  test('a run clears what dead runs left, and none of a live one', () async {
    final logs = Directory('$model/build/logs')..createSync(recursive: true);
    // A pid no process has: the run of the cases is alive, launchd's too.
    const dead = 99999;
    Directory make(String name) =>
        Directory('${logs.path}/$name/states')..createSync(recursive: true);
    for (var i = 1; i <= 7; i++) {
      make('fixed.20261213-10000$i.$dead.$i');
    }
    final live = make('fixed.20261213-110000.$pid.1');
    final theirs = make('other.20261213-110000.1.1');
    final runs = Directory('$model/build/run.$dead')..createSync();
    final liveRun = Directory('$model/build/run.$pid')..createSync();
    expect(await ran(['other']), {'other'});
    final left =
        logs
            .listSync()
            .map((entry) => entry.path.split('/').last)
            .where((name) => name.contains('.$dead.'))
            .toList()
          ..sort();
    expect(left, [
      for (var i = 3; i <= 7; i++) 'fixed.20261213-10000$i.$dead.$i',
    ]);
    for (final name in left) {
      expect(
        Directory('${logs.path}/$name/states').existsSync(),
        isFalse,
        reason: name,
      );
    }
    expect(live.existsSync(), isTrue);
    expect(theirs.existsSync(), isTrue);
    expect(runs.existsSync(), isFalse);
    expect(liveRun.existsSync(), isTrue);
  });
}

/// The tracker's check of a world, as its check_world.sh has it, over a
/// java that prints what a case asks for instead of running TLC: what a
/// world must find comes from its .cfg, the actions of a model from its
/// root module (task 244).
void trackerCheck() {
  group("the tracker's check of a world", () {
    late String copy;
    late String bin;

    setUp(() async {
      copy = '${root.path}/tracker_model';
      final result = await Process.run('rsync', [
        '-a',
        '--exclude',
        'build/',
        '${Directory('tool/tracker_model').absolute.path}/',
        '$copy/',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      bin = '${root.path}/.tlc';
      Directory(bin).createSync();
      File('$bin/java')
          .writeAsStringSync('#!/bin/bash\ncat "${root.path}/.tlc-out"\n');
      await Process.run('chmod', ['+x', '$bin/java']);
    });

    Future<ProcessResult> check(String world, String tlc) {
      File('${root.path}/.tlc-out').writeAsStringSync(tlc);
      final build = Directory('${root.path}/.build')..createSync();
      return Process.run(
        'bash',
        // The library first, as the process of a world loads it: TLC starts
        // through its model_java.
        [
          '-c',
          'source "\$2" && source ./check_world.sh && check_world "\$1"',
          'bash',
          world,
          library,
        ],
        workingDirectory: copy,
        environment: {
          'PATH': '$bin:${Platform.environment['PATH']}',
          'BUILD': build.path,
          'JAR': '${root.path}/tla2tools.jar',
          'MODEL_WORKERS': '1',
          'MODEL_TLC_HEAP': '',
        },
      );
    }

    void setCfg(String world, String Function(String) change) {
      final cfg = File('$copy/$world.cfg');
      cfg.writeAsStringSync(change(cfg.readAsStringSync()));
    }

    const violated = 'Error: Invariant NoOwnRefusal is violated.\n';

    test('a world with a bug planted finds what its .cfg names', () async {
      final result = await check('codex', violated);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(result.stdout, contains('NoOwnRefusal violated, as recorded'));
    });

    test('no line "violation:", two, or another world\'s fail it', () async {
      final line = RegExp(r'^\\\* violation: .*\n', multiLine: true);
      final own = line.firstMatch(
        File('$copy/codex.cfg').readAsStringSync(),
      )![0]!;
      for (final (what, change) in [
        ('none', (String text) => text.replaceFirst(line, '')),
        ('two', (String text) => '$own$text'),
        (
          'another world\'s',
          (String text) => text.replaceFirst(
            own,
            own.replaceFirst('violation: codex ', 'violation: before '),
          ),
        ),
      ]) {
        final saved = File('$copy/codex.cfg').readAsStringSync();
        setCfg('codex', change);
        final result = await check('codex', violated);
        expect(result.exitCode, isNot(0), reason: what);
        expect(result.stdout, contains('violation:'), reason: what);
        File('$copy/codex.cfg').writeAsStringSync(saved);
      }
    });

    test('a world must move every action its root module lists', () async {
      final actions = RegExp(
        r'^\\\* actions: (.*)$',
        multiLine: true,
      ).firstMatch(File('$copy/MC.tla').readAsStringSync())![1]!.split(' ');
      String coverage(Iterable<String> moved) => [
        'Model checking completed. No error has been found.',
        for (final action in moved)
          '<$action line 1, col 1 to line 2, col 2 of module TrackerHold>: 3:4',
        '100 states generated, 42 distinct states found, 0 states left on queue.',
      ].join('\n');
      final all = await check('claude_restart', coverage(actions));
      expect(all.exitCode, 0, reason: '${all.stdout}${all.stderr}');
      expect(all.stdout, contains('42 states, all hold'));
      final short = await check(
        'claude_restart',
        coverage(actions.where((action) => action != 'Apply')),
      );
      expect(short.exitCode, isNot(0));
      expect(short.stdout, contains('never fires: Apply'));
    });
  });
}

/// The tracker's run whole, its check.sh over the library, with a java that
/// answers as TLC would for each world instead of running it: what an edit
/// of each of its files runs again (task 244).
void trackerRun() {
  group("the tracker's run", () {
    late String tool;

    setUp(() async {
      tool = '${root.path}/tool';
      final copy = await Process.run('rsync', [
        '-a',
        '--exclude',
        'build/',
        '${Directory('tool').absolute.path}/tracker_model',
        '${Directory('tool').absolute.path}/tla',
        '$tool/',
      ]);
      expect(copy.exitCode, 0, reason: '${copy.stderr}');
      final jar = File('$tool/lease_model/build/tla2tools.jar')
        ..createSync(recursive: true)
        ..writeAsStringSync('TLC\n');
      final sum = await Process.run('shasum', ['-a', '256', jar.path]);
      final library = File('$tool/tla/model_world.sh');
      library.writeAsStringSync(
        library.readAsStringSync().replaceFirst(
          RegExp(r'^TLC_SHA256=.*$', multiLine: true),
          'TLC_SHA256=${(sum.stdout as String).split(' ').first}',
        ),
      );
      // TLC as it answers: a mutant (its own java.io.tmpdir) violates every
      // property of its world; a world whose .cfg names a violation finds
      // it; another holds, every action of its root module moving.
      File('${root.path}/.bin/java').writeAsStringSync(r'''
#!/bin/bash
if [[ "$*" == *PrintFlagsFinal* ]]; then
  [[ "$*" =~ -Xmx([0-9]+)m ]] &&
    echo "   size_t MaxHeapSize = $((BASH_REMATCH[1] * 1048576)) {product} {command line}"
  exit 0
fi
if [[ "$*" == *-version* ]]; then
  echo 'openjdk version "21"' >&2
  exit 0
fi
cfg="" root="${*: -1}"
while (($#)); do
  [[ "$1" == -config ]] && cfg="$2"
  shift
done
if [[ "$*${cfg}" == *tmpdir* || "$PWD" == *.scratch ]]; then
  sed -n 's/^ *\([A-Za-z][A-Za-z0-9_]*\) *$/Error: Invariant \1 is violated./p' "${cfg}"
  exit 12
fi
read -r _ _ _ want < <(grep '^\\\* violation: ' "${cfg}")
if [[ "${want}" != none ]]; then
  echo "Error: Invariant ${want} is violated."
  exit 12
fi
echo 'Model checking completed. No error has been found.'
for action in $(sed -n 's/^\\\* actions: //p' "${root}"); do
  echo "<${action} line 1, col 1 to line 2, col 2 of module M>: 3:4"
done
echo '100 states generated, 42 distinct states found, 0 states left on queue.'
''');
    });

    const worlds = ['codex', 'claude_restart', 'stages_l', 'releases'];
    const mutant = 'releases-accept-takes-unfinished';

    Future<Set<String>> run(List<String> words) async {
      final result = await Process.run('bash', [
        '$tool/tracker_model/check.sh',
        '--no-queue',
        ...words,
      ], environment: base);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final out = result.stdout as String;
      return {
        for (final world in [...worlds, 'mutant $mutant'])
          if (RegExp(
            '^${RegExp.escape(world)}: (?!passed before)',
            multiLine: true,
          ).hasMatch(out))
            world,
      };
    }

    Future<Set<String>> both() async => {
      ...await run(worlds),
      ...await run(['mutants', mutant]),
    };

    void edit(String file) =>
        File('$tool/tracker_model/$file')
            .writeAsStringSync('# edit\n', mode: FileMode.append);

    // Each edit a case of its own, from the fresh model: thirteen runs under
    // one case's three minutes did not end at the load of a full check
    // (2026-12-14, task 300), as the toy model's did (task 279). And each
    // case twenty minutes: at a load of 100 on 14 cores a case's four runs
    // took three minutes and more (2026-12-14), and six of them did not end
    // in ten (task 466).
    group('checks each world and mutant apart, and an edit runs again only '
        'what reads it:', () {
      final everything = {...worlds, 'mutant $mutant'};
      // What is edited after the first run, how the run after it is asked,
      // what it checks again.
      final edits = [
        ('none', () {}, both, <String>{}),
        ('check.sh', () => edit('check.sh'), both, <String>{}),
        ('check_world.sh', () => edit('check_world.sh'), both, worlds.toSet()),
        (
          'check_mutant.sh',
          () => edit('check_mutant.sh'),
          both,
          {'mutant $mutant'},
        ),
        (
          'MCStages.tla',
          () {
            final stages = File('$tool/tracker_model/MCStages.tla');
            stages.writeAsStringSync(
              stages.readAsStringSync().replaceFirst(
                r'\* actions: ',
                r'\* actions: Spare ',
              ),
            );
          },
          () => run(worlds),
          {'stages_l'},
        ),
        (
          'model_world.sh',
          () => edit('../tla/model_world.sh'),
          both,
          everything,
        ),
        (
          'model_check.sh',
          () => edit('../tla/model_check.sh'),
          both,
          <String>{},
        ),
      ];
      for (final (what, change, again, checked) in edits) {
        test(what, timeout: const Timeout(Duration(minutes: 20)), () async {
          expect(await both(), everything, reason: 'the first run');
          change();
          expect(await again(), checked);
        });
      }

      test(
        'the worlds run again are written down with the file as it is',
        timeout: const Timeout(Duration(minutes: 20)),
        () async {
          expect(await run(worlds), worlds.toSet(), reason: 'the first run');
          edit('check_world.sh');
          expect(await run(worlds), worlds.toSet());
          expect(await run(worlds), <String>{});
        },
      );
    });
  });
}
