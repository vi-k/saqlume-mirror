import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/land_generator.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';
import 'package:saqlume/world/view/mountain_surface.dart';

WorldLand _land(
  int size,
  List<int> height, {
  List<bool>? inside,
  List<Water>? water,
}) => WorldLand(
  size: size,
  inside: inside ?? List.filled(size * size, true),
  height: height,
  ground: List.filled(size * size, Ground.rock),
  water: water ?? List.filled(size * size, Water.none),
  snow: List.filled(size * size, false),
  timber: List.filled(size * size, 0),
  fruit: List.filled(size * size, 0),
  grassMax: List.filled(size * size, 0),
  tree: List.filled(size * size, null),
  deposit: List.filled(size * size, null),
  riseOrder: const [],
  waterOrder: const [],
  greenStart: List.filled(size * size, 0),
);

List<double> _corners(MountainPatch p) => [p.north, p.east, p.south, p.west];

void main() {
  test('rise envelope starts at zero and keeps shared edges continuous', () {
    final land = _land(2, [4, 5, 6, 3]);
    for (final progress in [0.0, 1e-9, 0.25]) {
      final heights = Float64List.fromList([4 * progress, 5, 6, 3]);
      final rise = Float64List.fromList([progress, 1, 1, 0]);
      final surface = MountainSurface(land, heights, rise: rise);
      final p = surface[0]!;
      expect(p.north, closeTo(4 * progress * progress, 1e-15));
      expect(p.east, closeTo((4 * progress + 5) / 2 * progress, 1e-15));
      expect(p.west, closeTo((4 * progress + 6) / 2 * progress, 1e-15));
      // Ordinary ground does not contribute to the rise minimum.
      expect(p.south, 3 * progress);
      expect((p.east, p.south), (surface[1]!.north, surface[1]!.west));
      expect((p.west, p.south), (surface[2]!.north, surface[2]!.east));
      final values = [..._corners(p), p.center, p.highest];
      expect(values, everyElement(inInclusiveRange(0, 6 * progress)));
      if (progress == 0) expect(values, everyElement(0));
      expect(rise, [progress, 1, 1, 0]);
      expect(heights, [4 * progress, 5, 6, 3]);
    }
  });

  test('completed rise matches default exactly and progress is clamped', () {
    final land = _land(2, [4, 5, 6, 3]);
    final heights = Float64List.fromList([4, 5, 6, 3]);
    final original = MountainSurface(land, heights);
    for (final progress in [1.0, 2.0]) {
      final surface = MountainSurface(
        land,
        heights,
        rise: Float64List.fromList([progress, progress, progress, 0]),
      );
      for (var i = 0; i < 3; i++) {
        final p = surface[i]!, before = original[i]!;
        expect(
          [..._corners(p), p.center, p.highest],
          [..._corners(before), before.center, before.highest],
        );
      }
      expect(surface[3], isNull);
    }
    final belowZero = MountainSurface(
      land,
      Float64List.fromList([0, 5, 6, 3]),
      rise: Float64List.fromList([-1, 1, 1, 1]),
    )[0]!;
    expect([
      ..._corners(belowZero),
      belowZero.center,
      belowZero.highest,
    ], everyElement(0));
  });

  test('varying mountains share both endpoints of each edge', () {
    final land = _land(3, List.filled(9, 4));
    final heights = Float64List.fromList([4, 5, 6, 7, 4, 5, 6, 7, 4]);
    final surface = MountainSurface(land, heights);
    expect(surface[4]!.north, 5);
    expect(surface[4]!.east, 5);
    expect(surface[4]!.south, 5);
    expect(surface[4]!.west, 6);
    expect(surface[4]!.center, closeTo(4.8125, 1e-12));
    expect(surface[4]!.highest, 6);
    for (var y = 0; y < 3; y++) {
      for (var x = 0; x < 3; x++) {
        final p = surface[y * 3 + x]!;
        if (x < 2) {
          final next = surface[y * 3 + x + 1]!;
          expect((p.east, p.south), (next.north, next.west));
        }
        if (y < 2) {
          final next = surface[(y + 1) * 3 + x]!;
          expect((p.west, p.south), (next.north, next.east));
        }
      }
    }
  });

  test('partially risen mountains share edges beside a raised plateau', () {
    final land = _land(2, [4, 5, 6, 3]);
    final heights = Float64List.fromList([0, 1.25, 0, 2.5]);
    final surface = MountainSurface(land, heights);
    final back = surface[0]!;
    final right = surface[1]!;
    final left = surface[2]!;

    // Unrisen mountains still have patches and share both edge endpoints.
    expect((back.east, back.south), (right.north, right.west));
    expect((back.west, back.south), (left.north, left.east));
    expect(back.east, 0.625);
    expect(back.west, 0);
    // The plateau lifts the common corner even above the current mountains.
    expect(back.south, 2.5);
    expect(surface[3], isNull);
    expect(back.center, closeTo(0.5078125, 1e-12));
    for (final patch in [back, right, left]) {
      expect(
        [..._corners(patch), patch.center, patch.highest],
        everyElement(isA<double>().having((h) => h.isFinite, 'finite', isTrue)),
      );
    }
  });

  test('boundary uses highest current nonmountain, including water', () {
    final land = _land(
      2,
      [7, 3, 2, 7],
      water: [Water.none, Water.none, Water.none, Water.lake],
    );
    final surface = MountainSurface(
      land,
      Float64List.fromList([6, 1.5, 2.5, 3.5]),
    );
    expect(surface[0]!.south, 3.5);
    expect(surface[0]!.east, 1.5);
    expect(surface[0]!.west, 2.5);
    expect(surface[1], isNull);
    expect(surface[2], isNull);
    expect(surface[3], isNull);
  });

  test('singleton has a gentle summit above the surrounding plateau', () {
    final land = _land(3, [2, 2, 2, 2, 4, 2, 2, 2, 2]);
    final p = MountainSurface(
      land,
      Float64List.fromList([2, 2, 2, 2, 4, 2, 2, 2, 2]),
    )[4]!;
    expect(_corners(p), everyElement(2));
    expect(p.center, closeTo(2.7, 1e-12));
    expect(p.highest, p.center);
  });

  test('inside mask and array edges ignore outside heights', () {
    final land = _land(2, [4, 0, 0, 0], inside: [true, false, false, false]);
    final surface = MountainSurface(
      land,
      Float64List.fromList([3.2, 99, -99, 99]),
    );
    expect(_corners(surface[0]!), everyElement(3.2));
    expect(surface[0]!.center, closeTo(3.2, 1e-12));
    expect(surface[1], isNull);
    final single = MountainSurface(_land(1, [4]), Float64List.fromList([4]));
    expect(_corners(single[0]!), everyElement(4));
  });

  test('every water kind is excluded even above mountain height', () {
    for (final water in Water.values.where((w) => w != Water.none)) {
      expect(
        MountainSurface(
          _land(1, [7], water: [water]),
          Float64List.fromList([7]),
        )[0],
        isNull,
      );
    }
  });

  test('construction preserves inputs and lookups reuse the snapshot', () {
    final land = _land(2, [4, 5, 6, 7]);
    final heights = Float64List.fromList([1, 2, 3, 4]);
    final before = jsonEncode(land.toJson());
    final surface = MountainSurface(land, heights);
    final patch = surface[0]!;
    expect(heights, [1, 2, 3, 4]);
    expect(jsonEncode(land.toJson()), before);
    heights[0] = 100;
    expect(surface[0], same(patch));
    expect(patch.north, 1);
  });

  for (final preset in Preset.values) {
    test('${preset.name}: patches are finite and boundaries never sink', () {
      final land = generateLand(
        StartConditions.of(preset),
        WorldRandom(3),
        size: WorldLand.baseSize,
      );
      final heights = Float64List.fromList([
        for (final h in land.height) h.toDouble(),
      ]);
      final surface = MountainSurface(land, heights);
      final n = land.size;
      for (var i = 0; i < heights.length; i++) {
        final mountain =
            land.inside[i] &&
            land.water[i] == Water.none &&
            land.height[i] >= WorldLand.mountainFrom;
        final p = surface[i];
        expect(p != null, mountain, reason: 'cell $i');
        if (p == null) continue;
        final values = [..._corners(p), p.center];
        expect(values.every((h) => h.isFinite), isTrue);
        expect(p.highest, values.reduce((a, b) => a > b ? a : b));
        final x = i % n, y = i ~/ n;
        final vertices = [
          (x, y, p.north),
          (x + 1, y, p.east),
          (x + 1, y + 1, p.south),
          (x, y + 1, p.west),
        ];
        for (final (vx, vy, height) in vertices) {
          for (var cy = vy - 1; cy <= vy; cy++) {
            for (var cx = vx - 1; cx <= vx; cx++) {
              if (cx < 0 || cy < 0 || cx >= n || cy >= n) continue;
              final j = cy * n + cx;
              if (land.inside[j] &&
                  (land.water[j] != Water.none ||
                      land.height[j] < WorldLand.mountainFrom)) {
                expect(
                  height,
                  greaterThanOrEqualTo(heights[j]),
                  reason: 'cell $i, neighbor $j',
                );
              }
            }
          }
        }
      }
    });
  }
}
