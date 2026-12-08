import 'dart:math' as math;
import 'dart:ui';

import 'person_motion.dart';

/// A foot's contact with the map, before the figure is scaled by the camera.
final class PersonFoot {
  const PersonFoot(
    this.point,
    this.lift,
    this.planted, {
    this.pitch = 0,
    this.dir = 0,
  });
  final Offset point;
  final double lift, pitch;
  final int dir;
  final bool planted;
}

/// An immutable pose: recording a picture twice must not advance its steps.
final class PersonFrame {
  const PersonFrame({
    required this.ground,
    required this.feet,
    required this.phase,
    required this.bodyLift,
    required this.armSwing,
    required this.running,
    required this.runAmount,
    required this.activity,
    this.motion,
  });
  final Offset ground;
  final List<PersonFoot> feet;
  final double phase, bodyLift, armSwing, runAmount, activity;
  final bool running;
  final PersonMotionFrame? motion;
}

/// Distance-driven biped locomotion owned by the picture, never the simulation.
/// Supporting feet retain their absolute projected ground coordinates. Only
/// the airborne foot can change its landing place when the path turns.
final class PersonGait {
  PersonGait([this._phase = 0]);
  PersonGait.captured([this._phase = 0]) : _motion = PersonMotion(_phase);

  /// The captured walk and run with the World's immediate direction changes.
  PersonGait.world([this._phase = 0])
    : _motion = PersonMotion(_phase, instantTurns: true);
  PersonMotion? _motion;
  double _phase;
  final _feet = <_Foot>[];
  PersonFrame? _last;
  Offset? _map;
  double _seconds = 0;
  double? _headingTarget, _left;

  /// Current body direction, for steering an inspection turn from its pose.
  double get heading => _last?.motion?.heading ?? _dir * math.pi / 2;
  int _dir = 0;
  bool _child = false, _moving = true;

  /// Projection of a unit map step in each of the four map directions.
  static Offset forward(int dir) => const [
    Offset(12, 6),
    Offset(-12, 6),
    Offset(-12, -6),
    Offset(12, -6),
  ][dir & 3];

  /// Separation across the person's hips, in projected map coordinates.
  static Offset across(int dir) => forward((dir + 1) & 3) * .065;

  PersonFrame at({
    required Offset map,
    required Offset ground,
    required double seconds,
    int dir = 0,
    bool child = false,
    bool moving = true,
    bool running = false,
    double? heading,
    double? left,
  }) {
    final last = _last;
    if (last != null &&
        seconds == _seconds &&
        map == _map &&
        ground == last.ground &&
        dir == _dir &&
        child == _child &&
        moving == _moving &&
        running == last.running &&
        heading == _headingTarget &&
        left == _left) {
      return last;
    }
    _headingTarget = heading;
    _left = left;
    final dt = seconds - _seconds;
    final distance = _map == null ? 0.0 : (map - _map!).distance;
    final reset =
        last == null || dt < 0 || dt > .5 || distance > .7 || child != _child;
    if (_motion case final motion?) {
      final pose = motion.at(
        map: map,
        seconds: seconds,
        dt: dt,
        distance: reset ? 0 : distance,
        dir: dir,
        moving: moving,
        running: running,
        child: child,
        reset: reset,
        left: left,
        // A creep, as the World sets a person down on their goal, gives no
        // way to face: the person keeps facing as the World has them.
        heading:
            heading ??
            (moving && !reset && distance > dt * .1
                ? math.atan2(map.dy - _map!.dy, map.dx - _map!.dx)
                : null),
      );
      final size = child ? .65 : 1.0;
      _phase += reset ? 0 : distance / ((running ? .78 : .54) * size);
      _map = map;
      _seconds = seconds;
      _dir = dir;
      _child = child;
      _moving = moving;
      return _last = PersonFrame(
        ground: ground,
        feet: [
          for (var i = 0; i < 2; i++)
            PersonFoot(
              ground +
                  pose.feet[i].project(0) * size +
                  Offset(0, pose.feet[i].z * size),
              pose.feet[i].z * size,
              pose.contacts[i],
              dir: dir,
            ),
        ],
        phase: _phase,
        bodyLift: 0,
        armSwing: 0,
        running: running,
        runAmount: running ? 1 : 0,
        activity: moving ? 1 : 0,
        motion: pose,
      );
    }
    final size = child ? .65 : 1.0;
    final cycle = (running ? .78 : .54) * size;
    final support = running ? .38 : .62;
    final way = forward(dir);
    final side = across(dir) * size;
    if (reset) _feet.clear();
    if (!reset && moving && distance > 1e-9 && dt > 0) {
      _phase += distance / cycle;
    }

    for (var i = 0; i < 2; i++) {
      final base = ground + side * (i == 0 ? -1 : 1);
      final delay = i * .5;
      Offset landing(double phase) =>
          base + way * (cycle * (phase - _phase + support / 2));
      if (_feet.length <= i) {
        final start = (_phase - delay).floorToDouble() + delay;
        final local = _phase - start;
        final planted = !moving || local < support;
        final point = !moving
            ? base
            : base + way * (cycle * (support / 2 - local));
        _feet.add(
          _Foot(
            point,
            planted,
            start + support,
            start + 1,
            landing(start + 1),
            support,
            (running ? 2.7 : 1.05) * size,
            dir,
          ),
        );
      }
      final foot = _feet[i];
      if (!moving) {
        foot.pitch *= math.exp(-math.max(0.0, dt) * 20);
        // Complete a recovery, keeping the other foot at its original contact.
        if (!foot.planted) {
          foot.stopFrom ??= foot.point;
          foot.stopLift ??= foot.lift;
          foot.stopTime += math.max(0.0, dt);
          final t = (foot.stopTime / .18).clamp(0.0, 1.0);
          foot.point = Offset.lerp(foot.stopFrom, base, _smooth(t))!;
          foot.lift = foot.stopLift! * (1 - _smooth(t));
          if (t == 1) foot.planted = true;
        }
        continue;
      }
      if (!_moving && !reset) {
        // Resume from the actual resting contacts, not from a neutral stencil.
        if (foot.planted) {
          final local = (_phase - delay) % 1;
          foot.liftAt = _phase + (local < support ? support - local : .02);
          foot.landAt = foot.liftAt + 1 - support;
        } else {
          foot.from = foot.point;
          foot.startLift = foot.lift;
          foot.swingAt = _phase;
          foot.landAt = math.max(foot.landAt, _phase + .08);
          foot.target = landing(foot.landAt);
        }
      }
      foot.stopFrom = null;
      foot.stopLift = null;
      foot.stopTime = 0;
      for (var event = 0; event < 4; event++) {
        if (foot.planted && _phase >= foot.liftAt) {
          foot.planted = false;
          foot.from = foot.point;
          foot.swingAt = foot.liftAt;
          foot.landAt = foot.swingAt + 1 - support;
          foot.nextSupport = support;
          foot.startLift = 0;
          foot.peakLift = (running ? 2.7 : 1.05) * size;
          foot.target = landing(foot.landAt);
        } else if (!foot.planted && _phase >= foot.landAt) {
          foot.point = foot.target;
          foot.dir = dir;
          foot.planted = true;
          foot.lift = 0;
          foot.liftAt = foot.landAt + foot.nextSupport;
        } else {
          break;
        }
      }
      if (!foot.planted) {
        foot.dir = dir;
        final t = ((_phase - foot.swingAt) / (foot.landAt - foot.swingAt))
            .clamp(0.0, 1.0);
        // Follow a turn only in the air. At contact the target becomes fixed.
        if (distance > 1e-9) {
          foot.target = Offset.lerp(
            foot.target,
            landing(foot.landAt),
            (math.max(0.0, dt) * 16).clamp(0.0, 1.0),
          )!;
        }
        foot.point = Offset.lerp(foot.from, foot.target, _smooth(t))!;
        foot.lift =
            foot.startLift * (1 - _smooth(t)) +
            math.sin(math.pi * (2 * t - t * t)) * foot.peakLift;
      }
      final local = (_phase - delay) % 1;
      final pitch = local < .08
          ? .3 * (1 - _smooth(local / .08))
          : local < support * .65
          ? 0.0
          : local < support
          ? -.65 * _smooth((local - support * .65) / (support * .35))
          : _swingPitch((local - support) / (1 - support));
      foot.pitch = reset
          ? pitch
          : foot.pitch +
                (pitch - foot.pitch) * (1 - math.exp(-math.max(0.0, dt) * 30));
    }
    final settle = math.exp(-math.max(0.0, dt) * 20);
    final targetRun = running ? 1.0 : 0.0;
    final runAmount = reset
        ? targetRun
        : last.runAmount +
              (targetRun - last.runAmount) *
                  (1 - math.exp(-math.max(0.0, dt) * 12));
    // The runner compresses halfway through support (.19), then rises
    // through toe-off into flight (.38–.50). Walking vaults over support.
    final lift = moving
        ? ((1 - runAmount) * .15 * math.cos((_phase - .31) * math.pi * 4) -
                  runAmount * .45 * math.cos((_phase - .19) * math.pi * 4)) *
              size
        : (last?.bodyLift ?? 0) * settle;
    final activity = moving ? 1.0 : (last?.activity ?? 0) * settle;
    final arms = moving
        ? math.cos((_phase - .03) * math.pi * 2)
        : (last?.armSwing ?? 0) * settle;
    _map = map;
    _seconds = seconds;
    _dir = dir;
    _child = child;
    _moving = moving;
    return _last = PersonFrame(
      ground: ground,
      feet: List.unmodifiable([
        for (final f in _feet)
          PersonFoot(f.point, f.lift, f.planted, pitch: f.pitch, dir: f.dir),
      ]),
      phase: _phase,
      bodyLift: lift,
      armSwing: arms,
      running: running,
      runAmount: runAmount,
      activity: activity,
    );
  }

  static double _swingPitch(double t) => t < .3
      ? -.65 * (1 - _smooth(t / .3))
      : t < .75
      ? 0
      : .3 * _smooth((t - .75) / .25);

  static double _smooth(double t) => t * t * (3 - 2 * t);
}

final class _Foot {
  _Foot(
    this.point,
    this.planted,
    this.liftAt,
    this.landAt,
    this.target,
    this.nextSupport,
    this.peakLift,
    this.dir,
  ) : from = point,
      swingAt = liftAt;
  Offset point, from, target;
  bool planted;
  int dir;
  double liftAt, landAt, swingAt, nextSupport;
  double lift = 0, stopTime = 0, startLift = 0, peakLift, pitch = 0;
  Offset? stopFrom;
  double? stopLift;
}
