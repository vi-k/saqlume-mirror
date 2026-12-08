import 'dart:math' as math;
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gait_profiles.dart';
import 'animal_scale.dart';

export 'animal_gait_profiles.dart' show GaitKind;

/// A renderer-owned movement track. It never changes the simulated animal.
final class AnimalGait {
  AnimalGait(this.species, [this._phase = 0])
    : profile = AnimalGaitProfile.of(species);

  final Species species;
  final AnimalGaitProfile profile;
  double _phase;
  GaitFrame? _last;
  GaitPattern _pattern = GaitPattern.walk;
  double _changedAt = 0, _liftFrom = 0, _flexFrom = 0;
  final _feet = <int, _Contact>{};

  GaitFrame at({
    required Offset map,
    required Offset ground,
    required double seconds,
    int dir = 0,
    double age = 1,
    bool moving = true,
  }) {
    final last = _last;
    if (last != null &&
        last.seconds == seconds &&
        last.map == map &&
        last.ground == ground &&
        last.dir == dir &&
        last.age == age &&
        last.moving == moving) {
      return last;
    }
    final size = animalModelScale(species) * (age < 1 ? .6 : 1);
    final baseCycle = .46 * size;
    var cycle = last?.cycle ?? baseCycle;
    final dt = last == null ? 0.0 : seconds - last.seconds;
    final distance = last == null ? 0.0 : (map - last.map).distance;
    final reset =
        last == null ||
        dt < 0 ||
        dt > .25 ||
        distance > .6 ||
        !moving ||
        !last.moving;
    if (reset) {
      _feet.clear();
      _pattern = profile.choose(0, GaitPattern.walk);
      cycle = baseCycle;
      _changedAt = _phase;
      _liftFrom = 0;
      _flexFrom = 0;
    }
    if (!reset && distance > 1e-9 && dt > 0) {
      final pace = distance / dt / species.speed;
      final targetCycle = baseCycle * (1 + .2 * (pace - 1).clamp(0.0, 1.5));
      final oldCycle = cycle;
      cycle += (targetCycle - cycle) * (1 - math.exp(-dt * 10));
      _phase += distance / ((oldCycle + cycle) / 2);
      final next = profile.choose(pace, _pattern);
      if (next != _pattern) {
        _liftFrom = last.bodyLift;
        _flexFrom = last.bodyStretch - 1;
        _changedAt = _phase;
        _pattern = next;
      }
    }
    final targetLift = switch (_pattern.kind) {
      GaitKind.walk => 0.0,
      // The trunk compresses over the supporting diagonal, then rises as
      // the other diagonal takes over (Hobbs & Clayton, 2019).
      GaitKind.trot || GaitKind.pace =>
        -.25 * size * math.pow(math.sin(_phase * 2 * math.pi), 2),
      GaitKind.gallop ||
      GaitKind.bound => .8 * size * math.pow(math.sin(_phase * math.pi), 2),
    };
    final t = ((_phase - _changedAt) / .25).clamp(0.0, 1.0);
    final blend = t * t * (3 - 2 * t);
    final lift = _liftFrom * (1 - blend) + targetLift * blend;
    // Extension follows hind support; flexion follows fore support. These
    // drawing amplitudes are deliberately smaller than anatomical excursions.
    final amplitude = switch (species) {
      Species.cheetah => .12,
      Species.otter || Species.sable || Species.beaver => .14,
      Species.lynx ||
      Species.tiger ||
      Species.leopard ||
      Species.snowLeopard ||
      Species.lion ||
      Species.wolverine => .08,
      Species.wolf ||
      Species.fox ||
      Species.corsac ||
      Species.fennec ||
      Species.jackal => .05,
      _ => 0.0,
    };
    final flex = _pattern == GaitPattern.rotary || _pattern == GaitPattern.bound
        ? amplitude * math.cos((_phase - .43) * 2 * math.pi)
        : 0.0;
    final stretch = 1 + _flexFrom * (1 - blend) + flex * blend;

    return _last = GaitFrame._(
      this,
      map,
      ground,
      seconds,
      dir,
      age,
      moving,
      _phase,
      _pattern,
      cycle,
      size,
      lift,
      stretch,
      const Offset(1, 1),
    );
  }
}

/// One frame, shared by the animal and its outline. Feet are sampled once per
/// frame and retain their world contact throughout stance, including turns.
final class GaitFrame {
  GaitFrame._(
    this._track,
    this.map,
    this.ground,
    this.seconds,
    this.dir,
    this.age,
    this.moving,
    this.phase,
    this.pattern,
    this.cycle,
    this.size,
    this.bodyLift,
    this.bodyStretch,
    this._scale, [
    this._offset = Offset.zero,
    Map<int, ({Offset point, bool planted})>? samples,
  ]) : _samples = samples ?? {};

  final AnimalGait _track;
  final Offset map, ground;
  final double seconds, age, phase, cycle, size;
  final double bodyLift;
  final double bodyStretch;

  /// Bend the torso upward while the spine gathers; local drawing units.
  double get spineArch => (1 - bodyStretch) * 6;

  /// Match the canvas deformation in the inverse foot projection.
  GaitFrame stretchBody(Canvas canvas) {
    canvas.scale(bodyStretch, 1);
    return scaled(bodyStretch, 1);
  }

  final int dir;
  final bool moving;
  final GaitPattern pattern;
  GaitKind get kind => pattern.kind;
  final Offset _scale, _offset;
  final Map<int, ({Offset point, bool planted})> _samples;

  /// Sampled ground contacts, also used by the moving inspection bench.
  Iterable<({bool fore, bool far, Offset point, bool planted})> get contacts =>
      List.unmodifiable(
        _samples.entries.map(
          (e) => (
            fore: e.key >= 2,
            far: e.key.isOdd,
            point: e.value.point,
            planted: e.value.planted,
          ),
        ),
      );

  GaitFrame scaled(double x, double y) => GaitFrame._(
    _track,
    map,
    ground,
    seconds,
    dir,
    age,
    moving,
    phase,
    pattern,
    cycle,
    size,
    bodyLift,
    bodyStretch,
    Offset(_scale.dx * x, _scale.dy * y),
    _offset,
    _samples,
  );

  GaitFrame translated(double x, double y) => GaitFrame._(
    _track,
    map,
    ground,
    seconds,
    dir,
    age,
    moving,
    phase,
    pattern,
    cycle,
    size,
    bodyLift,
    bodyStretch,
    _scale,
    _offset + _project(Offset(x, y), _scale),
    _samples,
  );

  Offset get _forward => switch (dir & 3) {
    0 => const Offset(12, 6),
    1 => const Offset(-12, 6),
    2 => const Offset(-12, -6),
    _ => const Offset(12, -6),
  };

  Offset _project(Offset p, Offset scale) => Offset(
    (dir == 1 || dir == 2 ? -1 : 1) * p.dx * scale.dx,
    (dir < 2 ? .23 : -.23) * p.dx * scale.dx + p.dy * scale.dy,
  );

  Offset toGround(Offset local, {Offset? scale}) =>
      ground + _offset - Offset(0, bodyLift) + _project(local, scale ?? _scale);

  Offset _local(Offset point, Offset scale) {
    final p = point - ground - _offset + Offset(0, bodyLift);
    final x = p.dx / ((dir == 1 || dir == 2 ? -1 : 1) * scale.dx);
    return Offset(x, (p.dy - (dir < 2 ? .23 : -.23) * x * scale.dx) / scale.dy);
  }

  /// The sole in the model's coordinates. [rest] is its neutral position;
  /// [lift] is local clearance during recovery, before the model's scale.
  Offset foot({
    required bool fore,
    required bool far,
    required Offset rest,
    double lift = 1,
    Offset? scale,
  }) {
    final space = scale ?? _scale;
    final key = (fore ? 2 : 0) + (far ? 1 : 0);
    final state = _track._feet.putIfAbsent(key, _Contact.new);
    final kept = _samples[key];
    if (kept != null) return _local(kept.point, space);
    final base = ground + _offset + _project(rest, space);
    Offset landing(double when, GaitPattern gait) =>
        base + _forward * (cycle * (when - phase + gait.support(fore) / 2));
    if (state.point == null) {
      final p = (phase - pattern.delay(_track.species, fore, far)) % 1;
      final start = phase - p;
      final duration = pattern.support(fore);
      state
        ..pattern = pattern
        ..stance = p < duration
        ..liftAt = start + duration
        ..swingAt = start + duration
        ..landAt = start + 1
        ..target = landing(start + 1, pattern)
        ..from = base - _forward * (cycle * (p - duration / 2))
        ..point = base + _forward * (cycle * (duration / 2 - p));
    }
    // Finish the current support or recovery before adopting another gait.
    // A new recovery lands on that gait's next scheduled contact, so the
    // legs converge to its sequence without moving a planted foot.
    for (var event = 0; event < 4; event++) {
      if (state.stance && phase >= state.liftAt) {
        if (_track.species == Species.giraffe) {
          // During a gait change, old and new contact schedules can briefly
          // leave a gap. Keep the last support until another foot lands.
          final others = _track._feet.values.where((f) => !identical(f, state));
          final supported = others.any(
            (f) => f.stance ? phase < f.liftAt : phase >= f.landAt,
          );
          if (!supported) {
            final landings = others
                .where((f) => !f.stance && f.landAt > phase)
                .map((f) => f.landAt);
            if (landings.isNotEmpty) {
              state.liftAt = landings.reduce(math.min);
              break;
            }
          }
        }
        final delay = pattern.delay(_track.species, fore, far);
        var land = (state.liftAt - delay).floor() + 1 + delay;
        if (land - state.liftAt < .12) land += 1;
        state
          ..stance = false
          ..pattern = pattern
          ..from = state.point
          ..swingAt = state.liftAt
          ..landAt = land
          ..target = landing(land, pattern);
      } else if (!state.stance && phase >= state.landAt) {
        state
          ..stance = true
          ..point = state.target
          ..liftAt = state.landAt + state.pattern.support(fore);
      } else {
        break;
      }
    }
    if (!state.stance) {
      final t = ((phase - state.swingAt) / (state.landAt - state.swingAt))
          .clamp(0.0, 1.0);
      final smooth = t * t * (3 - 2 * t);
      final turn = ((phase - (state.lastPhase ?? phase)) * 8).clamp(0.0, 1.0);
      state.target = Offset.lerp(
        state.target,
        landing(state.landAt, state.pattern),
        turn,
      );
      state.point =
          Offset.lerp(state.from!, state.target!, smooth)! -
          Offset(0, math.pow(math.sin(math.pi * t), 2) * lift * space.dy);
    }
    state.lastPhase = phase;
    _samples[key] = (point: state.point!, planted: state.stance);
    return _local(state.point!, space);
  }
}

final class _Contact {
  Offset? point, from, target;
  double liftAt = 0, swingAt = 0, landAt = 0;
  double? lastPhase;
  GaitPattern pattern = GaitPattern.walk;
  bool stance = false;
}
