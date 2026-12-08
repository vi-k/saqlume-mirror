import 'dart:math' as math;

import '../sim/nature/creature.dart';
import '../sim/nature/nature.dart';
import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_motion.dart';
import 'gait_motion.dart';
import 'hare_motion.dart';

/// A view-only pose, derived without advancing the animal or its random source.
final class AnimalPose {
  const AnimalPose(
    this.grazing,
    this.stride, {
    this.hopPhase,
    this.gaitPhase,
    this.gait,
    this.mousing,
  });

  static const still = AnimalPose(0, 0);

  /// Resting grazers and hunters with a meal eat; walking legs use simulation
  /// time so a pause freezes them. Fast playback disables gait without changing
  /// the eating pose.
  static AnimalPose of(
    Creature a,
    double fraction, {
    bool animate = true,
    bool swim = false,
    double? time,
    GaitFrame? gait,
  }) {
    if (a.hidden || a.drop || a.fall > 0 || swim) return still;
    final seconds = time ?? fraction * Nature.stepSeconds;
    if (a.rest > 0) {
      final canEat =
          !a.fleeing &&
          a.scared <= 0 &&
          !a.leaving &&
          !a.drinking &&
          a.crossing == null;
      if (a.species == Species.fox &&
          a.feeding <= 0 &&
          canEat &&
          a.mousing != null &&
          a.mousing! < Creature.mousingDuration) {
        final elapsed =
            a.mousing! + (animate ? fraction * Nature.stepSeconds : 0);
        if (!animate) return AnimalPose(elapsed >= 1.44 ? 1 : 0, 0);
        return AnimalPose(
          0,
          0,
          mousing: (elapsed / Creature.mousingDuration).clamp(0.0, 1.0),
        );
      }
      final feeds =
          a.species.browse > 0 ||
          a.species == Species.squirrel ||
          a.species == Species.beaver ||
          a.species == Species.monkey;
      final eating = a.species.hunter || a.species.waterForager
          ? a.feeding > 0 && canEat
          : feeds;
      return eating && !a.drinking
          ? AnimalPose(animate ? AnimalMotion.chew(seconds + a.id * .17) : 1, 0)
          : still;
    }
    final dx = a.x - a.px;
    final dy = a.y - a.py;
    if (!animate || dx * dx + dy * dy < 0.000001) return still;
    return AnimalPose(
      0,
      math.sin(
        gait != null
            ? gait.phase * 2 * math.pi
            : seconds * math.pi * 4 + a.id * 2.4,
      ),
      gait: gait,
      gaitPhase:
          (gait?.phase ??
              (seconds * GaitMotion.frequency + a.id * 2.4 / (2 * math.pi))) %
          1,
      hopPhase:
          (HareMotion.supports(a.species) || a.species == Species.squirrel)
          ? (gait?.phase ?? (seconds * 2 + a.id * 2.4 / (2 * math.pi))) % 1
          : null,
    );
  }

  final double? mousing;
  final GaitFrame? gait;
  final double? hopPhase;
  final double? gaitPhase;
  final double grazing;
  final double stride;
}
