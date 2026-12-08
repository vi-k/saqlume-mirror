import 'dart:math' as math;
import 'dart:ui';

/// One mouse hunt: listen, crouch, pounce, land forefeet first, eat and rise.
/// Timing and amplitudes are artistic; the simulation supplies the occasion.
final class FoxMousing {
  const FoxMousing(
    this.lift,
    this.pitch,
    this.foreLift,
    this.hindLift,
    this.head,
    this.meal,
  );

  static const _keys = [
    (0.0, FoxMousing(0, 0, 0, 0, 0, 0)),
    (.12, FoxMousing(0, 0, 0, 0, -.12, 0)),
    (.24, FoxMousing(0, 0, 0, 0, .10, 0)),
    (.30, FoxMousing(-.65, -.08, 0, 0, -.05, 0)),
    (.38, FoxMousing(2.6, -.28, 4, 3.4, -.15, 0)),
    (.45, FoxMousing(2.8, .18, 3.5, 4, .25, 0)),
    (.53, FoxMousing(.8, .32, 0, 2, .30, .25)),
    (.60, FoxMousing(0, 0, 0, 0, 0, 1)),
    (.88, FoxMousing(0, 0, 0, 0, 0, 1)),
    (1.0, FoxMousing(0, 0, 0, 0, 0, 0)),
  ];

  factory FoxMousing.at(double phase) {
    assert(phase.isFinite);
    final p = phase.clamp(0.0, 1.0);
    for (var i = 1; i < _keys.length; i++) {
      final (end, b) = _keys[i];
      if (p <= end) {
        final (start, a) = _keys[i - 1];
        final t = (p - start) / (end - start);
        final u = t * t * (3 - 2 * t);
        double mix(double x, double y) => x + (y - x) * u;
        return FoxMousing(
          mix(a.lift, b.lift),
          mix(a.pitch, b.pitch),
          mix(a.foreLift, b.foreLift),
          mix(a.hindLift, b.hindLift),
          mix(a.head, b.head),
          mix(a.meal, b.meal),
        );
      }
    }
    return _keys.last.$2;
  }

  final double lift, pitch, foreLift, hindLift, head, meal;

  void apply(Canvas canvas) {
    canvas.translate(0, -lift);
    canvas.rotate(pitch);
  }

  /// A planted foot keeps its ground position while the torso crouches or tips.
  Offset toBody(double x, double y) {
    final ca = math.cos(pitch), sa = math.sin(pitch);
    return Offset(x * ca + (y + lift) * sa, -x * sa + (y + lift) * ca);
  }
}
