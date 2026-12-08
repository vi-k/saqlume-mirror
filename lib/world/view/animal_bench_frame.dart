import 'dart:math' as math;
import 'dart:ui';

import 'animal_motion.dart';
import 'gait_motion.dart';

/// Synchronized debug poses, including poses a species never uses in nature.
enum AnimalBenchPhase {
  walking(8, 'Ходьба'),
  resting(2, 'Покой'),
  grazing(4, 'Кормление');

  const AnimalBenchPhase(this.duration, this.label);

  /// Length of one phase in seconds.
  final double duration;
  final String label;
}

/// One immutable pose shared by every animal, independent of world state.
class AnimalBenchFrame {
  const AnimalBenchFrame._({
    required this.phase,
    required this.position,
    required this.dir,
    required this.stride,
    required this.hopPhase,
    required this.gaitPhase,
    required this.grazing,
    required this.mousing,
  });

  static const double radius = 22;
  static const double cycleDuration = 14;

  /// Samples finite elapsed seconds; negative time is clamped to zero.
  factory AnimalBenchFrame.at(double seconds) {
    assert(seconds.isFinite);
    var t = math.max(0.0, seconds) % cycleDuration;
    var active = AnimalBenchPhase.walking;
    for (final candidate in AnimalBenchPhase.values) {
      if (t < candidate.duration) {
        active = candidate;
        break;
      }
      t -= candidate.duration;
    }
    final walking = active == AnimalBenchPhase.walking;
    var position = const Offset(radius, 0);
    var dir = 0;
    if (walking) {
      final angle = 2 * math.pi * t / 8;
      position = Offset(radius * math.cos(angle), radius / 2 * math.sin(angle));
      // Screen tangent quadrants select the four projected map axes.
      final dx = -math.sin(angle);
      final dy = math.cos(angle);
      dir = dx >= 0 ? (dy >= 0 ? 0 : 3) : (dy >= 0 ? 1 : 2);
    }
    return AnimalBenchFrame._(
      phase: active,
      position: position,
      dir: dir,
      stride: walking ? math.sin(t * 4 * math.pi) : 0,
      gaitPhase: walking ? (t * GaitMotion.frequency) % 1 : null,
      hopPhase: walking ? (t * 2) % 1 : null,
      mousing: active == AnimalBenchPhase.grazing ? t / active.duration : null,
      grazing: active == AnimalBenchPhase.grazing
          ? AnimalMotion.feeding(t, active.duration)
          : 0,
    );
  }

  final AnimalBenchPhase phase;
  final Offset position;
  final int dir;
  final double stride;
  final double? hopPhase;
  final double? gaitPhase;
  final double grazing;
  final double? mousing;
}
