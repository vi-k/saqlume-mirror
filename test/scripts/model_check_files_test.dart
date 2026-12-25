@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/model_check_toy.dart';

/// What a world of `tool/tla/model_check.sh` reads and runs on: its copy
/// of the files, Java, TLC's jar, the modules it names (task 141). The toy
/// model is `test/support/model_check_toy.dart`.
void main() {
  setUpToyModel();

  test('a world runs on a copy of its files made before it', () async {
    expect(await ran(['other']), {'other'});
    // other sees what changed as fixed ran; fixed ran on what it was before.
    expect(await ran(['fixed', 'other'], environment: {'DO': 'live'}), {
      'fixed',
      'other',
    });
    write('traces.jsonl', '{}\n');
    expect(await ran(all), {'mutants/flip'});
  });

  test('a world that changes its own files is not written down', () async {
    expect(await ran(['fixed'], environment: {'DO': 'own'}), {'fixed'});
    expect(await ran(['fixed']), {'fixed'});
    expect(File('$model/traces.jsonl').readAsStringSync(), '{}\n');
  });

  test('a script changed as the run goes writes nothing more down', () async {
    expect(await ran(['fixed', 'other'], environment: {'DO': 'script'}), {
      'fixed',
      'other',
    });
    expect(await ran(all), all.toSet());
  });

  test('Java changed as the run goes is the next world\'s', () async {
    expect(await ran(['other']), {'other'});
    expect(await ran(['fixed', 'other'], environment: {'DO': 'java'}), {
      'fixed',
      'other',
    });
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test(
    'a world runs on TLC\'s jar, and another jar writes nothing down',
    () async {
      expect(await ran(['other']), {'other'});
      expect(await ran(['fixed', 'other'], environment: {'DO': 'jar'}), {
        'fixed',
        'other',
      });
      expect(await ran(['other']), {'other'});
    },
  );

  test('what else a world runs is its own', () async {
    expect(await ran(all), all.toSet());
    expect(await ran(all, environment: {'TOOL': 'b'}), {'other'});
  });

  test('a module standing in for a standard one counts for all', () async {
    expect(await ran(all), all.toSet());
    write('sequences.tla', '---- MODULE Sequences ----\n');
    expect(await ran(all), all.toSet());
    write('sequences.tla', '---- MODULE Sequences ----\nX == 1\n');
    expect(await ran(all), all.toSet());
  });

  test('a module is found whatever the case of its file name', () async {
    File('$model/Core.tla').deleteSync();
    write('core.tla', '---- MODULE Core ----\n');
    expect(await ran(all), all.toSet());
    write('core.tla', '---- MODULE Core ----\nX == 1\n');
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test('a file with a space in its name is one file', () async {
    write('README.md fixed.cfg', 'INVARIANT Safe\n');
    expect(await ran(['README.md fixed']), {'README.md fixed'});
    write('README.md fixed.cfg', 'INVARIANT Live\n');
    expect(await ran(['README.md fixed']), {'README.md fixed'});
  });

  test('a file git ignores is read, Python\'s cache is not', () async {
    File('${root.path}/.gitignore').writeAsStringSync('*.pyc\n');
    expect(await ran(all), all.toSet());
    write('json.pyc', '');
    expect(await ran(all), all.toSet());
    write('__pycache__/trace.cpython-313.pyc', '');
    expect(await ran(all), <String>{});
  });

  // Each spelling a case of its own: nineteen runs under one case's three
  // minutes did not end beside other sessions' checks (task 466).
  group('Java options that read a file take and write no pass:', () {
    for (final (variable, options) in [
      ('JDK_JAVA_OPTIONS', '@FILE'),
      ('JDK_JAVA_OPTIONS', '"@FILE"'),
      ('JDK_JAVA_OPTIONS', '@../.java-args-file'),
      ('_JAVA_OPTIONS', '-XX:VMOptionsFile=FILE'),
      ('JAVA_TOOL_OPTIONS', '-XX:Flags=FILE'),
      // Java joins a word's quoted pieces.
      ('_JAVA_OPTIONS', '-XX:VMOpt"ions"File=FILE'),
    ]) {
      test('$variable=$options', () async {
        final file = File('${root.path}/.java-args-file')
          ..writeAsStringSync('--limit-modules java.se\n');
        final java = {variable: options.replaceFirst('FILE', file.path)};
        expect(await ran(['fixed']), {'fixed'});
        // The pass written without them is not taken with them, they write
        // none, and it stands.
        expect(await ran(all, environment: java), all.toSet());
        expect(await ran(all, environment: java), all.toSet());
        expect(await ran(['fixed']), <String>{});
      });
    }
  });

  test('a run without HOME runs', () async {
    final result = await Process.run('env', [
      '-u',
      'HOME',
      'bash',
      '$model/check.sh',
      'fixed',
    ], environment: base);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, contains('ran fixed'));
  });

  test('a run called by a relative path skips what passed', () async {
    Future<String> run() async {
      final result = await Process.run(
        'bash',
        ['toy_model/check.sh', 'fixed'],
        workingDirectory: root.path,
        environment: base,
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');

      return result.stdout as String;
    }

    expect(await run(), contains('ran fixed'));
    expect(await run(), contains('fixed: passed before on the same code'));
  });

  test('a link out of the model folder is read as what it points at', () async {
    File('${root.path}/shared/Core.tla')
      ..createSync(recursive: true)
      ..writeAsStringSync('---- MODULE Core ----\n');
    File('$model/Core.tla').deleteSync();
    Link('$model/Core.tla').createSync('../shared/Core.tla');
    expect(await ran(all), all.toSet());
    File('${root.path}/shared/Core.tla').writeAsStringSync('X == 1\n');
    expect(await ran(all), {'fixed', 'mutants/flip'});
  });

  test('copies go after each world, and those of a dead run', () async {
    // A run that died, and one going on: this one.
    final dead = File('$model/build/copy.999999.jar')
      ..createSync(recursive: true);
    Directory('$model/build/copy.999999').createSync();
    final live = Directory('$model/build/copy.$pid')..createSync();
    expect(await ran(all), all.toSet());
    expect(dead.existsSync(), isFalse);
    expect(Directory('$model/build/copy.999999').existsSync(), isFalse);
    expect(live.existsSync(), isTrue);
    live.deleteSync();
    expect(leftInBuild(), isEmpty);
  });
}
