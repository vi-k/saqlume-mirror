import 'dart:math' as math;

import '../sim/nature/species.dart';

/// Small, deterministic pose cycles; no simulation state or random source.
abstract final class AnimalMotion {
  static bool hops(Species species) => switch (species) {
    Species.brownHare ||
    Species.mountainHare ||
    Species.tolaiHare ||
    Species.capeHare ||
    Species.rabbit ||
    Species.squirrel => true,
    _ => false,
  };

  /// A flight half-cycle followed by grounded compression before the next hop.
  /// The caller applies age and map model scale, just like the rest of the body.
  static double hopLift(Species species, double stride) => hops(species)
      ? math.max(0, stride) * (species == Species.squirrel ? 1.8 : 2.2)
      : 0;

  /// A held feeding posture with small repeated bites, rather than deep bows.
  static double chew(double seconds) =>
      .975 + .025 * math.cos(seconds * 4 * math.pi);

  /// Enter and leave the bench's feeding posture smoothly over half a second.
  static double feeding(double seconds, double duration) {
    final t = math.min(seconds, duration - seconds).clamp(0.0, .5) * 2;
    return t * t * (3 - 2 * t) * chew(seconds);
  }
}
