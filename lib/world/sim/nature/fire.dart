import 'dart:math' as math;

import '../chronicle.dart';
import '../world_random.dart';
import 'creature.dart';
import 'forest.dart';
import 'nature.dart';
import 'nature_specs.dart';
import 'pasture.dart';
import 'wildlife.dart';

/// What set a fire alight. Its name is written with the fire and in the
/// chronicle: not to be renamed.
enum FireCause {
  /// Lightning, and a fire lit by hand.
  lightning,

  /// The volcano of a preset that always has fire
  /// (`PresetSpec.alwaysFire`).
  volcano,

  /// The burning hearth of a tribe, by a grown tree.
  hearth,
}

/// What a fire did, told when it went out: the chronicle's line.
final class FireNote implements NatureNote {
  const FireNote(
    this.trees,
    this.animals, {
    this.cause = FireCause.lightning,
    this.tribe,
  });

  /// Trees burnt.
  final int trees;

  /// Animals that died in the flames.
  final int animals;

  /// What set it alight.
  final FireCause cause;

  /// The tribe whose hearth set it alight; null for a fire of anything
  /// else.
  final String? tribe;

  @override
  ChronicleEvent get event => ChronicleEvent.forestFire;

  @override
  Map<String, String> get args => {
    'trees': '$trees',
    'animals': '$animals',
    'cause': cause.name,
    'tribe': ?tribe,
  };

  @override
  bool operator ==(Object other) =>
      other is FireNote &&
      other.trees == trees &&
      other.animals == animals &&
      other.cause == cause &&
      other.tribe == tribe;

  @override
  int get hashCode => Object.hash(trees, animals, cause, tribe);

  @override
  String toString() =>
      'FireNote($trees trees, $animals animals, ${cause.name}'
      '${tribe == null ? '' : ', $tribe'})';
}

/// The fire of a world, as the sketch's `fire`, `ignite` and `stepFire`:
/// lightning, a volcano or a tribe's hearth ([FireCause]) sets a grown
/// tree alight, and the fire walks from tree to tree until it has eaten
/// about [share] of the grown forest.
/// Each tree burns [_burnLeast] to [_burnMost] seconds, about a tenth of a
/// year, and leaves ash for [ashLeast] to [ashMost] years. What stands in
/// a burning cell may die, climbers more often; the rest flee the smoke
/// they notice within [_smoke] cells. Every fire that burnt a tree is
/// told in the chronicle as it goes out ([FireNote]), as in the sketch;
/// but for one a volcano's lava lit: its count is told in the eruption's
/// line (`EruptionNote`, `Volcano.takeFire`).
///
/// The cells burning and how long they still burn are the [Forest]'s
/// ([Forest.burn]); the fire itself keeps only what is left to eat and
/// what it ate, written with it ([toJson]).
final class Fire {
  /// A world's fire before any was lit.
  Fire() : this._(0, 0, 0, false, FireCause.lightning, null);

  Fire._(
    this.left,
    this.burnt,
    this.killed,
    this._burning,
    this._cause,
    this._tribe,
  );

  /// Reads a fire written by [toJson]. A fire written without its cause
  /// was lit by lightning; one written without a tribe names none.
  factory Fire.fromJson(Map<String, Object?> json) => Fire._(
    json['left']! as int,
    json['burnt']! as int,
    json['killed']! as int,
    json['burning']! as bool,
    FireCause.values.byName(json['cause'] as String? ?? 'lightning'),
    json['tribe'] as String?,
  );

  /// The share of the grown trees a fire eats.
  static const share = 0.18;

  /// Years the ash of a burnt tree lies, the fewest and the most: a whole
  /// number drawn for each cell as its tree burns out, every one as
  /// likely, so a burnt place greens cell by cell.
  static const ashLeast = 2, ashMost = 4;

  /// Seconds a tree burns, the fewest and the most.
  static const _burnLeast = 1.5, _burnMost = 2.5;

  /// A second's odds that the fire passes from a burning tree to one
  /// beside it, corners too.
  static const _spread = 0.9;

  /// The odds that an animal in a tree as it flares up is caught: a
  /// climber, and one under it.
  static const _caughtClimber = 0.8, _caughtUnder = 0.35;

  /// A second's odds that an animal in a burning cell dies: a climber, and
  /// one on the ground.
  static const _dieClimber = 1.2, _dieUnder = 0.5;

  /// How far, in cells each way, an animal smells the smoke, and how far
  /// it runs from it at a time.
  static const _smoke = 4;
  static const _flight = 4.0;

  /// A second's odds that an animal notices the smoke.
  static const _notice = 2.0;

  /// The ways an animal tries to run from danger, as the cosine and sine
  /// of the turn from straight away from it: straight first, then half
  /// aside and then square aside, each time one side before the other.
  /// One cornered on a shore runs along it instead of standing in the
  /// flames.
  static final _turns = [
    for (final deg in [0, 45, -45, 90, -90])
      (math.cos(deg * math.pi / 180), math.sin(deg * math.pi / 180)),
  ];

  /// The eight ways round a cell, in the sketch's order.
  static const _eight = [
    (1, 0),
    (-1, 0),
    (0, 1),
    (0, -1),
    (1, 1),
    (-1, -1),
    (1, -1),
    (-1, 1),
  ];

  /// Trees the fire may still set alight; 0 or less when it only burns
  /// out.
  int left;

  /// Trees the fire has burnt.
  int burnt;

  /// Animals the fire has killed.
  int killed;

  bool _burning;
  FireCause _cause;
  String? _tribe;

  /// The cells set alight or burnt out since [takeChanged] last gave them.
  final _changed = <int>{};

  /// The cells whose fire was lit or went out since the last call, as a
  /// picture of the land would show them: lit cells flame, burnt-out ones
  /// lose their tree to ash. Forgets them.
  List<int> takeChanged() {
    final cells = List.of(_changed);
    _changed.clear();
    return cells;
  }

  /// Whether a fire is on: lit and not yet out.
  bool get burning => _burning;

  /// What set the last fire alight.
  FireCause get cause => _cause;

  /// The tribe whose hearth set the last fire alight; null when something
  /// else did.
  String? get tribe => _tribe;

  /// Whether lightning strikes at the end of [year] in a world of the
  /// nature [s]: never without fire ([hasFire]), else once in
  /// [NatureSpec.lightningYears] on average, every year alike. Draws from
  /// [r] only where there is fire, so a world without it goes on as if
  /// lightning were not.
  static bool lightning(int year, NatureSpec s, bool hasFire, WorldRandom r) =>
      hasFire && r.next() < 1 / s.lightningYears;

  /// Lightning, or what [cause] says, strikes a grown tree of [f], drawn
  /// from [r], and sets it alight; the fire is to eat [share] of the grown
  /// trees standing now. Nothing happens while a fire is on, nor where no
  /// grown tree stands.
  void strike(
    Forest f,
    Wildlife w,
    WorldRandom r, {
    FireCause cause = FireCause.lightning,
  }) {
    if (_burning) return;
    final grown = [
      for (var i = 0; i < f.tree.length; i++)
        if (f.adult(i)) i,
    ];
    if (grown.isEmpty) return;
    _light(grown.length, cause, null, w);
    _ignite(grown[r.nextInt(grown.length)], f, w, r);
  }

  /// What [cause] says sets the grown tree on cell [i] of [f] alight, as
  /// [strike] does a tree it draws: the fire is to eat [share] of the grown
  /// trees standing now. [tribe] names the tribe whose hearth it was, for a
  /// fire of [FireCause.hearth]. Nothing happens while a fire is on, nor
  /// where no grown tree stands on [i].
  void igniteAt(
    int i,
    Forest f,
    Wildlife w,
    WorldRandom r, {
    required FireCause cause,
    String? tribe,
  }) {
    if (_burning || !f.adult(i)) return;
    var grown = 0;
    for (var k = 0; k < f.tree.length; k++) {
      if (f.adult(k)) grown++;
    }
    _light(grown, cause, tribe, w);
    _ignite(i, f, w, r);
  }

  /// A fire of [cause], of the hearth of [tribe] if it is a hearth's, is
  /// on, to eat [share] of the [grown] trees; a hearth's is counted in the
  /// tally of [w].
  void _light(int grown, FireCause cause, String? tribe, Wildlife w) {
    left = _round(grown * share);
    burnt = 0;
    killed = 0;
    _burning = true;
    _cause = cause;
    _tribe = cause == FireCause.hearth ? tribe : null;
    if (cause == FireCause.hearth) w.tally.hearthFires++;
  }

  /// One step of the fire, [dt] seconds: each burning cell, in order, sets
  /// the trees beside it alight while the fire has trees left to eat, and
  /// burns down; a cell burnt out is ash without a tree, its grass gone,
  /// for the years drawn for it ([ashLeast] to [ashMost]), and its roots
  /// dead ([Forest.burnDown]).
  /// Then each animal, last to first, in a burning cell may die, and one
  /// that smells the smoke runs from it. When the last cell burns out the
  /// ground is read off the forest ([Pasture.update]), no one flees any
  /// more, and the fire's note is returned if it burnt a tree; null while
  /// it burns, after a fire that burnt none, and when no fire is on.
  FireNote? step(Forest f, Pasture p, Wildlife w, double dt, WorldRandom r) {
    if (!_burning) return null;
    final burn = f.burn, n = w.map.size, cells = n * n;
    var any = false;
    for (var i = 0; i < cells; i++) {
      if (!(burn[i] > 0)) continue;
      any = true;
      final x = i % n, y = i ~/ n;
      if (left > 0) {
        for (final (dx, dy) in _eight) {
          final a = x + dx, b = y + dy;
          if (a < 0 || b < 0 || a >= n || b >= n) continue;
          final j = b * n + a;
          if (f.tree[j] != null &&
              !(burn[j] > 0) &&
              left > 0 &&
              r.next() < _spread * dt) {
            _ignite(j, f, w, r);
          }
        }
      }
      burn[i] -= dt;
      if (burn[i] <= 0) {
        burn[i] = 0;
        f.burnDown(
          i,
          (ashLeast + r.nextInt(ashMost - ashLeast + 1)).toDouble(),
        );
        p.grass[i] = 0;
        _changed.add(i);
        burnt++;
        w.tally.burntTrees++;
        if (_cause == FireCause.hearth) w.tally.hearthTrees++;
      }
    }
    if (any) {
      flee(w, p, dt, r, danger: (i) => burn[i] > 0, kill: (a) => _kill({a}, w));
    }
    if (any && burn.any((b) => b > 0)) return null;
    // Out: nothing burns any more, or, where people took the last burning
    // cells, nothing burnt this step.
    p.update(f);
    for (final a in w.all) {
      a.fleeing = false;
    }
    left = 0;
    _burning = false;
    return burnt > 0
        ? FireNote(burnt, killed, cause: _cause, tribe: _tribe)
        : null;
  }

  /// The fire; its cause only where it is not lightning, so a fire of
  /// lightning is written as before causes were, and its tribe only for a
  /// hearth's.
  Map<String, Object?> toJson() => {
    'left': left,
    'burnt': burnt,
    'killed': killed,
    'burning': _burning,
    if (_cause != FireCause.lightning) 'cause': _cause.name,
    'tribe': ?_tribe,
  };

  /// Sets the tree on cell [i] alight for a while drawn from [r]: what
  /// stands in it or under it as it flares up is often caught.
  void _ignite(int i, Forest f, Wildlife w, WorldRandom r) {
    f.burn[i] = _burnLeast + r.next() * (_burnMost - _burnLeast);
    _changed.add(i);
    left--;
    final n = w.map.size, x = i % n, y = i ~/ n;
    final all = w.all;
    Set<Creature>? caught;
    for (var k = all.length - 1; k >= 0; k--) {
      final a = all[k];
      if (!a.hidden &&
          a.x.floor() == x &&
          a.y.floor() == y &&
          r.next() < (a.species.trees ? _caughtClimber : _caughtUnder)) {
        (caught ??= {}).add(a);
      }
    }
    if (caught != null) _kill(caught, w);
  }

  /// Each animal of [w], last to first: in a cell of [danger] it may die,
  /// and [kill] takes it; one that notices danger within [_smoke] cells,
  /// or already flees, runs [_flight] cells away from it, where it can
  /// stand ([fleeTarget]). The flight from the flames of a fire, and from
  /// the hot lava of the volcano.
  static void flee(
    Wildlife w,
    Pasture p,
    double dt,
    WorldRandom r, {
    required bool Function(int cell) danger,
    required void Function(Creature a) kill,
  }) {
    final n = w.map.size, land = w.map.land;
    bool inMap(int x, int y) => x >= 0 && y >= 0 && x < n && y < n;
    bool open(int i) => land[i] && !p.closed[i];
    final all = w.all;
    for (var k = all.length - 1; k >= 0; k--) {
      final a = all[k];
      if (a.hidden) continue;
      final ax = a.x.floor(), ay = a.y.floor();
      if (inMap(ax, ay) &&
          danger(ay * n + ax) &&
          r.next() < (a.species.trees ? _dieClimber : _dieUnder) * dt) {
        kill(a);
        continue;
      }
      final to = fleeTarget(
        a.x,
        a.y,
        n,
        danger,
        open,
        r,
        fleeing: a.fleeing,
        dt: dt,
      );
      if (to == null) continue;
      a
        ..tx = to.x
        ..ty = to.y
        ..rest = 0
        ..fleeing = true
        ..home = (to.x.floor(), to.y.floor())
        ..axis = to.axis;
    }
  }

  /// Where one standing at ([x], [y]) on a map [size] cells across runs
  /// from [danger], and along which axis first; null where it does not.
  ///
  /// It runs when a cell of [danger] lies within [_smoke] cells and it
  /// already flees ([fleeing]) or notices it, at a second's odds of
  /// [_notice] over [dt] seconds, drawn from [r]: [_flight] cells straight
  /// away from the danger near it, or, where the cell there is not [open],
  /// as near to straight as it can ([_turns]). Where [keep] is given, it
  /// runs the nearest to straight of the ways to a cell it [keep]s first,
  /// and only where none is, as without it; it draws the same either way.
  /// Nothing is drawn where no danger is near or where it flees already.
  /// The animals' flight ([flee]), and the people's.
  static ({double x, double y, StepAxis axis})? fleeTarget(
    double x,
    double y,
    int size,
    bool Function(int cell) danger,
    bool Function(int cell) open,
    WorldRandom r, {
    required bool fleeing,
    required double dt,
    bool Function(int cell)? keep,
  }) {
    final n = size;
    bool inMap(int x, int y) => x >= 0 && y >= 0 && x < n && y < n;
    final ax = x.floor(), ay = y.floor();
    var fx = 0.0, fy = 0.0;
    for (var dy = -_smoke; dy <= _smoke; dy++) {
      for (var dx = -_smoke; dx <= _smoke; dx++) {
        final cx = ax + dx, cy = ay + dy;
        if (inMap(cx, cy) && danger(cy * n + cx)) {
          final d = math.max(1.0, math.sqrt(dx * dx + dy * dy));
          fx -= dx / d;
          fy -= dy / d;
        }
      }
    }
    if ((fx == 0 && fy == 0) || !(fleeing || r.next() < _notice * dt)) {
      return null;
    }
    final d = math.sqrt(fx * fx + fy * fy);
    final ux = fx / d, uy = fy / d;
    ({double x, double y, StepAxis axis})? way(bool Function(int) ok) {
      for (final (c, s) in _turns) {
        final wx = ux * c - uy * s, wy = ux * s + uy * c;
        final tx = x + wx * _flight, ty = y + wy * _flight;
        final cx = tx.floor(), cy = ty.floor();
        if (!inMap(cx, cy) || !ok(cy * n + cx)) continue;
        return (
          x: tx,
          y: ty,
          axis: wx.abs() > wy.abs() ? StepAxis.x : StepAxis.y,
        );
      }
      return null;
    }

    if (keep != null) {
      final kept = way((i) => open(i) && keep(i));
      if (kept != null) return kept;
    }
    return way(open);
  }

  /// Takes the animals [dead] in the flames out of the world, counting
  /// them.
  void _kill(Set<Creature> dead, Wildlife w) {
    killed += dead.length;
    w.tally.burntAnimals += dead.length;
    w.remove(dead);
  }

  /// JavaScript's `Math.round`: halves go up.
  static int _round(double v) => (v + 0.5).floor();
}
