import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/world_random.dart';

void main() {
  test('the same seed gives the same numbers', () {
    final a = WorldRandom(42), b = WorldRandom(42);
    expect(
      [for (var i = 0; i < 5; i++) a.next()],
      [for (var i = 0; i < 5; i++) b.next()],
    );
  });
  test('a random picked up from its state goes on alike', () {
    final a = WorldRandom(7)
      ..next()
      ..next();
    final b = WorldRandom.fromState(a.state);
    expect(b.nextInt(1000), a.nextInt(1000));
  });
  test('the sequence is mulberry32 as it is written in JavaScript', () {
    // The first four outputs of the reference
    // `t = a += 0x6D2B79F5; t = Math.imul(t ^ t >>> 15, t | 1); …`,
    // times 2^32: a world from a seed must grow alike forever.
    for (final (seed, want) in const [
      (0, [1144304738, 1416247, 958946056, 627933444]),
      (42, [2581720956, 1925393290, 3661312704, 2876485805]),
      (0xFFFFFFFF, [3850105811, 813802916, 3073704848, 4054706436]),
    ]) {
      final r = WorldRandom(seed);
      expect(
        [for (var i = 0; i < 4; i++) (r.next() * 4294967296).round()],
        want,
        reason: 'seed $seed',
      );
    }
  });
  test('numbers stay in [0, 1)', () {
    final r = WorldRandom(1);
    for (var i = 0; i < 100000; i++) {
      expect(r.next(), allOf(greaterThanOrEqualTo(0), lessThan(1)));
    }
  });
}
