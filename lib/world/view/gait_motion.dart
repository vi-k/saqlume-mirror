import 'dart:math' as math;
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';

/// One foot relative to its hip: forward reach and clearance above the ground.
final class GaitFoot {
  const GaitFoot(
    this.swing,
    this.lift, {
    this.frame,
    this.fore = false,
    this.far = false,
  });
  final GaitFrame? frame;
  final bool fore, far;

  /// Convert a normalized legacy step to a planted foot in this model's space.
  GaitFoot at(Offset rest, {required double reach, required double clearance}) {
    final gait = frame;
    if (gait == null) return this;
    final p = gait.foot(fore: fore, far: far, rest: rest, lift: clearance);
    return GaitFoot((p.dx - rest.dx) / reach, (rest.dy - p.dy) / clearance);
  }

  final double swing;
  final double lift;
}

/// A view-only walking cycle with a grounded stance and a lifted recovery.
abstract final class GaitMotion {
  static const frequency = 1.25;

  static GaitFoot foot(
    Species species,
    double phase, {
    required bool fore,
    required bool far,
    GaitFrame? frame,
  }) {
    assert(phase.isFinite);
    // Lateral sequence by default; primates place the opposite forefoot next.
    // Camels, giraffes and hyenas bring same-side contacts closer.
    final foreDelay = switch (species) {
      Species.monkey => .75,
      Species.camel || Species.giraffe || Species.hyena => .12,
      _ => .25,
    };
    final p = (phase - (far ? .5 : 0) - (fore ? foreDelay : 0)) % 1;
    const stance = .75;
    if (p <= stance) {
      return GaitFoot(
        1 - 2 * p / stance,
        0,
        frame: frame,
        fore: fore,
        far: far,
      );
    }
    final t = (p - stance) / (1 - stance);
    final smooth = t * t * (3 - 2 * t);
    final rise = math.sin(math.pi * t);
    return GaitFoot(
      -1 + 2 * smooth,
      rise * rise,
      frame: frame,
      fore: fore,
      far: far,
    );
  }
}
