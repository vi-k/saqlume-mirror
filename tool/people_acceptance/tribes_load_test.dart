// The cost of many tribes (task 8 of the plan
// `docs/records/2026-11-06-world-split-plan.md`): four tribes of 25 cost a
// year no more than 1.2 times one tribe of 100 in the same settled world,
// judged by the median of passes once both are warm
// (`docs/records/2026-11-16-world-load-noise-report.md`). A failure counts
// only if a lone rerun fails it too, as the cost does in
// people_acceptance.dart. Run on its own:
//
//   TZ=UTC flutter test tool/people_acceptance/tribes_load_test.dart
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';

/// The most the four may cost over the one.
const dearerAtMost = 1.2;

/// A fail needs this many ms more as well, as in people_acceptance.dart.
const extraAtMost = 4.0;

/// Passes run and not judged: the first years of a variant cost up to
/// three times a later one, and its passes swing past both bounds at once
/// till some five are run.
const warmPasses = 8;

/// Passes judged, by the median of each measure.
const judgedPasses = 7;

/// A broadleaf world of seed 3 once its people came and settled.
World _settled() {
  final w = World.create(StartConditions.of(Preset.broadleaf), 3);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
    _step(w);
    final t = w.people.tribe!;
    if (!t.moving && t.moveRest > Nature.secondsPerYear / 2) break;
  }
  return w;
}

void _step(World w) {
  for (var k = 0; k < Nature.ticksPerStep; k++) {
    w.step();
  }
}

int _apart(int a, int b, int size) =>
    math.max((a % size - b % size).abs(), (a ~/ size - b ~/ size).abs());

/// A copy of [w] whose people never split, with [tribes] tribes of
/// [each] people in all, at camps no nearer than [People.farMove].
World _world(World w, int tribes, int each) {
  final json = jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>;
  final copy = World.fromJson(json);
  final old = copy.people;
  final people = People.fromJson(
    jsonDecode(jsonEncode(old.toJson())) as Map<String, Object?>,
    copy.seed,
    cells: copy.land.size * copy.land.size,
    splits: false,
  );
  // The acceptance is a test, run by `flutter test`, outside test/.
  // ignore: invalid_use_of_visible_for_testing_member
  copy.people = people;
  final first = people.tribe!;
  final m = people.mapOf(copy), size = m.size;
  final camps = [first.camp];
  while (camps.length < tribes) {
    camps.add(
      first.chooseCamp(
            m,
            from: camps.last,
            drinkSteps: people.drinkOf(copy).steps,
            ok: (i) => camps.every((c) => _apart(i, c, size) >= People.farMove),
          ) ??
          (throw StateError(
            'no camp ${People.farMove} apart for tribe ${camps.length}',
          )),
    );
  }
  people.tribes.clear();
  for (var t = 0; t < tribes; t++) {
    final camp = camps[t];
    final x = camp % size + 0.5, y = camp ~/ size + 0.5;
    people.tribes.add(
      Tribe(
        id: people.nextTribe++,
        people: [
          for (var k = 0; k < each; k++)
            Person(
              id: people.nextId++,
              name: 'P$t-$k',
              female: k.isEven,
              age: k % 4 == 3 ? 8 : 20.0 + k % 20,
              life: 70,
              x: x,
              y: y,
            ),
        ],
        camp: camp,
        arrivedYear: copy.year!,
        arrivedCount: each,
      ),
    );
  }
  return copy;
}

/// The milliseconds a year takes in [w].
double _year(World w) {
  final watch = Stopwatch()..start();
  for (var k = 0; k < Nature.stepsPerYear; k++) {
    _step(w);
  }
  return watch.elapsedMicroseconds / 1000;
}

/// One pass: the two variants live a year in turn, three times, so that a
/// change of load falls on both. The medians, one and four.
(double, double) _pass(World base) {
  final one = <double>[], four = <double>[];
  for (var i = 0; i < 3; i++) {
    one.add(_year(_world(base, 1, 100)));
    four.add(_year(_world(base, 4, 25)));
  }
  one.sort();
  four.sort();
  return (one[1], four[1]);
}

double _median(List<double> xs) => (xs.toList()..sort())[xs.length ~/ 2];

void main() {
  test('four tribes of 25 cost a year no more than one of 100', () {
    final base = _settled();
    for (var k = 0; k < warmPasses; k++) {
      _pass(base);
    }
    final ratios = <double>[], extras = <double>[];
    for (var run = 0; run < judgedPasses; run++) {
      final (one, four) = _pass(base);
      ratios.add(four / one);
      extras.add(four - one);
      // ignore: avoid_print
      print(
        'pass $run: one ${one.toStringAsFixed(1)} ms/y, '
        'four ${four.toStringAsFixed(1)} ms/y, '
        'x${ratios.last.toStringAsFixed(2)}, '
        '+${extras.last.toStringAsFixed(2)} ms',
      );
    }
    final ratio = _median(ratios), extra = _median(extras);
    // ignore: avoid_print
    print(
      'median: x${ratio.toStringAsFixed(2)}, '
      '+${extra.toStringAsFixed(2)} ms',
    );
    expect(
      !(ratio > dearerAtMost && extra > extraAtMost),
      isTrue,
      reason: 'four tribes cost too much more than one',
    );
  });
}
