import 'hare_motion.dart';

/// Short bounds with fore support followed by the hindquarters gathering in.
final class SquirrelMotion {
  const SquirrelMotion(this.body, this.tailAngle);

  static const _keys = [
    (0.0, SquirrelMotion(HareMotion(0, .90, -.04, .65, .15, .8, 1.1, 0), .08)),
    (
      .18,
      SquirrelMotion(HareMotion(.35, 1.10, -.08, .1, .8, 1.0, -1.5, 0), -.06),
    ),
    (
      .36,
      SquirrelMotion(HareMotion(.85, 1.16, .05, 0, 1.2, .55, -1.1, .9), -.14),
    ),
    (
      .52,
      SquirrelMotion(HareMotion(.3, 1.02, .10, .25, 1.0, 0, .1, 1.3), -.02),
    ),
    (.70, SquirrelMotion(HareMotion(.05, .88, .03, .85, -.6, 0, 1.9, .7), .12)),
    (.86, SquirrelMotion(HareMotion(0, .87, -.05, .7, -.65, .7, 1.3, 0), .16)),
    (1.0, SquirrelMotion(HareMotion(0, .90, -.04, .65, .15, .8, 1.1, 0), .08)),
  ];

  /// The tail lags the body; both curves wrap smoothly at the end of a bound.
  factory SquirrelMotion.at(double phase) {
    assert(phase.isFinite);
    final p = phase % 1;
    for (var i = 1; i < _keys.length; i++) {
      final (end, b) = _keys[i];
      if (p <= end) {
        final (start, a) = _keys[i - 1];
        final t = (p - start) / (end - start);
        final u = t * t * (3 - 2 * t);
        double mix(double x, double y) => x + (y - x) * u;
        return SquirrelMotion(
          HareMotion(
            mix(a.body.lift, b.body.lift),
            mix(a.body.stretch, b.body.stretch),
            mix(a.body.pitch, b.body.pitch),
            mix(a.body.arch, b.body.arch),
            mix(a.body.foreReach, b.body.foreReach),
            mix(a.body.foreLift, b.body.foreLift),
            mix(a.body.hindReach, b.body.hindReach),
            mix(a.body.hindLift, b.body.hindLift),
          ),
          mix(a.tailAngle, b.tailAngle),
        );
      }
    }
    return _keys.first.$2;
  }

  final HareMotion body;

  /// Radians about the hip attachment, relative to a backward-pointing tail.
  final double tailAngle;
}
