import 'dart:math' as math;
import 'dart:ui';

import 'person_motion_data.dart';
import 'person_rig.dart';
import 'person_turn_data.dart';

enum PersonMotionState { idle, start, walk, run, stop, turn }

/// Captured joints in the map's horizontal axes, relative to the person's root.
final class PersonMotionFrame {
  const PersonMotionFrame(
    this.joints,
    this.heading,
    this.contacts,
    this.feet,
    this.state,
  );
  final List<PersonJoint> joints;
  final double heading;
  final List<bool> contacts;
  final List<PersonJoint> feet;
  final PersonMotionState state;
}

/// Plays ACCAD recordings without changing the simulation or its random stream.
final class PersonMotion {
  PersonMotion(this.seed, {this.instantTurns = false});

  /// Match the simulation direction in the same frame, preserving the stride.
  final bool instantTurns;
  static const attribution = '''Open Motion Project
ACCAD / The Ohio State University
https://accad.osu.edu/research/motion-lab/mocap-system-and-data

Motion recordings used: Male2_A1_Stand, Male2_B1_StandToWalk,
Male2_B2_WalkToStand, Male2_B3_Walk, Male2_C2_RunToStand, Male2_C3_Run,
Male2_B9_WalkTurnLeft90, Male2_B12_WalkTurnRight90,
Male2_B15_WalkTurnAround, Male2_E2_TurnAroundLeft.
Licensed under Creative Commons Attribution 3.0 Unported (CC BY 3.0):
https://creativecommons.org/licenses/by/3.0/

Adapted for Saqlume: joint coordinate conversion, scaling, resampling,
interval selection, loop seam correction, mirroring, turn retiming,
blending and foot contact correction.
The source institution does not endorse these adaptations.''';
  // Stylized school-age proportions, not a separate child motion capture.
  // Scale the lower-body path and the distance clock together.
  static const _childLegScale = .9;
  static const _extensionMargin = .02;

  /// How far beyond a standing leg's reach a support is still held: the
  /// take stands on straight legs, which every support a hair off would
  /// let go, a frame later to be taken again a hair along.
  static const _standingReach = .1;

  /// How high a foot goes in a step round a corner, in the take's units.
  static const _stepHeight = .5;

  /// Where in the walk and run loops the start ends, in seconds: the take
  /// it was cut from walks on, and its last stride is no first frame of
  /// the loop. Taken up from there, the legs go on with the stride.
  static final _walkAfterStart = _loopTime(startMotion.last, walkMotion);
  static final _runAfterStart = _loopTime(startMotion.last, runMotion);

  /// How far the start's body has gone by each of its frames, in its own
  /// units: the recording drops the root, so it is read back from the left
  /// toe, on the ground the whole start, sliding backwards against it.
  static final _startTravel = () {
    final travel = [0.0];
    for (var k = 1; k < startMotion.length; k++) {
      final back = startMotion[k - 1][21] - startMotion[k][21];
      travel.add(travel.last + math.max(0.0, back));
    }
    return travel;
  }();

  /// How far the stop's body goes by each of its frames, read like the
  /// start's: its left toe is on the ground the whole stop.
  static final _stopTravel = () {
    final travel = [0.0];
    for (var k = 1; k < stopMotion.length; k++) {
      final back = stopMotion[k - 1][21] - stopMotion[k][21];
      travel.add(travel.last + math.max(0.0, back));
    }
    return travel;
  }();

  /// The stop with its legs the other way round, for a stride on the other
  /// foot: as the turns are mirrored.
  static final _stopMirrored = _mirrored(stopMotion);

  /// [clip] with its legs the other way round.
  static List<List<double>> _mirrored(List<List<double>> clip) => [
    for (final row in clip)
      [
        for (final j in _mirror) ...[
          row[j * 3],
          -row[j * 3 + 1],
          row[j * 3 + 2],
        ],
      ],
  ];

  /// The standing take with its legs the other way round.
  static final _idleMirrored = _mirrored(idleMotion);

  /// The frame of the standing take, as it is or mirrored, whose legs
  /// stand nearest those of [pose].
  static (double, bool) _idleEntry(List<double> pose) {
    var best = (0.0, false), nearest = double.infinity;
    for (final mirror in [false, true]) {
      final idle = mirror ? _idleMirrored : idleMotion;
      for (var f = 0.0; f < idle.length - 1; f += .25) {
        final d = _legDistance(pose, _loopPose(idle, f));
        if (d < nearest) {
          nearest = d;
          best = (f, mirror);
        }
      }
    }
    return best;
  }

  /// The walk's stop and the run's, each with the way its body goes.
  static final _walkStop = _StopClip(
    stopMotion,
    _stopMirrored,
    _stopTravel,
    walkMotion,
    walkMotionTravel,
    paceFrom: 25,
  );
  static final _runStop = () {
    // The run stop lands on the other foot halfway: the way is read from
    // whichever toe stands lower on the ground.
    final travel = [0.0];
    for (var k = 1; k < runStopMotion.length; k++) {
      final a = runStopMotion[k - 1], b = runStopMotion[k];
      final toe = math.max(a[23], b[23]) <= math.max(a[38], b[38]) ? 21 : 36;
      travel.add(travel.last + math.max(0.0, a[toe] - b[toe]));
    }
    return _StopClip(
      runStopMotion,
      _mirrored(runStopMotion),
      travel,
      runMotion,
      runMotionTravel,
      paceFrom: 30,
      fastest: 4,
      near: double.infinity,
    );
  }();
  static const _mirror = [
    0, 1, 2, 8, 9, 10, 11, 12, 3, 4, 5, 6, 7, 16, 17, 18, 13, 14, 15, //
  ];

  /// Where to take the stop up from each half frame of the walk loop: the
  /// frame of the stop, as it is or mirrored, whose legs stand nearest.
  static final _stopEntries = [
    for (var f = 0.0; f < walkMotion.length - 1; f += .5)
      () {
        final pose = _loopPose(walkMotion, f);
        var best = (0.0, false), nearest = double.infinity;
        for (final mirror in [false, true]) {
          final stop = mirror ? _stopMirrored : stopMotion;
          for (var k = 0.0; k < stop.length - 1; k += .25) {
            final d = _legDistance(pose, _loopPose(stop, k));
            if (d < nearest) {
              nearest = d;
              best = (k, mirror);
            }
          }
        }
        return best;
      }(),
  ];

  /// The frame of the stop and its side to take up from the walk at [time].
  static (double, bool) _stopEntry(double time) =>
      _stopEntries[(time * 30 * 2).round() % _stopEntries.length];

  /// The frame from which [stop] still goes [left] cells.
  static double _stopFrame(_StopClip stop, double left, bool child) =>
      _frameAt(stop.travel, stop.travel.last - _units(left, child), 0);

  /// The side of [stop] at [frame] whose legs stand near those of [pose],
  /// mirrored or not; null if neither is near enough to take up. Every
  /// stride comes near one on the way to its goal.
  static bool? _stopSide(_StopClip stop, List<double> pose, double frame) {
    final plain = _legDistance(pose, _loopPose(stop.data, frame));
    final mirror = _legDistance(pose, _loopPose(stop.mirrored, frame));
    if (math.min(plain, mirror) > stop.near) return null;
    return mirror < plain;
  }

  /// Cells in recording units: a child's legs are shorter.
  static double _units(double cells, bool child) =>
      cells *
      math.sqrt(180) /
      (child ? .65 : 1.0) /
      (child ? _childLegScale : 1);

  /// The way [stop] still goes from its frame [f], in cells.
  static double _stopLeft(_StopClip stop, double f, bool child) =>
      (stop.travel.last - _along(stop.travel, f)) / _units(1, child);

  /// [travel] at frame [f], between whole frames.
  static double _along(List<double> travel, double f) {
    final at = f.clamp(0.0, travel.length - 1.0);
    final a = math.min(at.floor(), travel.length - 2);
    return travel[a] + (travel[a + 1] - travel[a]) * (at - a);
  }

  /// The start's clock after [distance] cells more: it goes with the way
  /// the body has gone, so the foot on the ground stays put, but never
  /// more than three times its own pace, where it shifts its weight
  /// almost on the spot.
  static double _startTime(
    double time,
    double distance,
    double step,
    bool child,
  ) => _travelTime(
    _startTravel,
    time,
    _along(_startTravel, time * 30) + _units(distance, child),
    step,
  );

  /// The clock of [stop] with [left] cells still to go: the body comes to
  /// stand where the World point does, no faster than [_StopClip.fastest]
  /// times the stop's own pace.
  static double _stopTime(
    _StopClip stop,
    double time,
    double left,
    double step,
    bool child,
  ) => _travelTime(
    stop.travel,
    time,
    stop.travel.last - _units(left, child),
    step,
    stop.fastest,
  );

  /// The clock of a clip whose body has gone [travel] by each frame, moved
  /// on from [time] to where it has gone [target], but never back and
  /// never more than [fastest] times its own pace.
  static double _travelTime(
    List<double> travel,
    double time,
    double target,
    double step, [
    double fastest = 3,
  ]) {
    final f = (time * 30).clamp(0.0, travel.length - 1.0);
    return _frameAt(travel, target, f).clamp(f, f + step * 30 * fastest) / 30;
  }

  /// The frame, from [f] on, by which a clip's body has gone [target].
  static double _frameAt(List<double> travel, double target, double f) {
    final a = math.min(f.floor(), travel.length - 2);
    var g = f;
    for (var k = a + 1; k < travel.length; k++) {
      if (travel[k] >= target) {
        final span = travel[k] - travel[k - 1];
        return k - 1 + (span > 1e-9 ? (target - travel[k - 1]) / span : 1);
      }
      g = k + 1.0;
    }
    return g;
  }

  /// How far the run loop is ahead of the walk loop, as a share of a
  /// stride: a change of pace goes on with the stride it is in.
  static final _runShift = _loopShift(walkMotion, runMotion);

  /// How much faster than its own the loop's clock may go to bring a heel
  /// down as the stop begins.
  static const _paceMax = 1.3;

  /// How much faster the clock of the loop [stop] ends goes with [left]
  /// cells to the goal at loop [time]: the last strides shorten so that a
  /// heel comes down as the stop begins, with the way left that it goes.
  static double _pace(_StopClip stop, double time, double left, bool child) {
    final way = _units(left, child) - stop.travel.last;
    if (way <= .2 || way > stop.paceFrom) return 1;
    final frames = stop.loop.length - 1;
    final natural =
        way / (stop.loopTravel * (child ? _childLegScale : 1)) * frames;
    final phase = time * 30;
    var best = 1.0;
    for (final stride in stop.strides) {
      var gap = (stride - phase) % frames;
      while (gap < natural) {
        gap += frames;
      }
      final r = gap / natural;
      if (r <= _paceMax && (best == 1 || r < best)) best = r;
    }
    return best;
  }

  /// The time in [loop] whose legs stand nearest to those of [pose].
  static double _loopTime(List<double> pose, List<List<double>> loop) {
    var best = 0.0, nearest = double.infinity;
    for (var f = 0.0; f < loop.length - 1; f += .05) {
      final d = _legDistance(pose, _loopPose(loop, f));
      if (d < nearest) {
        nearest = d;
        best = f;
      }
    }
    return best / 30;
  }

  /// The share of a stride by which [to] runs ahead of [from], their legs
  /// matched over the whole stride.
  static double _loopShift(List<List<double>> from, List<List<double>> to) {
    var best = 0.0, nearest = double.infinity;
    for (var shift = 0.0; shift < 1; shift += .01) {
      var d = 0.0;
      for (var u = 0.0; u < 1; u += .05) {
        d += _legDistance(
          _loopPose(from, u * (from.length - 1)),
          _loopPose(to, (u + shift) % 1 * (to.length - 1)),
        );
      }
      if (d < nearest) {
        nearest = d;
        best = shift;
      }
    }
    return best;
  }

  /// The pose of [loop] at frame [f], between whole frames.
  static List<double> _loopPose(List<List<double>> loop, double f) {
    final a = f.floor(), b = math.min(a + 1, loop.length - 1), t = f - a;
    return [
      for (var i = 0; i < loop[a].length; i++)
        loop[a][i] + (loop[b][i] - loop[a][i]) * t,
    ];
  }

  /// The hips, knees, ankles, heels and toes of both legs, squared apart.
  static double _legDistance(List<double> a, List<double> b) {
    var d = 0.0;
    for (var i = 9; i < 39; i++) {
      d += (a[i] - b[i]) * (a[i] - b[i]);
    }
    return d;
  }

  final double seed;
  PersonMotionState _state = PersonMotionState.idle;
  double _time = 0, _heading = 0, _blend = 1, _blendTime = .32;
  List<PersonJoint>? _from, _local;
  final _anchors = <PersonJoint?>[null, null];
  // A support let go of in a corner stays gone until its foot leaves the
  // ground; elsewhere a lost support is taken again at once, as it was.
  final _lifted = [true, true];
  // A support let go of in a corner, its leg stretched out, steps: the
  // foot goes up and round in the air while the leg turns back, not along
  // the ground. Seconds left of the step, and its whole length.
  final _stepLeft = [0.0, 0.0], _stepTime = [1.0, 1.0];
  final _contactJoint = [6, 11];
  final _contactTransitions = [_ContactTransition(), _ContactTransition()];

  List<List<double>> _data(PersonMotionState state, bool running) =>
      switch (state) {
        PersonMotionState.idle => _idleMirror ? _idleMirrored : idleMotion,
        PersonMotionState.start => startMotion,
        PersonMotionState.walk => walkMotion,
        PersonMotionState.run => runMotion,
        PersonMotionState.stop => switch (running ? _runStop : _walkStop) {
          final stop => _stopMirror ? stop.mirrored : stop.data,
        },
        PersonMotionState.turn => _turn!.data,
      };
  double _duration(PersonMotionState state) =>
      (_data(state, _wasRunning).length - 1) / 30;

  static const _loops = {PersonMotionState.walk, PersonMotionState.run};
  // The stop taken up on the other foot; and one begun while the World
  // point still comes to where it will stand.
  bool _stopMirror = false, _stopEarly = false;
  PersonMotionState? _fromLoop;
  double _fromTime = 0;
  // Where the standing take's clock stands against the World's, and on
  // which side: a person comes to stand on the feet they stopped on.
  double _idleShift = 0;
  bool _idleMirror = false;

  /// [time] in the walk or run loop [state] after [distance] cells more.
  double _advance(
    PersonMotionState state,
    double time,
    double distance,
    bool child,
  ) {
    final size = child ? .65 : 1.0;
    final duration = _duration(state);
    final travel =
        (state == PersonMotionState.run ? runMotionTravel : walkMotionTravel) *
        (child ? _childLegScale : 1);
    return (time + distance * math.sqrt(180) / size / travel * duration) %
        duration;
  }

  /// The pose of the walk or run loop, or the start, [state] at [time].
  List<PersonJoint> _loopJoints(
    PersonMotionState state,
    double time,
    bool child,
  ) {
    final pose = _loopPose(_data(state, false), time * 30);
    final joints = [
      for (var i = 0; i < pose.length; i += 3)
        PersonJoint(pose[i], pose[i + 1], pose[i + 2]),
    ];
    return child ? _childPose(joints) : joints;
  }

  bool _wasRunning = false;
  _PersonTurn? _turn;
  double _turnFrom = 0, _turnTo = 0, _turnSeconds = 1;

  PersonMotionFrame at({
    required Offset map,
    required double seconds,
    required double dt,
    required double distance,
    required int dir,
    required bool moving,
    required bool running,
    required bool child,
    required bool reset,
    double? heading,
    double? left,
  }) {
    final size = child ? .65 : 1.0;
    final step = reset ? 0.0 : dt.clamp(0.0, .5);
    final targetHeading = heading ?? dir * math.pi / 2;
    if (reset) {
      _turn = null;
      _state = moving
          ? (running ? PersonMotionState.run : PersonMotionState.walk)
          : PersonMotionState.idle;
      _time = seed % 1 * ((_data(_state, running).length - 1) / 30);
      _heading = targetHeading;
      _blend = 1;
      _from = null;
      _fromLoop = null;
      _local = null;
      _anchors.fillRange(0, 2, null);
      _lifted.fillRange(0, 2, true);
      _stepLeft.fillRange(0, 2, 0);
      for (final transition in _contactTransitions) {
        transition.reset();
      }
    }
    var carry = false;
    final delta =
        (targetHeading - _heading + math.pi) % (2 * math.pi) - math.pi;

    void change(PersonMotionState next) {
      if (_state == next) return;
      // A stop comes to stand on the feet it stopped on, and the walk goes
      // on from the feet the start set down.
      final stands =
          (_state == PersonMotionState.stop &&
              next == PersonMotionState.idle) ||
          (_state == PersonMotionState.start && next == PersonMotionState.walk);
      _from = _local;
      _fromLoop = _loops.contains(_state) && _loops.contains(next)
          ? _state
          : null;
      _fromTime = _time;
      _state = next;
      _time = 0;
      _blend = 0;
      _blendTime = .32;
      _stopMirror = false;
      _stopEarly = false;
      if (!stands) _anchors.fillRange(0, 2, null);
    }

    // A stop from the walk takes up the frame whose legs stand nearest
    // the stride, on whichever foot it is.
    void stopFromWalk() {
      final walked = _state == PersonMotionState.walk;
      final (frame, mirror) = _stopEntry(_time);
      change(PersonMotionState.stop);
      if (walked) {
        _time = frame / 30;
        _stopMirror = mirror;
      }
    }

    // A stop begun before the World point stands: from the frame with as
    // much way left to go as the point has, once the stride stands near
    // it. The walk or run it blends from goes on along the way; a start,
    // for a goal near by, as the walk whose legs stand nearest its own.
    final loop = running ? PersonMotionState.run : PersonMotionState.walk;
    final stop = running ? _runStop : _walkStop;
    final starting = !running && _state == PersonMotionState.start;
    final stopAt =
        moving &&
            left != null &&
            (_state == loop || starting) &&
            left < _stopLeft(stop, 0, child)
        ? _stopFrame(stop, left, child)
        : null;
    final pose = stopAt == null
        ? null
        : _loopPose(_data(_state, false), _time * 30);
    final stopSide = pose == null ? null : _stopSide(stop, pose, stopAt!);
    // Given a new goal, or a change of pace, the person goes on.
    final goesOn =
        _state == PersonMotionState.stop &&
        _stopEarly &&
        (running != _wasRunning ||
            left == null ||
            left >
                _stopLeft(
                      _wasRunning ? _runStop : _walkStop,
                      _time * 30,
                      child,
                    ) +
                    .1);

    if (_state != PersonMotionState.turn) {
      if (!instantTurns && !reset && delta.abs() >= math.pi / 3) {
        final speed = step > 0 ? distance / step : 0.0;
        final standing = !moving || speed < .05;
        final half = delta.abs() >= math.pi * .75;
        _turn = _PersonTurn.select(
          standing: standing,
          half: half,
          right: delta > 0,
        );
        _turnFrom = _heading;
        _turnTo = _heading + delta;
        _turnSeconds = standing
            ? (half ? 1.6 : .9) * (child ? .9 : 1)
            : (_turn!.travel * size / (speed * math.sqrt(180))).clamp(.65, 1.8);
        change(PersonMotionState.turn);
      } else {
        if (instantTurns) {
          // The body faces a sharp corner at once, as an animal does, but
          // its legs do not jump with it (below). A curve turns the body
          // 3 rad/s at most, a corner at once; a corner inside a frame
          // comes as two jumps, the first of any size.
          carry = !reset && delta.abs() > math.max(step * 6, 1e-6);
          _heading = targetHeading;
        } else {
          _heading += delta.clamp(-step * 4.5, step * 4.5);
        }
        if (!moving &&
            _state != PersonMotionState.idle &&
            _state != PersonMotionState.stop) {
          stopFromWalk();
        } else if (stopSide != null) {
          final from = _state, time = _time;
          change(PersonMotionState.stop);
          _time = stopAt! / 30;
          _stopMirror = stopSide;
          _stopEarly = true;
          _fromLoop = from;
          _fromTime = time;
        } else if (moving && _state == PersonMotionState.stop && _stopEarly) {
          if (goesOn) {
            change(running ? PersonMotionState.run : PersonMotionState.start);
          }
        } else if (moving &&
            (_state == PersonMotionState.idle ||
                _state == PersonMotionState.stop)) {
          final stood = _state == PersonMotionState.idle;
          change(running ? PersonMotionState.run : PersonMotionState.start);
          // The start sets off from standing, as the person stands: a blend
          // from a still pose carries the feet along with the body.
          if (stood && !running) {
            _blend = 1;
            _from = null;
          }
        } else if (moving && _state != PersonMotionState.start) {
          final was = _state, stride = _time / _duration(_state);
          change(running ? PersonMotionState.run : PersonMotionState.walk);
          if (was == PersonMotionState.walk && running) {
            _time = (stride + _runShift) % 1 * _duration(_state);
          } else if (was == PersonMotionState.run && !running) {
            _time = (stride - _runShift) % 1 * _duration(_state);
          }
        }
      }
    }
    var data = _data(_state, _wasRunning);
    var duration = (data.length - 1) / 30;
    if (_state == PersonMotionState.turn) {
      _time += step * duration / _turnSeconds;
      if (_time >= duration) {
        _heading = _turnTo;
        change(
          moving
              ? (running ? PersonMotionState.run : PersonMotionState.walk)
              : PersonMotionState.idle,
        );
        _turn = null;
        data = _data(_state, running);
        duration = (data.length - 1) / 30;
      }
    } else if (_state == PersonMotionState.walk ||
        _state == PersonMotionState.run) {
      _time = _advance(
        _state,
        _time,
        left != null && moving
            ? distance *
                  _pace(
                    _state == PersonMotionState.run ? _runStop : _walkStop,
                    _time,
                    left,
                    child,
                  )
            : distance,
        child,
      );
    } else if (_state == PersonMotionState.idle) {
      // Ping-pong a quiet standing take, from the frame the person came to
      // stand on.
      final t = (seconds + _idleShift) % (2 * duration);
      _time = t <= duration ? t : 2 * duration - t;
    } else {
      _time = _state == PersonMotionState.start
          ? _startTime(_time, distance, step, child)
          : _state == PersonMotionState.stop && _stopEarly && moving
          ? _stopTime(
              _wasRunning ? _runStop : _walkStop,
              _time,
              left ?? 0,
              step,
              child,
            )
          : _time + step;
      if (_time >= duration && _stopEarly && moving) {
        // Stood before the point quite has: it stands in a moment.
        _time = duration;
      } else if (_time >= duration) {
        final started = _state == PersonMotionState.start;
        final last = data.last;
        change(
          moving
              ? (running ? PersonMotionState.run : PersonMotionState.walk)
              : PersonMotionState.idle,
        );
        if (!moving) {
          // The take stands up from the frame, on the foot, whose legs
          // stand nearest the last pose: the feet stay where they stood.
          final (frame, mirror) = _idleEntry(last);
          _idleMirror = mirror;
          final whole = 2 * _duration(PersonMotionState.idle);
          _idleShift = (frame / 30 - seconds) % whole;
          _time = frame / 30;
        }
        if (started && moving) {
          _time = running ? _runAfterStart : _walkAfterStart;
          // The walk stands where the start ended, held on the feet the
          // start set down: the leg in the air comes to the walk's stride
          // in a moment, not at once.
          if (!running) _blendTime = .12;
        }
        data = _data(_state, running);
        duration = (data.length - 1) / 30;
      }
    }
    if (moving) _wasRunning = running;
    final at = (_time * 30).clamp(0.0, data.length - 1.0);
    final a = at.floor(), b = math.min(a + 1, data.length - 1);
    final t = at - a;
    var joints = <PersonJoint>[
      for (var i = 0; i < data[a].length; i += 3)
        PersonJoint(
          data[a][i] + (data[b][i] - data[a][i]) * t,
          data[a][i + 1] + (data[b][i + 1] - data[a][i + 1]) * t,
          data[a][i + 2] + (data[b][i + 2] - data[a][i + 2]) * t,
        ),
    ];
    if (_turn case final turn?) {
      final progress =
          turn.progress[a] + (turn.progress[b] - turn.progress[a]) * t;
      _heading = _turnFrom + (_turnTo - _turnFrom) * progress;
      if (turn.mirror) {
        joints = [
          for (final i in _mirror)
            PersonJoint(joints[i].x, -joints[i].y, joints[i].z),
        ];
      }
    }
    if (child) joints = _childPose(joints);
    _blend = (_blend + step / _blendTime).clamp(0.0, 1.0);
    if (_blend == 1) _blendTime = .32;
    // A change of pace blends from the old loop going on along the way, not
    // from its last pose: a still pose drags the supporting foot along. So
    // does a stop from a start, which walks on once it ends.
    if (_fromLoop case final loop? when _blend < 1) {
      if (loop == PersonMotionState.start) {
        _fromTime = _startTime(_fromTime, distance, step, child);
        if (_fromTime >= _duration(loop)) {
          _fromLoop = PersonMotionState.walk;
          _fromTime = _walkAfterStart;
        }
      } else {
        _fromTime = _advance(loop, _fromTime, distance, child);
      }
      _from = _loopJoints(_fromLoop!, _fromTime, child);
    }
    if (_from case final from? when _blend < 1) {
      final t = _blend * _blend * (3 - 2 * _blend);
      joints = [
        for (var i = 0; i < joints.length; i++)
          from[i] * (1 - t) + joints[i] * t,
      ];
    }
    _local = joints;
    joints = [for (final p in joints) p.yaw(_heading)];
    final root = PersonJoint(map.dx, map.dy, 0) * (math.sqrt(180) / size);
    final contacts = <bool>[];
    final feet = <PersonJoint>[];
    for (var side = 0; side < 2; side++) {
      final hip = 3 + side * 5, knee = hip + 1, ankle = hip + 2;
      final heel = hip + 3, toe = hip + 4;
      final transition = _contactTransitions[side];
      // A leg keeps its old facing through a sharp corner: a walking one
      // on the ground until it lifts, and swings round in the air; a
      // standing one turns its foot where it stands. Turning the leg whole,
      // with its hip, about the pelvis keeps the lengths of its bones, and
      // the hip under the clothes.
      if (carry) transition.turn(-delta);
      if (transition.twist.abs() > 1e-9) {
        for (final j in [hip, knee, ankle, heel, toe]) {
          joints[j] = joints[0] + (joints[j] - joints[0]).yaw(transition.twist);
        }
      }
      final low = joints[heel].z < joints[toe].z ? heel : toe;
      _stepLeft[side] = math.max(0, _stepLeft[side] - step);
      // A blend into standing is held on the feet, as standing is.
      final supported =
          _stepLeft[side] == 0 &&
          joints[low].z < (_turn == null ? .24 : .08) &&
          (_blend == 1 ||
              _state == PersonMotionState.idle ||
              _state == PersonMotionState.walk && _blendTime < .32);
      if (!supported) {
        _anchors[side] = null;
        _lifted[side] = true;
      }
      // Taking it again a frame later would hop the foot along the ground.
      if (supported &&
          _anchors[side] == null &&
          (_lifted[side] || transition.twist.abs() < 1e-6)) {
        _lifted[side] = false;
        _contactJoint[side] = low;
        final p = joints[low] + root;
        _anchors[side] = PersonJoint(p.x, p.y, 0);
      }
      final upper = (joints[knee] - joints[hip]).length;
      final lower = (joints[ankle] - joints[knee]).length;
      var offset = const PersonJoint(0, 0, 0);
      // A foot rolling from heel to toe, or back, stands on its lower end
      // where it is drawn: held at the end it first touched with, the foot
      // would turn about it and drag the other along the ground.
      if (_anchors[side] case final anchor? when low != _contactJoint[side]) {
        final p = anchor + joints[low] - joints[_contactJoint[side]];
        _anchors[side] = PersonJoint(p.x, p.y, 0);
        _contactJoint[side] = low;
      }
      if (_anchors[side] case final anchor?) {
        offset = anchor - root - joints[_contactJoint[side]];
        final reach = (joints[ankle] + offset - joints[hip]).length;
        // Release an unreachable constraint; its correction fades below.
        // A standing one is held as near as the leg reaches (below).
        final most = _state == PersonMotionState.idle
            ? upper + lower + _standingReach
            : upper + lower - _extensionMargin;
        if (offset.length > 2.2 || reach >= most - 1e-5) {
          _anchors[side] = null;
          offset = const PersonJoint(0, 0, 0);
          if (moving && transition.twist.abs() > 1e-6) {
            _stepLeft[side] = _stepTime[side] = transition.swingTime;
            _lifted[side] = true;
          }
        }
      }
      offset = transition.at(
        offset,
        anchored: _anchors[side] != null,
        holdTwist: _anchors[side] != null && moving,
        dt: step,
        reset: reset,
      );
      if (_stepLeft[side] > 0) {
        final u = 1 - _stepLeft[side] / _stepTime[side];
        offset += PersonJoint(0, 0, _stepHeight * math.sin(math.pi * u));
      }
      if (offset.length > 1e-9) {
        final desired = joints[ankle] + offset - joints[hip];
        final axis = desired.unit;
        // A released target can momentarily lie beyond the leg's reach.
        // Keep the skeleton rigid while the residual correction goes away.
        // Keep a small bend away from the fully straight IK singularity.
        // The margin fades with the correction, returning to the exact take.
        final margin = math.min(_extensionMargin, offset.length * .15);
        final reach = desired.length.clamp(
          (upper - lower).abs() + 1e-6,
          upper + lower - margin - 1e-6,
        );
        final target = joints[hip] + axis * reach;
        final rawBend = joints[knee] - joints[hip];
        final recordedAxis = (joints[ankle] - joints[hip]).unit;
        // Preserve the recorded triangle's bend direction. Projecting the
        // whole thigh onto the changed axis can flip a turning knee.
        final recordedBend = rawBend - recordedAxis * rawBend.dot(recordedAxis);
        final pole = recordedBend.length > 1e-5
            ? recordedBend
            : const PersonJoint(1, 0, 0).yaw(_heading);
        final bend = (pole - axis * pole.dot(axis)).unit;
        final along =
            (upper * upper - lower * lower + reach * reach) / (2 * reach);
        joints[knee] =
            joints[hip] +
            axis * along +
            bend * math.sqrt(math.max(0, upper * upper - along * along));
        final correction = target - joints[ankle];
        joints[ankle] = target;
        joints[heel] = joints[heel] + correction;
        joints[toe] = joints[toe] + correction;
      }
      final planted = _anchors[side] != null && transition.settled;
      contacts.add(planted);
      feet.add(planted ? _anchors[side]! - root : joints[low]);
    }
    return PersonMotionFrame(
      List.unmodifiable(joints),
      _heading,
      List.unmodifiable(contacts),
      List.unmodifiable(feet),
      _state,
    );
  }

  static List<PersonJoint> _childPose(List<PersonJoint> source) {
    final shift = source[0] * (_childLegScale - 1);
    final joints = [
      for (var i = 0; i < source.length; i++)
        if (i == 0 || (i >= 3 && i <= 12))
          source[i] * _childLegScale
        else
          source[i] + shift,
    ];
    // Carry the captured elbow flexion through a small outward rotation.
    // Rotating both segments about the shoulder preserves their lengths.
    for (var side = 0; side < 2; side++) {
      final shoulder = 13 + side * 3;
      final angle = side == 0 ? -.12 : .12;
      for (var i = shoulder + 1; i <= shoulder + 2; i++) {
        final p = joints[i] - joints[shoulder];
        joints[i] =
            joints[shoulder] +
            PersonJoint(
              p.x,
              p.y * math.cos(angle) - p.z * math.sin(angle),
              p.y * math.sin(angle) + p.z * math.cos(angle),
            );
      }
    }
    return joints;
  }
}

/// A recorded stop, as it is and mirrored, with the way its body goes by
/// each frame, in recording units.
final class _StopClip {
  _StopClip(
    this.data,
    this.mirrored,
    this.travel,
    this.loop,
    this.loopTravel, {
    required this.paceFrom,
    this.near = 8,
    this.fastest = 3,
  });

  /// How many times its own pace the stop's clock may go by the way.
  final double fastest;
  final List<List<double>> data, mirrored;
  final List<double> travel;

  /// The loop the stop is taken up from, and the way it goes a stride.
  final List<List<double>> loop;
  final double loopTravel;

  /// The way before the stop, in recording units, over which the loop
  /// paces its last strides: about two strides.
  final double paceFrom;

  /// Where in [loop] a heel comes down as the stop's first frame does, on
  /// either foot.
  late final strides = [
    PersonMotion._loopTime(data.first, loop) * 30,
    PersonMotion._loopTime(mirrored.first, loop) * 30,
  ];

  /// How near the legs of a stride must stand to a frame to take it up.
  final double near;
}

/// Acquires and releases a constraint without jumping back to the recording.
/// Only the ankle target is blended; the knee is solved afterwards so that
/// interpolating corrections cannot stretch either segment of the leg.
final class _ContactTransition {
  static const _zero = PersonJoint(0, 0, 0);
  var _current = _zero;
  var _from = _zero;
  bool _anchored = false;
  double _elapsed = 1;
  double get _duration => _anchored ? .06 : .12;
  bool get settled => _elapsed >= _duration;
  double _twist = 0, _twistFrom = 0, _twistElapsed = 0, _twistDuration = 1;

  /// How far the leg's facing is held behind the body's, about the pelvis.
  double get twist => _twist;

  /// How long the leg takes to swing round to the body's facing.
  double get swingTime => _twistDuration;

  /// Lets the leg swing round from its facing now, no faster than a stride
  /// would carry it: a quarter turn takes .3 s, a half turn .45 s at most.
  void _swing() {
    _twistFrom = _twist;
    _twistElapsed = 0;
    _twistDuration = math.max(
      .12,
      math.min(.45, _twist.abs() / (math.pi / 2) * .3),
    );
  }

  /// The body turned by -[angle] at once; the leg keeps its facing.
  void turn(double angle) {
    _twist = (_twist + angle + math.pi) % (2 * math.pi) - math.pi;
    _swing();
  }

  void reset() {
    _current = _zero;
    _from = _zero;
    _anchored = false;
    _elapsed = 1;
    _twist = 0;
    _twistFrom = 0;
    _twistElapsed = 0;
  }

  PersonJoint at(
    PersonJoint target, {
    required bool anchored,
    required double dt,
    required bool reset,
    bool holdTwist = false,
  }) {
    if (anchored != _anchored) {
      _from = _current;
      _elapsed = reset ? 1 : 0;
      _anchored = anchored;
    }
    _elapsed = (_elapsed + dt).clamp(0.0, _duration);
    final t = _elapsed / _duration;
    final weight = t * t * (3 - 2 * t);
    // A walking support holds the leg's facing; once it lets go, or the
    // person stands, the leg turns back to the body's.
    if (holdTwist) {
      if (_twist != 0) _swing();
    } else if (_twist != 0) {
      _twistElapsed = math.min(_twistDuration, _twistElapsed + dt);
      final u = _twistElapsed / _twistDuration;
      _twist = _twistFrom * (1 - u * u * (3 - 2 * u));
    }
    return _current = _from * (1 - weight) + target * weight;
  }
}

final class _PersonTurn {
  const _PersonTurn(
    this.data,
    this.progress,
    this.travel, {
    this.mirror = false,
  });
  final List<List<double>> data;
  final List<double> progress;
  final double travel;
  final bool mirror;

  static _PersonTurn select({
    required bool standing,
    required bool half,
    required bool right,
  }) {
    if (standing) {
      return half
          ? _PersonTurn(
              standHalfTurn,
              standHalfTurnProgress,
              standHalfTurnTravel,
              mirror: right,
            )
          : _PersonTurn(
              standQuarterTurn,
              standQuarterTurnProgress,
              standQuarterTurnTravel,
              mirror: right,
            );
    }
    if (half) {
      return _PersonTurn(
        walkHalfTurn,
        walkHalfTurnProgress,
        walkHalfTurnTravel,
        mirror: right,
      );
    }
    return right
        ? const _PersonTurn(
            walkRightQuarterTurn,
            walkRightQuarterTurnProgress,
            walkRightQuarterTurnTravel,
          )
        : const _PersonTurn(
            walkLeftQuarterTurn,
            walkLeftQuarterTurnProgress,
            walkLeftQuarterTurnTravel,
          );
  }
}
