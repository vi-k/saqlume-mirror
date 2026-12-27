@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/model_check_toy.dart';

/// The scripts of the models themselves, `tool/<name>_model/check.sh`, over
/// a java that answers in TLC's place instead of running it: no TLC runs.
/// The toy model's setup gives the repository of their own and the tools
/// of the machine (`test/support/model_check_toy.dart`).
void main() {
  setUpToyModel();

  const models = [
    'delivery',
    'event',
    'lease',
    'lease_store',
    'notice',
    'picker',
    'sleep',
    'tracker',
  ];
  late String tool;

  setUp(() async {
    tool = '${root.path}/tool';
    final here = Directory('tool').absolute.path;
    final copy = await Process.run('rsync', [
      '-a',
      '--exclude',
      'build/',
      for (final name in models) '$here/${name}_model',
      '$here/tla',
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
    // TLC as a case has it: the temporary folder each start was given goes
    // to .java-tmp, once TLC unpacked a standard module there; then what
    // .tlc-out says, or a world that holds.
    File('${root.path}/.bin/java').writeAsStringSync(
      r'''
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
tmp=""
for a in "$@"; do
  [[ "$a" == -Djava.io.tmpdir=* ]] && tmp="${a#*=}"
done
if [[ -n "${tmp}" && -d "${tmp}" ]] && : >"${tmp}/Naturals.tla"; then
  echo "${tmp}" >>"ROOT/.java-tmp"
else
  echo "no folder: '${tmp}'" >>"ROOT/.java-tmp"
fi
if [[ -f "ROOT/.tlc-out" ]]; then
  cat "ROOT/.tlc-out"
  exit 0
fi
echo 'Model checking completed. No error has been found.'
'''
          .replaceAll('ROOT', root.path),
    );
    await Process.run('chmod', ['+x', '${root.path}/.bin/java']);
  });

  Future<ProcessResult> run(
    String name,
    List<String> worlds, [
    Map<String, String> environment = const {},
  ]) => Process.run(
    'bash',
    ['$tool/${name}_model/check.sh', '--no-queue', '--fresh', ...worlds],
    environment: {...base, ...environment},
  );

  // Task 183: TLC unpacks its standard modules into Java's temporary
  // folder under their names and deletes them as it exits, and two at once
  // in one folder tore each other's files. Each world below runs TLC, and
  // the lease's own runs (traces, a recorded loss, a broken rule, the
  // coverage with its second run) once each.
  group('each start of TLC has a temporary folder of its own, gone after '
      'it:', () {
    const worlds = {
      'delivery': ['fixed', 'desk'],
      'event': ['fixed', 'clear'],
      'lease': ['traces', 'lost_drop', 'forgetful', 'coverage'],
      'lease_store': ['code', 'own'],
      'notice': ['files', 'single'],
      'picker': ['fixed', 'late'],
      'sleep': ['code', 'nogrant'],
      'tracker': ['claude', 'codex'],
    };
    for (final MapEntry(key: name, value: names) in worlds.entries) {
      test(name, () async {
        final result = await run(name, names);
        final why = '${result.stdout}${result.stderr}';
        final starts = linesOf(File('${root.path}/.java-tmp'));
        // The lease's coverage starts TLC twice.
        expect(
          starts,
          hasLength(names.length + (name == 'lease' ? 1 : 0)),
          reason: why,
        );
        for (final folder in starts) {
          // In the room of the world's copy, which goes with it.
          expect(folder, startsWith('$tool/${name}_model/build/copy.'));
          expect(Directory(folder).existsSync(), isFalse, reason: folder);
        }
        expect(starts.toSet(), hasLength(starts.length));
      });
    }
  });

  // Task 215: TLC's coverage prints <Action ...>: n:m, n the distinct
  // states the action found first and m the times it fired. An action
  // whose states others reach first counts n = 0 and fires all the same.
  group('an action fires by the times it fired, not by its states:', () {
    const worlds = {
      'delivery': 'fixed',
      'event': 'fixed',
      'lease_store': 'code',
      'notice': 'files',
      'picker': 'fixed',
      'sleep': 'code',
      'tracker': 'claude_restart',
    };
    for (final MapEntry(key: name, value: world) in worlds.entries) {
      test(name, () async {
        // The tracker's check knows every action of its root module; the
        // sleep's renewal finds no state of its own, as README.md says.
        final actions = switch (name) {
          'tracker' =>
            RegExp(r'^\\\* actions: (.*)$', multiLine: true)
                .firstMatch(
                  File('$tool/tracker_model/MC.tla').readAsStringSync(),
                )![1]!
                .split(' '),
          'sleep' => ['Renew', 'Held'],
          _ => ['Moved', 'Held'],
        };
        String coverage(String first) => [
          'Model checking completed. No error has been found.',
          '<${actions.first} line 1, col 1 to line 2, col 2 of module M>: '
              '$first',
          for (final action in actions.skip(1))
            '<$action line 3, col 1 to line 4, col 2 of module M>: 3:4',
          '100 states generated, 42 distinct states found, 0 states left on '
              'queue.',
        ].join('\n');
        final out = File('${root.path}/.tlc-out');

        out.writeAsStringSync(coverage('0:7'));
        final fired = await run(name, [world]);
        expect(fired.exitCode, 0, reason: '${fired.stdout}${fired.stderr}');
        expect(fired.stdout, contains('$world: 42 states, all hold'));

        out.writeAsStringSync(coverage('5:0'));
        final idle = await run(name, [world]);
        expect(idle.exitCode, 1, reason: '${idle.stdout}${idle.stderr}');
        expect(idle.stdout, contains('$world: never fires: ${actions.first} '));
      });
    }
  });

  // A world of each model that holds, and TLC saying so of it.
  const oneWorld = {
    'delivery': 'fixed',
    'event': 'fixed',
    'lease': 'no_restart',
    'lease_store': 'code',
    'notice': 'files',
    'picker': 'fixed',
    'sleep': 'code',
    'tracker': 'claude_restart',
  };

  File tlcHolds(String name) {
    final actions = switch (name) {
      'tracker' =>
        RegExp(r'^\\\* actions: (.*)$', multiLine: true)
            .firstMatch(
              File('$tool/tracker_model/MC.tla').readAsStringSync(),
            )![1]!
            .split(' '),
      'sleep' => ['Renew', 'Held'],
      _ => ['Moved', 'Held'],
    };
    final out = File('${root.path}/.tlc-out')
      ..writeAsStringSync(
        [
          'Model checking completed. No error has been found.',
          for (final action in actions)
            '<$action line 3, col 1 to line 4, col 2 of module M>: 3:4',
          '100 states generated, 42 distinct states found, 0 states '
              'left on queue.',
        ].join('\n'),
      );
    return out;
  }

  // Task 152: the night run of the models reads each model's file of
  // results, not its words: a world that holds is `ran`, one TLC broke is
  // `failed` with the property TLC named, whichever way the model runs its
  // worlds.
  group('each model writes its file of results:', () {
    for (final MapEntry(key: name, value: world) in oneWorld.entries) {
      test(name, () async {
        final out = tlcHolds(name);
        final results = File('${root.path}/.results-$name');
        final held = await run(name, [world], {'MODEL_RESULTS': results.path});
        expect(held.exitCode, 0, reason: '${held.stdout}${held.stderr}');
        var lines = results.readAsLinesSync();
        expect(lines.first, '# model results 1');
        expect(lines.skip(1).map((line) => line.split('\t').take(2)), [
          [world, 'ran'],
        ]);

        out.writeAsStringSync(
          'Error: Invariant NoStrandedThing is violated.\n'
          'The behavior up to this point is:\n',
        );
        results.deleteSync();
        final broken = await run(
          name,
          [world],
          {'MODEL_RESULTS': results.path},
        );
        expect(broken.exitCode, 1, reason: '${broken.stdout}');
        lines = results.readAsLinesSync();
        final line = lines.last.split('\t');
        expect(
          [line[0], line[1], line[3]],
          [world, 'failed', 'NoStrandedThing'],
        );
        expect(Directory(line[2]).existsSync(), isTrue, reason: line[2]);
      });
    }
  });

  // Task 578: an edit of the queue, the tiers or the words of a run took
  // every pass of every model, and the night after went over all of them.
  group('an edit of what orders the runs runs no world of a model again, '
      'one of what checks the worlds does:', () {
    for (final MapEntry(key: name, value: world) in oneWorld.entries) {
      test(name, () async {
        tlcHolds(name);
        final results = File('${root.path}/.results-$name');
        Future<String> ended() async {
          if (results.existsSync()) results.deleteSync();
          final result = await Process.run(
            'bash',
            ['$tool/${name}_model/check.sh', '--no-queue', world],
            environment: {...base, 'MODEL_RESULTS': results.path},
          );
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}${result.stderr}',
          );
          return results.readAsLinesSync().last.split('\t')[1];
        }

        void edit(String file) =>
            File('$tool/tla/$file')
                .writeAsStringSync('# edit\n', mode: FileMode.append);

        expect(await ended(), 'ran');
        edit('model_check.sh');
        expect(await ended(), 'cached');
        edit('model_world.sh');
        expect(await ended(), 'ran');
      });
    }
  });
}
