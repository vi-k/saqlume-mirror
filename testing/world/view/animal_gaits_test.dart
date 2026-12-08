import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_gaits.dart';

Offset project(Offset p) => Offset((p.dx - p.dy) * 12, (p.dx + p.dy) * 6);

void main() {
  for (final dir in [0, 1, 2, 3]) {
    for (final age in [0.5, 2.0]) {
      test('a planted hoof stays on the map, direction $dir age $age', () {
        final track = AnimalGait(Species.moose);
        final way = [
          const Offset(1, 0),
          const Offset(0, 1),
          const Offset(-1, 0),
          const Offset(0, -1),
        ][dir];
        Offset? contact;
        for (var i = 0; i < 5; i++) {
          final map = way * (.45 * i / 60);
          final frame = track.at(
            map: map,
            ground: project(map),
            seconds: i / 60,
            dir: dir,
            age: age,
          );
          final foot = frame.foot(
            fore: false,
            far: false,
            rest: const Offset(-3, 0),
            lift: 1,
          );
          final onMap = frame.toGround(foot, scale: const Offset(1, 1));
          contact ??= onMap;
          expect((onMap - contact).distance, lessThan(1e-9));
        }
      });
    }
  }
  test('phase follows distance and is stable on repaint and pause', () {
    final track = AnimalGait(Species.moose);
    final first = track.at(map: Offset.zero, ground: Offset.zero, seconds: 0);
    final next = track.at(
      map: const Offset(.02, 0),
      ground: project(const Offset(.02, 0)),
      seconds: .1,
    );
    expect(next.phase, greaterThan(first.phase));
    expect(
      track.at(
        map: const Offset(.02, 0),
        ground: project(const Offset(.02, 0)),
        seconds: .1,
      ),
      same(next),
    );
    final paused = track.at(
      map: const Offset(.02, 0),
      ground: project(const Offset(.02, 0)),
      seconds: .2,
    );
    expect(paused.phase, next.phase);
    final slow = AnimalGait(Species.moose)
      ..at(map: Offset.zero, ground: Offset.zero, seconds: 0);
    expect(
      slow
          .at(
            map: const Offset(.02, 0),
            ground: project(const Offset(.02, 0)),
            seconds: .2,
          )
          .phase,
      next.phase,
    );
  });
  test('a direction change preserves an already planted foot', () {
    final track = AnimalGait(Species.moose);
    final a = track.at(map: Offset.zero, ground: Offset.zero, seconds: 0);
    final p = a.foot(fore: false, far: false, rest: const Offset(-3, 0));
    final anchor = a.toGround(p);
    final b = track.at(
      map: const Offset(.01, 0),
      ground: project(const Offset(.01, 0)),
      seconds: .02,
      dir: 1,
    );
    final q = b.foot(fore: false, far: false, rest: const Offset(-3, 0));
    expect((b.toGround(q) - anchor).distance, lessThan(1e-9));
  });
  test('speed selects walk, trot and gallop without restarting phase', () {
    final track = AnimalGait(Species.wolf);
    var x = 0.0;
    var time = 0.0;
    var frame = track.at(map: Offset.zero, ground: Offset.zero, seconds: 0);
    for (final (factor, kind) in [
      (1.0, GaitKind.walk),
      (1.5, GaitKind.trot),
      (2.2, GaitKind.gallop),
    ]) {
      for (var i = 0; i < 30; i++) {
        x += Species.wolf.speed * factor / 60;
        time += 1 / 60;
        final before = frame.phase;
        frame = track.at(
          map: Offset(x, 0),
          ground: project(Offset(x, 0)),
          seconds: time,
        );
        expect(frame.phase, greaterThan(before));
        expect(frame.phase - before, lessThan(.15));
      }
      expect(frame.kind, kind);
    }
  });
  test('large time gaps and teleports discard old contacts', () {
    final track = AnimalGait(Species.moose);
    final a = track.at(map: Offset.zero, ground: Offset.zero, seconds: 0);
    a.foot(fore: false, far: false, rest: const Offset(-3, 0));
    final b = track.at(
      map: const Offset(20, 0),
      ground: project(const Offset(20, 0)),
      seconds: 10,
    );
    final foot = b.foot(fore: false, far: false, rest: const Offset(-3, 0));
    expect(foot.distance, lessThan(8));
  });
  test('changing gait never teleports a foot or the torso', () {
    for (final start in [.02, .3, .65, .85]) {
      for (final pace in [1.5, 2.2]) {
        final track = AnimalGait(Species.wolf, start);
        final first = track
            .at(map: Offset.zero, ground: Offset.zero, seconds: 0)
            .scaled(.85, .85);
        final points = <Offset>[];
        for (final fore in [false, true]) {
          for (final far in [false, true]) {
            points.add(
              first.toGround(
                first.foot(
                  fore: fore,
                  far: far,
                  rest: Offset(fore ? 3 : -3, far ? -.55 : 0),
                  lift: .7,
                ),
              ),
            );
          }
        }
        const dt = 1e-7;
        final map = Offset(Species.wolf.speed * pace * dt, 0);
        final next = track
            .at(map: map, ground: project(map), seconds: dt)
            .scaled(.85, .85);
        var k = 0;
        for (final fore in [false, true]) {
          for (final far in [false, true]) {
            final point = next.toGround(
              next.foot(
                fore: fore,
                far: far,
                rest: Offset(fore ? 3 : -3, far ? -.55 : 0),
                lift: .7,
              ),
            );
            expect(
              (point - points[k++]).distance,
              lessThan(1e-4),
              reason: 'phase $start pace $pace fore $fore far $far',
            );
          }
        }
        expect((next.bodyLift - first.bodyLift).abs(), lessThan(1e-4));
      }
    }
  });
}
