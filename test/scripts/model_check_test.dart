@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/model_check_toy.dart';

/// `tool/tla/model_check.sh` does not walk again a world of a TLA+ model
/// that passed on the same files (task 141): what a run skips and what it
/// runs again. The toy model is `test/support/model_check_toy.dart`.
void main() {
  setUpToyModel();

  test('a world that passed is not run again, and the run says when', () async {
    expect(await ran(all), all.toSet());
    final result = await Process.run('bash', [
      '$model/check.sh',
      'fixed',
    ], environment: base);
    expect(
      result.stdout,
      matches(
        RegExp(
          r'^fixed: passed before on the same code, not run: '
          r'\d{4}-\d\d-\d\dT\d\d:\d\d \S+\nall checks passed\n$',
        ),
      ),
    );
    expect(
      File('${root.path}/.git/model-passed').readAsLinesSync(),
      hasLength(3),
    );
  });

  test('a run refuses while the models are paused, and runs with '
      'MODEL_PAUSE_IGNORE', () async {
    File('${root.path}/.git/models-paused')
        .writeAsStringSync('the owner stopped them (epic 138)\n');
    final result = await Process.run('bash', [
      '$model/check.sh',
      'fixed',
    ], environment: base);
    expect(result.exitCode, 4, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, isEmpty, reason: 'no world ran');
    expect(result.stderr, contains('model runs are paused'));
    expect(result.stderr, contains('the owner stopped them (epic 138)'));
    expect(await ran(['fixed'], environment: {'MODEL_PAUSE_IGNORE': '1'}), {
      'fixed',
    });
  });

  // Each change a case of its own: eleven changes of two runs each under
  // one case's three minutes did not end at the load of a full check
  // (2026-12-12, task 279).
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
      'its own .cfg': (() => write('other.cfg', 'INVARIANT Live\n'), {'other'}),
      'its mutant': (
        () => write('mutants/flip.mutant', 'in: Init\n'),
        {'mutants/flip'},
      ),
      'a file no world owns': (
        () => write('traces.jsonl', '[]\n'),
        all.toSet(),
      ),
      'a new file no world owns': (
        () => write('trace.py', 'print()\n'),
        all.toSet(),
      ),
      'the model\'s script': (
        () => write(
          'check.sh',
          '${File('$model/check.sh').readAsStringSync()}# edit\n',
        ),
        all.toSet(),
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
      'a document': (() => write('README.md', '# Toy model\n'), <String>{}),
      'what TLC left in build/': (
        () => write('build/fixed.out', 'states\n'),
        <String>{},
      ),
      'a module no world reads': (
        () => write('Spare.tla', '---- MODULE Spare ----\n'),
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

  test('a world that failed is run again', () async {
    File('${root.path}/.fail-other').createSync();
    expect(await ran(all, code: 1), all.toSet());
    expect(await ran(all, code: 1), {'other'});
    File('${root.path}/.fail-other').deleteSync();
    expect(await ran(all), {'other'});
    expect(await ran(all), <String>{});
  });

  test('--fresh runs every world and writes what passed', () async {
    expect(await ran(all), all.toSet());
    expect(await ran(['--fresh', ...all]), all.toSet());
    expect(await ran(all), <String>{});
    expect(
      File('${root.path}/.git/model-passed').readAsLinesSync(),
      hasLength(6),
    );
  });

  test('a run that writes traces or counterexamples records nothing', () async {
    for (final variable in ['WRITE_TRACES', 'WRITE_COUNTEREXAMPLES']) {
      expect(await ran(all, environment: {variable: '1'}), all.toSet());
      expect(File('${root.path}/.git/model-passed').existsSync(), isFalse);
    }
    expect(await ran(all), all.toSet());
    expect(await ran(all, environment: {'WRITE_TRACES': '1'}), all.toSet());
  });

  test('a world whose files cannot be had runs', () async {
    File('$model/MC.tla').deleteSync();
    expect(await ran(all), all.toSet());
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test('a model out of git runs every world', () async {
    Directory('${root.path}/.git').deleteSync(recursive: true);
    expect(
      await ran(all, environment: {'GIT_CEILING_DIRECTORIES': root.path}),
      all.toSet(),
    );
    expect(
      await ran(all, environment: {'GIT_CEILING_DIRECTORIES': root.path}),
      all.toSet(),
    );
  });

  test('a file is hashed as it is on disk, whatever git makes of it', () async {
    await Process.run('git', [
      'config',
      'core.autocrlf',
      'input',
    ], workingDirectory: root.path);
    expect(await ran(all), all.toSet());
    write('fixed.cfg', 'INVARIANT Safe\r\n');
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test('another Java runs every world again, and none says nothing', () async {
    expect(await ran(all), all.toSet());
    expect(await ran(all, environment: {'FAKE_JAVA': '17'}), all.toSet());
    expect(await ran(all, environment: {'FAKE_JAVA': '17'}), <String>{});
    for (var i = 0; i < 2; i++) {
      expect(await ran(all, environment: {'FAKE_JAVA': 'fail'}), all.toSet());
    }
  });
}
