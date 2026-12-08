import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_gaits.dart';
import 'package:saqlume/world/view/animal_scale.dart';

final class _Motion {
  _Motion(this.species, {double phase = 0, this.age = 3, this.dir = 0})
    : track = AnimalGait(species, phase) {
    sample();
  }
  final Species species;
  final AnimalGait track;
  final double age;
  final int dir;
  double distance = 0, seconds = 0;
  double get cycle => .46 * animalModelScale(species) * (age < 1 ? .6 : 1);
  GaitFrame sample() {
    final map = [
      Offset(distance, 0),
      Offset(0, distance),
      Offset(-distance, 0),
      Offset(0, -distance),
    ][dir];
    final f = track.at(
      map: map,
      ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
      seconds: seconds,
      age: age,
      dir: dir,
    );
    // Match the painter: far hind/fore, then near hind/fore.
    for (final far in [true, false]) {
      for (final fore in [false, true]) {
        f.foot(
          fore: fore,
          far: far,
          rest: Offset(fore ? 3 : -3, far ? -.5 : 0),
        );
      }
    }
    return f;
  }

  GaitFrame step(double phase, double pace) {
    final dx = sample().cycle * phase;
    distance += dx;
    seconds += dx / (species.speed * pace);
    return sample();
  }
}

List<GaitFrame> _steady(
  Species species,
  double pace, {
  double age = 3,
  int dir = 0,
}) {
  final m = _Motion(species, age: age, dir: dir);
  final frames = <GaitFrame>[];
  while (m.sample().phase < 5) {
    m.step(.002, pace);
  }
  final end = m.sample().phase + 1;
  while (m.sample().phase < end) {
    frames.add(m.step(.002, pace));
  }
  return frames;
}

Set<String> _planted(GaitFrame f) => {
  for (final p in f.contacts)
    if (p.planted) '${p.fore ? 'F' : 'H'}${p.far ? 'far' : 'near'}',
};

int _flights(List<GaitFrame> frames) {
  final air = frames.map((f) => _planted(f).isEmpty).toList();
  return [
    for (var i = 0; i < air.length; i++)
      if (air[i] && !air[(i + air.length - 1) % air.length]) i,
  ].length;
}

List<String> _order(List<GaitFrame> frames) {
  final events = <String>[];
  var before = _planted(frames.last);
  for (final f in frames) {
    final now = _planted(f);
    events.addAll(now.difference(before));
    before = now;
  }
  final start = events.indexOf('Hnear');
  return start < 0 ? events : [...events.skip(start), ...events.take(start)];
}

void main() {
  for (final species in [
    Species.redDeer,
    Species.moose,
    Species.lynx,
    Species.tiger,
    Species.aurochs,
    Species.saiga,
    Species.wolverine,
    Species.tapir,
  ]) {
    test('${species.name} uses rotary gallop', () {
      expect(_order(_steady(species, 2.2)), ['Hnear', 'Hfar', 'Ffar', 'Fnear']);
    });
  }
  for (final species in [
    Species.boar,
    Species.bison,
    Species.hyena,
    Species.polarBear,
    Species.arcticFox,
    Species.rhinoceros,
  ]) {
    test('${species.name} uses transverse gallop with one flight', () {
      final frames = _steady(species, 2.2);
      expect(_order(frames), ['Hnear', 'Hfar', 'Fnear', 'Ffar']);
      expect(_flights(frames), 1);
    });
  }
  test('wolf changes its gallop lead with speed', () {
    expect(_order(_steady(Species.wolf, 1.95)), [
      'Hnear',
      'Hfar',
      'Fnear',
      'Ffar',
    ]);
    expect(_order(_steady(Species.wolf, 2.4)), [
      'Hnear',
      'Hfar',
      'Ffar',
      'Fnear',
    ]);
  });
  test('camel intermediate speed pairs legs on the same side', () {
    final frames = _steady(Species.camel, 1.5);
    final pairs = frames.map(_planted).where((p) => p.length == 2);
    expect(pairs, isNotEmpty);
    expect(
      pairs.every(
        (p) =>
            p.containsAll({'Hnear', 'Fnear'}) ||
            p.containsAll({'Hfar', 'Ffar'}),
      ),
      isTrue,
    );
  });
  for (final species in [
    Species.brownBear,
    Species.polarBear,
    Species.slothBear,
  ]) {
    test('${species.name} runs with a four beat walk before galloping', () {
      final frames = _steady(species, 1.5);
      expect(_order(frames), ['Hnear', 'Fnear', 'Hfar', 'Ffar']);
      expect(_flights(frames), 0);
    });
  }
  test('hippo keeps diagonal contacts and becomes airborne at high speed', () {
    final frames = _steady(Species.hippopotamus, 2.2);
    expect(
      frames.where((f) => _planted(f).isEmpty).length / frames.length,
      closeTo(.15, .02),
    );
    expect(
      frames
          .where((f) => _planted(f).isNotEmpty)
          .every(
            (f) =>
                _planted(f).containsAll({'Hnear', 'Ffar'}) ||
                _planted(f).containsAll({'Hfar', 'Fnear'}),
          ),
      isTrue,
    );
  });
  for (final species in [Species.sable, Species.otter, Species.beaver]) {
    test('${species.name} bounds with simultaneous hind feet', () {
      final frames = _steady(species, 2.2);
      expect(
        frames.every(
          (f) => _planted(f).contains('Hnear') == _planted(f).contains('Hfar'),
        ),
        isTrue,
      );
      expect(_flights(frames), greaterThan(0));
    });
  }
  for (final species in [Species.crocodile, Species.monitorLizard]) {
    test('${species.name} keeps diagonal terrestrial support', () {
      final frames = _steady(species, 2.2);
      expect(frames.every((f) => _planted(f).isNotEmpty), isTrue);
      expect(
        frames
            .where((f) => _planted(f).length == 2)
            .every(
              (f) =>
                  _planted(f).containsAll({'Hnear', 'Ffar'}) ||
                  _planted(f).containsAll({'Hfar', 'Fnear'}),
            ),
        isTrue,
      );
    });
  }
  test(
    'faster running lengthens the stride as well as increasing frequency',
    () {
      for (final species in [Species.wolf, Species.cheetah, Species.redDeer]) {
        final slow = _steady(species, 1).last;
        final fast = _steady(species, 2.2).last;
        expect(fast.cycle, greaterThan(slow.cycle * 1.1));
        expect(fast.cycle, lessThan(slow.cycle * 2.2));
      }
    },
  );
  test(
    'flexible runners extend after hind support and gather after fore support',
    () {
      for (final species in [
        Species.cheetah,
        Species.leopard,
        Species.wolf,
        Species.sable,
        Species.otter,
      ]) {
        final frames = _steady(species, 2.4);
        GaitFrame at(double phase) => frames.reduce(
          (a, b) =>
              ((a.phase % 1) - phase).abs() < ((b.phase % 1) - phase).abs()
              ? a
              : b,
        );
        expect(at(.43).bodyStretch, greaterThan(1.02), reason: species.name);
        expect(at(.93).bodyStretch, lessThan(.98), reason: species.name);
      }
      expect(
        _steady(Species.elephant, 2.2).every((f) => f.bodyStretch == 1),
        isTrue,
      );
    },
  );
  test('canvas stretch and inverse feet agree in every projection', () {
    for (final dir in [0, 1, 2, 3]) {
      for (final age in [.5, 3.0]) {
        final m = _Motion(Species.cheetah, age: age, dir: dir);
        for (var i = 0; i < 500; i++) {
          final f = m.step(.01, 2.2);
          final recorder = PictureRecorder();
          final c = Canvas(recorder)
            ..translate(f.ground.dx, f.ground.dy - f.bodyLift);
          final size = animalModelScale(Species.cheetah) * (age < 1 ? .6 : 1);
          final matrix = Float64List(16)
            ..[0] = (dir == 1 || dir == 2 ? -1 : 1) * size
            ..[1] = (dir < 2 ? .23 : -.23) * size
            ..[5] = size
            ..[10] = 1
            ..[15] = 1;
          c.transform(matrix);
          var local = f.scaled(size, size).stretchBody(c);
          c.scale(1.03, 1.18);
          local = local.scaled(1.03, 1.18);
          c.translate(0, -1.2);
          local = local.translated(0, -1.2);
          final transform = c.getTransform();
          for (final foot in f.contacts) {
            final p = local.foot(
              fore: foot.fore,
              far: foot.far,
              rest: Offset.zero,
            );
            final actual = Offset(
              transform[0] * p.dx + transform[4] * p.dy + transform[12],
              transform[1] * p.dx + transform[5] * p.dy + transform[13],
            );
            // Canvas stores float32 transforms; tolerate subpixel rounding.
            expect((actual - foot.point).distance, lessThan(1e-5));
          }
          recorder.endRecording().dispose();
        }
      }
    }
  });
  // Hobbs & Clayton 2019: trunk COM is lowest in midstance at trot.
  test('trotting trunk sinks during diagonal support', () {
    final frames = _steady(Species.wildHorse, 1.5);
    GaitFrame at(double phase) => frames.reduce(
      (a, b) =>
          ((a.phase % 1) - phase).abs() < ((b.phase % 1) - phase).abs() ? a : b,
    );
    final mid = at(.24), flight = at(.49);
    expect(_planted(mid), {'Hnear', 'Ffar'});
    expect(_planted(flight), isEmpty);
    expect(mid.bodyLift, lessThan(flight.bodyLift));
  });
  for (final species in [Species.wildHorse, Species.wildAss, Species.zebra]) {
    test(
      '${species.name} transverse gallop has one flight after the forefeet',
      () {
        final frames = _steady(species, 2.2);
        expect(_order(frames), ['Hnear', 'Hfar', 'Fnear', 'Ffar']);
        expect(_flights(frames), 1);
        for (var i = 0; i < frames.length; i++) {
          if (_planted(frames[i]).isEmpty &&
              _planted(frames[(i + frames.length - 1) % frames.length])
                  .isNotEmpty) {
            expect(
              _planted(frames[(i + frames.length - 1) % frames.length])
                  .every((s) => s.startsWith('F')),
              isTrue,
            );
          }
        }
      },
    );
  }
  test(
    'cheetah rotary gallop reverses the forefoot lead and has two flights',
    () {
      final frames = _steady(Species.cheetah, 2.2);
      expect(_order(frames), ['Hnear', 'Hfar', 'Ffar', 'Fnear']);
      expect(_flights(frames), 2);
    },
  );
  for (final dir in [0, 1, 2, 3]) {
    for (final age in [.5, 3.0]) {
      test('giraffe skips trot and keeps support, direction $dir age $age', () {
        for (final pace in [1.5, 2.2]) {
          final frames = _steady(Species.giraffe, pace, age: age, dir: dir);
          expect(frames.every((f) => f.kind == GaitKind.gallop), isTrue);
          expect(_order(frames), ['Hnear', 'Hfar', 'Ffar', 'Fnear']);
          expect(frames.every((f) => _planted(f).isNotEmpty), isTrue);
        }
      });
    }
  }
  test(
    'profile changes preserve foot and torso continuity in both directions',
    () {
      for (final species in [...Species.values]) {
        for (final phase in [.03, .31, .68, .91]) {
          final m = _Motion(species, phase: phase);
          for (final pace in [1.0, 1.5, 2.2, 1.5, 1.0]) {
            final before = m.sample();
            final after = m.step(1e-7, pace);
            final feet = {
              for (final f in before.contacts) (f.fore, f.far): f.point,
            };
            for (final f in after.contacts) {
              expect(
                (f.point - feet[(f.fore, f.far)]!).distance,
                lessThan(1e-4),
                reason: '${species.name} seed $phase pace $pace',
              );
            }
            expect((after.bodyLift - before.bodyLift).abs(), lessThan(1e-4));
            expect(
              (after.bodyStretch - before.bodyStretch).abs(),
              lessThan(1e-4),
            );
            for (var i = 0; i < 300; i++) {
              m.step(.01, pace);
            }
          }
        }
      }
    },
  );
  test('giraffe never loses every support when changing speed', () {
    for (final phase in [0.0, .13, .37, .61, .89]) {
      final m = _Motion(Species.giraffe, phase: phase);
      for (final pace in [1.0, 1.5, 2.2, 1.0, 2.2, 1.0]) {
        for (var i = 0; i < 400; i++) {
          final f = m.step(.01, pace);
          expect(
            _planted(f),
            isNotEmpty,
            reason: 'seed $phase pace $pace phase ${f.phase}',
          );
        }
      }
    }
  });
}
