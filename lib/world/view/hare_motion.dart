import 'dart:math' as math;
import 'dart:ui';

import '../sim/nature/species.dart';

/// A low half-bound: hind push, flight, fore support, then hind recovery.
final class HareMotion {
  const HareMotion(
    this.lift,
    this.stretch,
    this.pitch,
    this.arch,
    this.foreReach,
    this.foreLift,
    this.hindReach,
    this.hindLift,
  );

  static bool supports(Species s) => switch (s) {
    Species.brownHare ||
    Species.mountainHare ||
    Species.tolaiHare ||
    Species.capeHare ||
    Species.rabbit => true,
    _ => false,
  };

  static const _keys = [
    (0.0, HareMotion(0, .86, -.05, .8, .2, 1, 1.5, 0)),
    (.18, HareMotion(.6, 1.08, -.10, .15, 1.0, 1.3, -2, 0)),
    (.36, HareMotion(1.2, 1.18, .08, 0, 1.6, .7, -1.6, 1.2)),
    (.52, HareMotion(.5, 1.0, .12, .3, 1.4, 0, 0, 1.8)),
    (.70, HareMotion(.1, .85, .04, 1, -.8, 0, 2.6, 1)),
    (.86, HareMotion(0, .83, -.06, .8, -.9, .9, 1.8, 0)),
    (1.0, HareMotion(0, .86, -.05, .8, .2, 1, 1.5, 0)),
  ];

  /// Normalized full phase preserves the difference between ascent and descent.
  factory HareMotion.at(double phase) {
    assert(phase.isFinite);
    final p = phase % 1;
    for (var i = 1; i < _keys.length; i++) {
      final (end, b) = _keys[i];
      if (p <= end) {
        final (start, a) = _keys[i - 1];
        final t = (p - start) / (end - start);
        final u = t * t * (3 - 2 * t);
        double mix(double x, double y) => x + (y - x) * u;
        return HareMotion(
          mix(a.lift, b.lift),
          mix(a.stretch, b.stretch),
          mix(a.pitch, b.pitch),
          mix(a.arch, b.arch),
          mix(a.foreReach, b.foreReach),
          mix(a.foreLift, b.foreLift),
          mix(a.hindReach, b.hindReach),
          mix(a.hindLift, b.hindLift),
        );
      }
    }
    return _keys.first.$2;
  }

  final double lift, stretch, pitch, arch;
  final double foreReach, foreLift, hindReach, hindLift;

  /// Apply in the model's local ground plane, before painting torso and head.
  void apply(Canvas c) {
    c.translate(0, -lift);
    c.rotate(pitch);
    c.scale(stretch, 1);
  }

  /// Place a foot in ground coordinates while its hip follows the torso.
  Offset toBody(double x, double y) {
    final ca = math.cos(pitch), sa = math.sin(pitch);
    return Offset(
      (x * ca + (y + lift) * sa) / stretch,
      -x * sa + (y + lift) * ca,
    );
  }
}
