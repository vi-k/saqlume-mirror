@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/model_check_toy.dart';

/// Several worlds of `tool/tla/model_check.sh` at once. The toy model is
/// `test/support/model_check_toy.dart`.
void main() {
  setUpToyModel();

  group('several worlds at once', () {
    // A machine of 36 GiB, which has room for six.
    const jobs = {'JOBS': '1', 'MODEL_JOBS': '3', 'FAKE_MEMORY': '38654705664'};

    Future<ProcessResult> run(
      List<String> worlds, [
      Map<String, String> environment = const {},
    ]) => Process.run(
      'bash',
      ['$model/check.sh', ...worlds],
      environment: {...base, ...jobs, ...environment},
    );

    test('go at once and print in the order of the worlds', () async {
      final result = await run(all, {'SLOW': '1'});
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final journal = File('${root.path}/.journal').readAsLinesSync();
      expect(journal.take(3), everyElement(startsWith('start ')));
      expect(journal.last, 'end fixed');
      expect(
        (result.stdout as String)
            .split('\n')
            .where((line) => line.startsWith('ran ')),
        ['ran fixed', 'ran other', 'ran mutants/flip'],
      );
      expect(result.stdout, endsWith('all checks passed\n'));
      expect(result.stdout, isNot(contains('said ')));
      expect((result.stderr as String).trim().split('\n'), [
        'said fixed',
        'said other',
        'said mutants/flip',
      ]);
      expect(
        File('${root.path}/.git/model-passed').readAsLinesSync(),
        hasLength(3),
      );
    });

    test('a world that failed is not written down', () async {
      File('${root.path}/.fail-other').createSync();
      final result = await run(all);
      expect(result.exitCode, 1);
      expect(result.stdout, isNot(contains('all checks passed')));
      expect(await ran(all, code: 1), {'other'});
    });

    test('a world that passed before says so in its place', () async {
      expect(await ran(['other']), {'other'});
      final result = await run(all);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final lines = (result.stdout as String).trim().split('\n');
      expect(lines, hasLength(4));
      expect(lines[0], 'ran fixed');
      expect(lines[1], startsWith('other: passed before on the same code'));
      expect(lines[2], 'ran mutants/flip');
    });

    test('one at a time prints what model_run_worlds prints', () async {
      final one = await run(all, {'MODEL_JOBS': '1'});
      File('${root.path}/.git/model-passed').deleteSync();
      final plain = await Process.run('bash', [
        '$model/check.sh',
        ...all,
      ], environment: base);
      expect(one.stdout, plain.stdout);
      expect(one.exitCode, plain.exitCode);
    });

    /// Sends TERM to a run of `worlds` once `waits` of them are waiting, or
    /// `after` it started, and asks that nothing of it lives on; gives the
    /// time from the TERM to the run's exit.
    Future<Duration> stopped(
      List<String> worlds,
      Map<String, String> environment, {
      int waits = 0,
      Duration after = Duration.zero,
      Duration? again,
      String? killJob,
    }) async {
      final pids = File('${root.path}/.pids');
      if (pids.existsSync()) pids.deleteSync();
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...worlds],
        environment: {...base, ...jobs, 'SLOW': '30', ...environment},
      );
      await Future<void>.delayed(after);
      if (waits > 0) {
        final seen = await until('$waits waits', () {
          final lines = linesOf(pids);
          return lines.length >= waits ? lines : null;
        });
        expect(seen, hasLength(waits));
      }
      if (killJob != null) {
        // Its shell only: what it started is left to the run.
        final job = File('${root.path}/.jobs')
            .readAsLinesSync()
            .lastWhere((line) => line.startsWith('$killJob '))
            .split(' ')
            .last;
        await Process.run('kill', ['-KILL', job]);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      final stop = Stopwatch()..start();
      process.kill(ProcessSignal.sigterm);
      if (again != null) {
        await Future<void>.delayed(again);
        process.kill(ProcessSignal.sigint);
      }
      final code = await process.exitCode;
      final took = stop.elapsed;
      // Before its trap is set the run has started no world: TERM ends it
      // as any process.
      expect(code, after == Duration.zero ? 130 : anyOf(130, -15));
      // A wait that started after TERM writes its pid too.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      for (final pid
          in pids.existsSync() ? pids.readAsLinesSync() : <String>[]) {
        final alive = await Process.run('kill', ['-0', pid]);
        if (alive.exitCode == 0) await Process.run('kill', [pid]);
        expect(alive.exitCode, isNot(0), reason: 'pid $pid lives on');
      }
      final build = Directory('$model/build');
      expect(
        (build.existsSync() ? build.listSync() : <FileSystemEntity>[])
            .map((entry) => entry.path.split('/').last)
            .where((name) => name.startsWith('copy.')),
        isEmpty,
      );

      return took;
    }

    test('TERM stops every world and takes its copies away', () async {
      await stopped(all, {}, waits: 3);
    });

    test('the run ends after what it started, not before', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {
          ...base,
          ...jobs,
          'SLOW': '30',
          'LINGER': '1',
          'KILLS': '1',
        },
      );
      final pids = File('${root.path}/.pids');
      final waits = await until('3 waits', () {
        final lines = linesOf(pids);
        return lines.length >= 3 ? lines : null;
      });
      expect(waits, hasLength(3));
      final stop = Stopwatch()..start();
      process.kill(ProcessSignal.sigterm);
      expect(await process.exitCode, 130);
      stop.stop();
      // No delay: what the run started is gone as it exits.
      for (final pid in waits) {
        final alive = await Process.run('kill', ['-0', pid]);
        if (alive.exitCode == 0) await Process.run('kill', ['-KILL', pid]);
        expect(alive.exitCode, isNot(0), reason: 'pid $pid outlived the run');
      }
      // And it gave them time to end, not a KILL straight away. Asked of the
      // run's own kills, not of the waits: under a full check's load the
      // run was out 0.79 s after its TERM, one wait had left no word from
      // its trap that it went, no KILL of the run's had come that soon, and
      // what ended the wait is not found (task 254). A wait at nice 10
      // that got no turn in the ten seconds may be KILLed after them.
      final killed = linesOf(File('${root.path}/.kills'))
          .where((kill) => kill.startsWith('-KILL '));
      if (killed.isNotEmpty) {
        expect(
          stop.elapsed,
          greaterThanOrEqualTo(const Duration(seconds: 10)),
          reason: 'the run sent ${killed.join(', ')} before ten seconds',
        );
      }
    });

    test('a dead job whose group emptied gets no signal at a stop', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '30', 'KILLS': '1'},
      );
      final pids = File('${root.path}/.pids');
      await until('3 waits', () => linesOf(pids).length >= 3 ? true : null);
      final other = File('${root.path}/.jobs')
          .readAsLinesSync()
          .lastWhere((line) => line.startsWith('other '))
          .split(' ')
          .last;
      // other's job and all in its group gone; fixed still holds the print.
      final group = await Process.run('pgrep', ['-g', other]);
      await Process.run('kill', ['-KILL', other]);
      for (final pid in (group.stdout as String).trim().split('\n')) {
        if (pid.isNotEmpty) await Process.run('kill', ['-KILL', pid]);
      }
      // The run sees the job dead, asks after its group and finds it empty.
      await _lookedAt(other);
      process.kill(ProcessSignal.sigterm);
      expect(await process.exitCode, 130);
      final kills = File('${root.path}/.kills')
          .readAsLinesSync()
          .where((kill) => !kill.startsWith('-0 '));
      expect(kills, isNot(contains(endsWith(' -$other'))));
      for (final pid in pids.readAsLinesSync()) {
        final alive = await Process.run('kill', ['-0', pid]);
        if (alive.exitCode == 0) await Process.run('kill', ['-KILL', pid]);
      }
    });

    test('TERM stops what a later job started after its shell died', () async {
      // other's shell dies while fixed, ahead of it, holds the print.
      await stopped(all, {}, waits: 3, killJob: 'other');
    });

    test('the run waits for what a dead job left as it takes it off', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', 'fixed'],
        environment: {...base, ...jobs, 'SLOW': '30', 'LINGER': '1'},
      );
      final pids = File('${root.path}/.pids');
      final wait = await until('a wait', () => linesOf(pids).singleOrNull);
      final job = File('${root.path}/.jobs')
          .readAsLinesSync()
          .single
          .split(' ')
          .last;
      await Process.run('kill', ['-KILL', job]);
      expect(await process.exitCode, 1);
      final alive = await Process.run('kill', ['-0', wait]);
      if (alive.exitCode == 0) await Process.run('kill', ['-KILL', wait]);
      expect(alive.exitCode, isNot(0), reason: 'pid $wait outlived the run');
    });

    test('a world that ignores TERM is KILLed after ten seconds', () async {
      // From the TERM: the worlds may take a minute to start under load.
      final took = await stopped(['fixed', 'other'], {'DEAF': '1'}, waits: 2);
      expect(took, lessThan(const Duration(seconds: 40)));
    });

    test('a group gone empty gets no KILL meant for another', () async {
      // other's world ends on TERM, fixed's ignores it for ten seconds.
      await stopped(
        ['fixed', 'other'],
        {'DEAF': 'fixed', 'KILLS': '1'},
        waits: 2,
      );
      final other = File('${root.path}/.jobs')
          .readAsLinesSync()
          .lastWhere((line) => line.startsWith('other '))
          .split(' ')
          .last;
      final fixed = File('${root.path}/.jobs')
          .readAsLinesSync()
          .lastWhere((line) => line.startsWith('fixed '))
          .split(' ')
          .last;
      final kills = File('${root.path}/.kills').readAsLinesSync();
      expect(kills, contains('-KILL -- -$fixed'));
      expect(kills, isNot(contains('-KILL -- -$other')));
    });

    test('TERM stops what a job started after its shell died', () async {
      await stopped(all, {}, waits: 3, killJob: 'fixed');
    });

    test('TERM stops a run one at a time, and a run of one world', () async {
      await stopped(all, {'MODEL_JOBS': '1'}, waits: 1);
      await stopped(['other'], {}, waits: 1);
    });

    test('INT on top of TERM leaves nothing stopped', () async {
      // The INT comes as the run sends its TERMs, and as it sends its CONTs.
      for (final again in ['TERM', 'CONT']) {
        // stopped asks that each of the run's waits is gone: a stopped one
        // is alive.
        await stopped(['fixed', 'other'], {'AGAIN': again}, waits: 2);
      }
    });

    test('TERM as the worlds start leaves nothing either', () async {
      for (final ms in [150, 300, 450, 600, 750]) {
        await stopped(all, {}, after: Duration(milliseconds: ms));
      }
    });

    test('TERM stops a world that forks as it stops', () async {
      await stopped(
        ['fixed', 'other'],
        {'SPAWN': '1', 'SLOW': '0'},
        after: const Duration(milliseconds: 1500),
      );
    });

    test('TERM leaves alone a job that is done and not printed', () async {
      // other is done after five seconds, fixed holds the print for
      // fifteen: room for the case to come in between under load.
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '5', 'KILLS': '1'},
      );
      // Done: other's code written (it is the second world), and the run
      // has taken it off.
      await until("other's code", () => _code('world.1.code'));
      final other = _job('other');
      await _lookedAt(other);
      process.kill(ProcessSignal.sigterm);
      expect(await process.exitCode, 130);
      final kills = File('${root.path}/.kills').readAsLinesSync();
      expect(kills, contains(startsWith('-STOP ')));
      // The job's pid or its group, -pid, anywhere among a kill's words; a
      // kill -0 only asks whether anyone is there, and sends nothing.
      for (final kill in kills.where((kill) => !kill.startsWith('-0 '))) {
        expect(
          kill.split(' ').map((word) => word.replaceFirst(RegExp('^-'), '')),
          isNot(contains(other)),
          reason: kill,
        );
      }
    });

    test('the passes file keeps its mode as it is cut', () async {
      final passed = File('${root.path}/.git/model-passed');
      for (final (mode, umask, gnu) in [
        (0x1b4, '077', ''),
        (0x180, '022', ''),
        (0x1b4, '077', '1'),
      ]) {
        passed.writeAsStringSync(
          List.generate(2001, (i) => 'toy_model old$i x when where\n').join(),
        );
        await Process.run('chmod', [mode.toRadixString(8), passed.path]);
        final result = await Process.run(
          'bash',
          [
            '-c',
            'umask $umask; exec bash "\$@"',
            'bash',
            '$model/check.sh',
            '--fresh',
            ...all,
          ],
          environment: {...base, ...jobs, 'FAKE_GNU_STAT': gnu},
        );
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect(
          passed.readAsLinesSync().length,
          lessThan(1010),
          reason: 'GNU stat: $gnu',
        );
        expect(passed.statSync().mode & 0x1ff, mode, reason: 'umask $umask');
        expect(
          Directory('${root.path}/.git').listSync().map((e) => e.path),
          everyElement(isNot(contains('model-passed.'))),
        );
      }
    });

    test(
      'files a dead run left under the same pid are not this run\'s',
      () async {
        // The run is the shell that writes them: exec keeps its pid. A code 0
        // of fixed's number stands ready, and fixed's job is killed.
        final process = await Process.start(
          'bash',
          [
            '-c',
            r'mkdir -p "$1/build"; echo 0 >"$1/build/copy.$$.0.code"; '
                r'touch "$1/build/copy.$$.0.log"; shift; exec bash "$@"',
            'bash',
            model,
            '$model/check.sh',
            'fixed',
            'other',
          ],
          environment: {...base, ...jobs, 'SLOW': '1'},
        );
        final jobFile = File('${root.path}/.jobs');
        final job = (await until(
          "fixed's job",
          () =>
              linesOf(jobFile)
                  .where((line) => line.startsWith('fixed '))
                  .firstOrNull,
        )).split(' ').last;
        final waits = await Process.run('pgrep', ['-P', job]);
        await Process.run('kill', ['-KILL', job]);
        for (final wait in (waits.stdout as String).trim().split('\n')) {
          if (wait.isNotEmpty) await Process.run('kill', [wait]);
        }
        final stdout = await process.stdout
            .transform(systemEncoding.decoder)
            .join();
        expect(await process.exitCode, 1, reason: stdout);
        expect(stdout, contains('fixed: its run died'));
        expect(stdout, isNot(contains('all checks passed')));
      },
    );

    test('the run writes the passes down, never a job', () async {
      final result = await Process.run(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(File('${root.path}/.records').readAsLinesSync(), [
        'run fixed',
        'run other',
        'run mutants/flip',
      ]);
    });

    test('no folder for the run, no world runs', () async {
      final result = await Process.run(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'FAIL_MKTEMP': '1'},
      );
      expect(result.exitCode, 1);
      expect(result.stdout, isNot(contains('ran ')));
      expect(result.stderr, contains('cannot make a folder for the run'));
    });

    test('a folder a dead run left under the same pid goes', () async {
      final result = await Process.run(
        'bash',
        [
          '-c',
          r'mkdir -p "$1/build/copy.$$.abcdef"; shift; exec bash "$@"',
          'bash',
          model,
          '$model/check.sh',
          ...all,
        ],
        environment: {...base, ...jobs},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(Directory('$model/build').listSync(), isEmpty);
    });

    test('a world killed from outside fails', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '5'},
      );
      final pids = File('${root.path}/.pids');
      // The job that waits: the parent of the first wait.
      final wait = await until('a wait', () => linesOf(pids).firstOrNull);
      final parent = await Process.run('ps', ['-o', 'ppid=', '-p', wait]);
      await Process.run('kill', ['-KILL', (parent.stdout as String).trim()]);
      final stdout = await process.stdout
          .transform(systemEncoding.decoder)
          .join();
      expect(await process.exitCode, 1);
      expect(stdout, contains('its run died'));
      expect(stdout, isNot(contains('all checks passed')));
      // What the killed job started, the run ended.
      final alive = await Process.run('kill', ['-0', wait]);
      if (alive.exitCode == 0) await Process.run('kill', [wait]);
      expect(alive.exitCode, isNot(0), reason: 'pid $wait lives on');
    });

    test('a job killed after its code is not written down', () async {
      final process = await Process.start(
        'bash',
        ['$model/check.sh', 'fixed', 'other'],
        environment: {...base, ...jobs, 'HOLD': '1'},
      );
      // fixed's code written, its job held: kill it there.
      await until("fixed's code 0", () => _code('world.0.code', '0'));
      Future<String> held(String world) => until(
        'a job of $world held',
        () =>
            linesOf(File('${root.path}/.held'))
                .where((line) => line.startsWith('$world '))
                .firstOrNull
                ?.split(' ')
                .last,
      );

      await Process.run('kill', ['-KILL', await held('fixed')]);
      // other goes on.
      await Process.run('pkill', ['-P', await held('other'), 'sleep']);
      final stdout = await process.stdout
          .transform(systemEncoding.decoder)
          .join();
      expect(await process.exitCode, 1, reason: stdout);
      expect(stdout, contains('fixed: its run died'));
      final passed = File('${root.path}/.git/model-passed');
      expect(
        passed.existsSync() ? passed.readAsLinesSync() : <String>[],
        isNot(contains(startsWith('toy_model fixed '))),
      );
      expect(await ran(['fixed']), {'fixed'});
    });

    test('the copies of a run alive under another user stay', () async {
      // launchd's pid: alive, and kill -0 says no to anyone but root.
      final theirs = Directory('$model/build/copy.1.abcdef')
        ..createSync(recursive: true);
      expect(
        (await Process.run(
          'bash',
          ['$model/check.sh', ...all],
          environment: {...base, ...jobs},
        )).exitCode,
        0,
      );
      expect(theirs.existsSync(), isTrue);
      theirs.deleteSync();
    });

    test('a world whose files went after it was taken off ends', () async {
      // other is done and taken off while fixed holds the print; then its
      // files go from under the run. KILLS says when the run took it off.
      final process = await Process.start(
        'bash',
        ['$model/check.sh', ...all],
        environment: {...base, ...jobs, 'SLOW': '5', 'KILLS': '1'},
      );
      final code = await until("other's code", () => _code('world.1.code'));
      await _lookedAt(_job('other'));
      code.deleteSync();
      final exit = await process.exitCode.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      expect(exit, 0);
    });

    test('copies a dead run left go first', () async {
      final dead = Directory('$model/build/copy.999999.4')
        ..createSync(recursive: true);
      File('$model/build/copy.999999.4.log').createSync();
      expect(
        (await Process.run(
          'bash',
          ['$model/check.sh', ...all],
          environment: {...base, ...jobs},
        )).exitCode,
        0,
      );
      expect(dead.existsSync(), isFalse);
      expect(Directory('$model/build').listSync(), isEmpty);
    });

    test(
      'as many as cores, no more than 1.5 GiB shares of a quarter of memory',
      () async {
        Future<String> jobsOf(Map<String, String> environment) async {
          final result = await Process.run(
            'bash',
            [
              '-c',
              r'source "$1"; _model_jobs "$2"; echo "${MODEL_JOBS_NOW} ${MODEL_HEAP}"',
              'bash',
              '${root.path}/tla/model_check.sh',
              environment['WORLDS'] ?? '100',
            ],
            environment: {...base, ...environment},
          );
          expect(result.exitCode, 0, reason: '${result.stderr}');

          return (result.stdout as String).trim();
        }

        const gib = 1024 * 1024 * 1024;
        expect(
          await jobsOf({'FAKE_CORES': '14', 'FAKE_MEMORY': '${36 * gib}'}),
          '6 1536m',
        );
        expect(
          await jobsOf({'FAKE_CORES': '2', 'FAKE_MEMORY': '${36 * gib}'}),
          '2 4608m',
        );
        expect(
          await jobsOf({'FAKE_CORES': '8', 'FAKE_MEMORY': '${4 * gib}'}),
          '1 1024m',
        );
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            'MODEL_JOBS': '4',
          }),
          '4 2304m',
        );
        // MODEL_JOBS stands for the cores: the shares still bound it.
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            'MODEL_JOBS': '14',
          }),
          '6 1536m',
        );
        // One world takes the whole quarter.
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            'WORLDS': '1',
          }),
          '1 9216m',
        );
        expect((await jobsOf({})).split(' ').first, '1');
        // No memory known: no share to keep to, one at a time.
        expect(await jobsOf({'FAKE_CORES': '14', 'MODEL_JOBS': '4'}), '1');
        // _JAVA_OPTIONS outranks the command line: one at a time, with its
        // heap, its first heap or its java.io.tmpdir.
        // A Java that refuses the share: one at a time, Java's own heap.
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            'FAKE_JAVA_REFUSE': '1',
          }),
          '1',
        );
        // A file of options may set it unseen.
        for (final java in [
          {'JDK_JAVA_OPTIONS': '@${root.path}/.java-args-file'},
          {'_JAVA_OPTIONS': '-XX:VMOptionsFile=${root.path}/.vm'},
          {'JAVA_TOOL_OPTIONS': '-XX:Flags=${root.path}/.flags'},
          {'_JAVA_OPTIONS': '-XX:VMOpt"ions"File=${root.path}/.vm'},
        ]) {
          expect(
            await jobsOf({
              'FAKE_CORES': '14',
              'FAKE_MEMORY': '${36 * gib}',
              ...java,
            }),
            '1',
            reason: '$java',
          );
        }
        for (final variable in ['JAVA_TOOL_OPTIONS', 'JDK_JAVA_OPTIONS']) {
          expect(
            await jobsOf({
              'FAKE_CORES': '14',
              'FAKE_MEMORY': '${36 * gib}',
              variable: '-Xms1792m',
            }),
            '1',
            reason: variable,
          );
        }
        for (final options in ['-Xms2g', '-Djava.io.tmpdir=/tmp/one']) {
          expect(
            await jobsOf({
              'FAKE_CORES': '14',
              'FAKE_MEMORY': '${36 * gib}',
              '_JAVA_OPTIONS': options,
            }),
            '1',
            reason: options,
          );
        }
        expect(
          await jobsOf({
            'FAKE_CORES': '14',
            'FAKE_MEMORY': '${36 * gib}',
            '_JAVA_OPTIONS': '-Xmx2304m',
          }),
          '1',
        );
        // Linux: no sysctl memory, /proc/meminfo in kB.
        File('${root.path}/.meminfo')
            .writeAsStringSync('MemTotal:       37748736 kB\nMemFree: 1 kB\n');
        expect(await jobsOf({'FAKE_CORES': '14'}), '6 1536m');
      },
    );
  });
}

/// The code file of the run's copy whose name ends in [name], once it holds
/// [code], or anything when [code] is null; none before. The run makes and
/// takes away its copies as this looks: one gone mid-way is none yet.
File? _code(String name, [String? code]) {
  final build = Directory('$model/build');
  try {
    if (!build.existsSync()) return null;
    for (final entry in build.listSync(recursive: true)) {
      if (!entry.path.endsWith('/$name')) continue;
      final text = File(entry.path).readAsStringSync().trim();
      if (code == null ? text.isNotEmpty : text == code) {
        return File(entry.path);
      }
    }
  } on FileSystemException {
    return null;
  }
  return null;
}

/// The pid of [world]'s job, as the world wrote it to `.jobs`.
String _job(String world) =>
    linesOf(File('${root.path}/.jobs'))
        .lastWhere((line) => line.startsWith('$world '))
        .split(' ')
        .last;

/// Once the run, under KILLS, has asked after the group of [job] and gone
/// on: it does so as it takes off a job that wrote its code, or finds one
/// dead. Not by the job's pid alone: bash reaps a dead job on its own,
/// before the run reads its code. The line is written before the kill it
/// names; a later one says the run is past it.
Future<void> _lookedAt(String job) =>
    until("the run's look at the group of $job", () {
      final kills = linesOf(File('${root.path}/.kills'));
      final at = kills.indexOf('-0 -- -$job');
      return at >= 0 && at < kills.length - 1 ? true : null;
    });
