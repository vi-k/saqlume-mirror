library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/model_check_toy.dart';

/// The line between `tool/tla/model_world.sh`, whose bytes go in every
/// world's fingerprint, and `tool/tla/model_check.sh`, whose bytes go in none
/// (task 578). An edit of the second runs no world again, so nothing a
/// verdict depends on may stand there: a world would stay green by rules
/// that are gone. The heads of the two files say where the line goes.
void main() {
  setUpToyModel();

  final run = File('tool/tla/model_check.sh').readAsStringSync();
  final world = File('tool/tla/model_world.sh').readAsStringSync();

  // The files that check the worlds of each model. The tracker's check.sh is
  // not among them: it orders the run, and its bytes are in no fingerprint
  // (task 244).
  final checks = {
    for (final path in [
      for (final name in [
        'delivery',
        'event',
        'lease',
        'lease_store',
        'notice',
        'picker',
        'sleep',
      ])
        'tool/${name}_model/check.sh',
      'tool/tracker_model/check_world.sh',
      'tool/tracker_model/check_mutant.sh',
    ])
      path: File(path).readAsStringSync(),
  };

  test('the cases below read every model', () {
    final models = {
      for (final entry in Directory('tool').listSync())
        if (entry.path.endsWith('_model')) entry.path,
    };
    expect({for (final path in checks.keys) File(path).parent.path}, models);
  });

  test('what checks a world calls nothing of the run', () {
    expect(callsOf(definedIn(run), code(world)), isEmpty);
    // What the case is for: a call written in is found.
    expect(callsOf(definedIn(run), code('$world\nf() {\n  model_queue\n}\n')), {
      'model_queue',
    });
  });

  test('the check of a model calls nothing of the run', () {
    for (final MapEntry(key: path, value: text) in checks.entries) {
      expect(callsOf(definedIn(run), bodies(text)), isEmpty, reason: path);
    }
    final sleep = checks['tool/sleep_model/check.sh']!;
    expect(
      callsOf(
        definedIn(run),
        bodies(
          sleep.replaceFirst(
            'check_world() {\n',
            'check_world() {\n  _model_property "\$1"\n',
          ),
        ),
      ),
      {'_model_property'},
    );
  });

  test('the run defines no function of a check, nor a command it calls', () {
    final ofRun = definedIn(run);
    expect(ofRun, isNotEmpty);
    expect(
      ofRun.where((name) => !RegExp('^_?model_').hasMatch(name)),
      isEmpty,
      reason: 'a function named as a command stands in for it in a check',
    );
    expect(ofRun.intersection(definedIn(world)), isEmpty);
    for (final MapEntry(key: path, value: text) in checks.entries) {
      expect(ofRun.intersection(definedIn(text)), isEmpty, reason: path);
    }
  });

  test('what the run hands a check is known, each with its reason', () {
    // By value in the fingerprint (_model_settings); MODEL_HEAP of a world
    // checked apart, as only the tracker's check_mutant.sh reads it.
    const inFingerprint = {'MODEL_WORKERS', 'MODEL_TLC_HEAP', 'MODEL_HEAP'};
    // Shaping no verdict: whether a pass is looked for (FRESH), where it is
    // handed (PASS_TO), the number in the name of a world's folder (LOG_N),
    // and what model_world_check sets anew before it reads it (END, WHY,
    // LOG).
    const shapeNone = {
      'MODEL_FRESH',
      'MODEL_PASS_TO',
      'MODEL_LOG_N',
      'MODEL_END',
      'MODEL_WHY',
      'MODEL_LOG',
    };
    final read = code(world) + checks.values.map(bodies).join('\n');
    Set<String> handed(String run) => {
      for (final name in assignedIn(code(run)))
        if (RegExp('\\b$name\\b').hasMatch(read)) name,
    };
    expect(handed(run), {...inFingerprint, ...shapeNone});
    expect(handed('f() {\n  MODEL_DIR=/elsewhere\n}\n'), {'MODEL_DIR'});
  });

  test('what checks a world prints no words of the run', () {
    // model_java's alone, which goes in TLC's output as its failure.
    expect(
      [
        for (final line in code(world).split('\n'))
          if (RegExp(r'\becho\b').hasMatch(line)) line.trim(),
      ],
      [r'echo "cannot make a temporary folder for TLC in ${room}"'],
    );
    expect(world, isNot(contains('passed before on the same code')));
    expect(world, isNot(contains('not written down\\n')));
  });

  group(
    'another setting of the shell a world is checked in runs it again:',
    () {
      for (final setting in [
        'shopt -s nocasematch',
        'set -f; set +f; set -o noclobber',
        r"IFS=$'\n\t'",
      ]) {
        test(setting, () async {
          expect(await ran(all), all.toSet());
          expect(await ran(all), <String>{});
          final environment = {'SHELL_SET': setting};
          expect(await ran(all, environment: environment), all.toSet());
          expect(await ran(all, environment: environment), <String>{});
        });
      }
    },
  );
}

/// `text` without its lines of comment.
String code(String text) => text
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('#'))
    .join('\n');

final _start = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*)\(\) \{');

/// The functions `text` defines, as the scripts write them.
Set<String> definedIn(String text) => {
  for (final line in text.split('\n'))
    if (_start.firstMatch(line) case final match?) match[1]!,
};

/// The bodies of the functions `text` defines, without comments: what stands
/// outside them orders the run.
String bodies(String text) {
  final kept = <String>[];
  var inside = false;
  for (final line in code(text).split('\n')) {
    if (_start.hasMatch(line)) {
      kept.add(line);
      inside = !line.trimRight().endsWith('}');
    } else if (inside) {
      kept.add(line);
      if (line == '}') inside = false;
    }
  }
  return kept.join('\n');
}

/// Which of the functions `names` the code `text` names.
Set<String> callsOf(Set<String> names, String text) => {
  for (final match in RegExp('[A-Za-z_][A-Za-z0-9_]*').allMatches(text))
    if (names.contains(match[0])) match[0]!,
};

/// The variables the code `text` gives a value by `=` or `+=`, but for one
/// command alone (`IFS= read`, `LC_ALL=C sort`).
Set<String> assignedIn(String text) => {
  for (final match in RegExp(
    r'(?<![A-Za-z0-9_$\{"])([A-Z][A-Z0-9_]*)(?:\[[^\]]*\])?\+?=(?!=)(?!\S*\s+(?:read|sort)\b)',
  ).allMatches(text))
    match[1]!,
};
