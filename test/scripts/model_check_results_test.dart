@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/model_check_toy.dart';

/// The file of the worlds' results of `tool/tla/model_check.sh` (task 152):
/// with MODEL_RESULTS set, a line on each world, whatever way the model
/// runs its worlds; the night run of the models reads it instead of the
/// models' words. The toy model is `test/support/model_check_toy.dart`.
void main() {
  setUpToyModel();

  String results() => '${root.path}/.results';

  Future<ProcessResult> run(
    List<String> worlds, [
    Map<String, String> environment = const {},
  ]) => Process.run(
    'bash',
    ['$model/check.sh', ...worlds],
    environment: {...base, 'MODEL_RESULTS': results(), ...environment},
  );

  /// The lines of the file but its header, each split at its tabs.
  List<List<String>> lines() {
    final all = File(results()).readAsLinesSync();
    expect(all.first, '# model results 1');
    return [for (final line in all.skip(1)) line.split('\t')];
  }

  void say(String world, String text) =>
      File('${root.path}/.say-${world.replaceAll('/', '-')}')
          .writeAsStringSync(text);

  void tlc(String world, String text) =>
      File('${root.path}/.tlc-${world.replaceAll('/', '-')}')
          .writeAsStringSync(text);

  for (final (way, knobs) in [
    ('one by one', const <String, String>{}),
    (
      'as jobs',
      const {'JOBS': '1', 'MODEL_JOBS': '3', 'FAKE_MEMORY': '38654705664'},
    ),
  ]) {
    group(way, () {
      test(
        'each world ran, then each passed before on the same code',
        () async {
          var result = await run(all, knobs);
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}${result.stderr}',
          );
          expect(result.stdout, contains('ran fixed'));
          expect(
            [for (final line in lines()) line.take(2).toList()],
            [
              ['fixed', 'ran'],
              ['other', 'ran'],
              ['mutants/flip', 'ran'],
            ],
          );
          expect(lines().every((line) => line.length == 4), isTrue);
          File(results()).deleteSync();
          result = await run(all, knobs);
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}${result.stderr}',
          );
          expect(lines(), [
            ['fixed', 'cached', '-', '-'],
            ['other', 'cached', '-', '-'],
            ['mutants/flip', 'cached', '-', '-'],
          ]);
        },
      );

      test('a failed world says the property it broke: its check\'s word '
          'first, then TLC\'s error, else -', () async {
        for (final world in all) {
          File('${root.path}/.fail-${world.replaceAll('/', '-')}').createSync();
        }
        say('mutants/flip', 'expected Flip to be violated; full output: x\n');
        tlc('mutants/flip', 'Error: Invariant Safe is violated.\n');
        tlc('fixed', 'Error: Invariant Safe is violated.\n');
        final result = await run(all, knobs);
        expect(result.exitCode, 1);
        // The words of a check are printed still.
        expect(result.stdout, contains('expected Flip to be violated'));
        final got = lines();
        expect(
          [for (final line in got) (line[0], line[1], line[3])],
          [
            ('fixed', 'failed', 'Safe'),
            // Its TLC gave no verdict: it died, as a JVM that would not
            // start or ran out of memory or disk (review of task 152,
            // finding 1).
            ('other', 'died', '-'),
            ('mutants/flip', 'failed', 'Flip'),
          ],
        );
        // The output of a world is its folder, with what TLC wrote.
        expect(File('${got[0][2]}/fixed.out').existsSync(), isTrue);
      });

      test('TLC\'s last run is what says: a second that broke off after a '
          'first that finished died, a walk at random that finished failed, '
          'one out of memory died (review of task 152, round 2)', () async {
        for (final world in all) {
          File('${root.path}/.fail-${world.replaceAll('/', '-')}').createSync();
        }
        tlc('fixed', 'Model checking completed. No error has been found.\n');
        File('${root.path}/.tlc2-fixed').writeAsStringSync('');
        tlc(
          'other',
          'The number of states generated: 9\nFinished in 01s at (x)\n',
        );
        tlc(
          'mutants/flip',
          'Exception in thread "main" java.lang.OutOfMemoryError: Java heap '
              'space\nFinished in 01s at (x)\n',
        );
        await run(all, knobs);
        expect(
          [for (final line in lines()) (line[0], line[1])],
          [('fixed', 'died'), ('other', 'failed'), ('mutants/flip', 'died')],
        );
      });

      test('a temporal property and an action property are said too', () async {
        for (final world in ['fixed', 'other']) {
          File('${root.path}/.fail-$world').createSync();
        }
        tlc('fixed', 'Error: Temporal properties were violated.\n');
        tlc('other', 'Error: Action property Step of the spec is violated.\n');
        await run(['fixed', 'other'], knobs);
        expect([for (final line in lines()) line[3]], ['temporal', 'Step']);
      });
    });
  }

  test('a run that cannot make its folder refuses each world', () async {
    final result = await run(all, const {
      'JOBS': '1',
      'MODEL_JOBS': '3',
      'FAKE_MEMORY': '38654705664',
      'FAIL_MKTEMP': '1',
    });
    expect(result.exitCode, 1);
    expect(lines(), [
      ['fixed', 'refused', '-', '-'],
      ['other', 'refused', '-', '-'],
      ['mutants/flip', 'refused', '-', '-'],
    ]);
  });

  test('a job killed after its start died', () async {
    // The job waits in its world; a KILL of its shell leaves no code.
    final process = await Process.start(
      'bash',
      ['$model/check.sh', 'fixed', 'other'],
      environment: {
        ...base,
        'MODEL_RESULTS': results(),
        'JOBS': '1',
        'MODEL_JOBS': '1',
        'SLOW': '1',
      },
    );
    final jobs = File('${root.path}/.jobs');
    final line = await until('the first job', () {
      final read = linesOf(jobs);
      return read.isEmpty ? null : read.first;
    });
    Process.killPid(int.parse(line.split(' ')[1]), ProcessSignal.sigkill);
    expect(await process.exitCode, 1);
    expect(lines().first, ['fixed', 'died', '-', '-']);
    expect(lines()[1].take(2), ['other', 'ran']);
  });

  test('with no MODEL_RESULTS no file is written and a run prints as '
      'before', () async {
    final result = await Process.run('bash', [
      '$model/check.sh',
      ...all,
    ], environment: base);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(File(results()).existsSync(), isFalse);
    expect(
      (result.stdout as String)
          .split('\n')
          .where((line) => line.startsWith('ran ')),
      ['ran fixed', 'ran other', 'ran mutants/flip'],
    );
  });

  group('a model checking its worlds apart', () {
    setUp(useCheckFiles);

    test('says ran, cached and failed the same way', () async {
      var result = await run(['fixed', 'other']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(result.stdout, contains('ran fixed'));
      expect(
        [for (final line in lines()) line.take(2).toList()],
        [
          ['fixed', 'ran'],
          ['other', 'ran'],
        ],
      );
      File(results()).deleteSync();
      File('${root.path}/.fail-other').createSync();
      write('other.cfg', 'INVARIANT Live\n');
      result = await run(['fixed', 'other']);
      expect(result.exitCode, 1);
      expect(
        [for (final line in lines()) line.take(2).toList()],
        [
          ['fixed', 'cached'],
          // Its TLC said nothing: died, not red.
          ['other', 'died'],
        ],
      );
    });
  });
}
