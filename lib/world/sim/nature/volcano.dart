import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../chronicle.dart';
import '../start_conditions.dart';
import '../world_land.dart';
import '../world_random.dart';
import 'creature.dart';
import 'fire.dart';
import 'forest.dart';
import 'nature.dart';
import 'pasture.dart';
import 'stream_beds.dart';
import 'wildlife.dart';

/// The four sides of [i] that lie on a land [n] cells across.
Iterable<int> _sides(int i, int n) sync* {
  final x = i % n;
  final y = i ~/ n;
  if (x > 0) yield i - 1;
  if (x < n - 1) yield i + 1;
  if (y > 0) yield i - n;
  if (y < n - 1) yield i + n;
}

bool _dry(WorldLand land, int i) =>
    land.inside[i] && land.water[i] == Water.none;

/// The cell of [cells] with the greatest height, the one nearer the middle
/// of the map when two tie, the lower index when they are as near.
int _summit(WorldLand land, Iterable<int> cells) {
  final n = land.size;
  final mid = (n - 1) / 2;
  double away(int i) {
    final dx = i % n - mid;
    final dy = i ~/ n - mid;
    return dx * dx + dy * dy;
  }

  int? best;
  for (final i in cells) {
    if (best == null ||
        land.height[i] > land.height[best] ||
        (land.height[i] == land.height[best] && away(i) < away(best))) {
      best = i;
    }
  }
  return best ?? -1;
}

/// The cells of the crater of [land]: with a crater [lake], the group of
/// [Water.lake] cells joined side to side around the highest lake cell;
/// without one, the highest dry cell and the cells of the same height joined
/// to it. A tie goes to the cell nearer the middle of the map. Empty when
/// the land has no such cell.
List<int> craterOf(WorldLand land, {required bool lake}) {
  final n = land.size;
  bool wanted(int i) =>
      lake ? land.inside[i] && land.water[i] == Water.lake : _dry(land, i);
  final candidates = [
    for (var i = 0; i < n * n; i++)
      if (wanted(i)) i,
  ];
  if (candidates.isEmpty) return const [];
  final top = _summit(land, candidates);
  final height = land.height[top];
  bool joins(int i) => wanted(i) && (lake || land.height[i] == height);
  final seen = {top};
  final queue = [top];
  for (var k = 0; k < queue.length; k++) {
    for (final j in _sides(queue[k], n)) {
      if (!seen.contains(j) && joins(j)) {
        seen.add(j);
        queue.add(j);
      }
    }
  }
  return queue;
}

/// The cells lava first pours over. With a crater lake, the dry cells next
/// to [crater] on its four sides, outside it. Without one, the cells of
/// [crater] that have a side outside it: the edge of the flat top.
List<int> craterRim(WorldLand land, List<int> crater) {
  final n = land.size;
  final inCrater = crater.toSet();
  final lake = crater.any((i) => land.water[i] == Water.lake);
  final rim = <int>{};
  for (final i in crater) {
    for (final j in _sides(i, n)) {
      if (inCrater.contains(j)) continue;
      if (lake) {
        if (_dry(land, j)) rim.add(j);
      } else {
        rim.add(i);
      }
    }
  }
  return rim.toList()..sort();
}

/// The cells of [crater] lava never runs over: all of it, but for the cells
/// of [rim] that lie in it (the edge of a crater with no lake, where the
/// tongues start). Pass this as the `crater` of [descent] and [downhill].
Set<int> craterCore(List<int> crater, List<int> rim) =>
    crater.toSet().difference(rim.toSet());

/// Whether a lava tongue stops at a cell with [water] on it: at the sea, a
/// lake, a river or a marsh. It goes on down a stream, a spring and a hot
/// spring, burying the bed and flooding its [banks].
bool stopsLava(Water water) =>
    water == Water.sea ||
    water == Water.lake ||
    water == Water.river ||
    water == Water.marsh;

/// The [descent] of a cell no way down to the sea leads from.
const unreachable = 1 << 20;

/// The fewest steps along the four sides from each cell of [land] to a
/// [Water.sea] cell by a way that never climbs: every step goes to a side
/// of the same height or lower. The sea is 0 steps. The way may not cross a
/// cell of [crater] or water that stops lava ([stopsLava]), the sea being
/// the goal. A cell with no such way is [unreachable].
List<int> descent(WorldLand land, Set<int> crater) {
  final n = land.size;
  final steps = List.filled(n * n, unreachable);
  final queue = <int>[];
  for (var i = 0; i < n * n; i++) {
    if (land.inside[i] && land.water[i] == Water.sea) {
      steps[i] = 0;
      queue.add(i);
    }
  }
  // Outward from the sea, stepping only to sides as high or higher, which
  // are the cells that can step down onto this one.
  for (var k = 0; k < queue.length; k++) {
    final a = queue[k];
    for (final j in _sides(a, n)) {
      if (steps[j] != unreachable ||
          !land.inside[j] ||
          crater.contains(j) ||
          stopsLava(land.water[j]) ||
          land.height[j] < land.height[a]) {
        continue;
      }
      steps[j] = steps[a] + 1;
      queue.add(j);
    }
  }
  return steps;
}

/// The cells of [rim] a tongue can run down from: those with a [descent].
List<int> outlets(List<int> rim, List<int> descent) => [
  for (final i in rim)
    if (descent[i] != unreachable) i,
];

/// The next cell of a lava tongue from [from]: of the four sides on the map
/// that are not in [crater], are no higher than [from] and have a smaller
/// [descent], the one with the least pair of height and descent; [r] picks
/// among equals. Null when no side qualifies: [from] has no way down or is
/// beside the sea. Lava pours outward and never back into the crater. A
/// tongue stops when the cell returned stops lava ([stopsLava]).
int? downhill(
  WorldLand land,
  List<int> descent,
  int from,
  WorldRandom r, {
  required Set<int> crater,
}) {
  final n = land.size;
  bool less(int a, int b) =>
      land.height[a] < land.height[b] ||
      (land.height[a] == land.height[b] && descent[a] < descent[b]);
  final best = <int>[];
  for (final j in _sides(from, n)) {
    if (!land.inside[j] ||
        crater.contains(j) ||
        land.height[j] > land.height[from] ||
        descent[j] >= descent[from]) {
      continue;
    }
    if (best.isEmpty || less(j, best.first)) {
      best
        ..clear()
        ..add(j);
    } else if (!less(best.first, j)) {
      best.add(j);
    }
  }
  if (best.isEmpty) return null;
  return best.length == 1 ? best.first : best[r.nextInt(best.length)];
}

/// The cells lava floods beside the water cell [at] a tongue came to from
/// [from], filling the valley of a stream, a spring or a hot spring: the dry
/// sides of [at] on the map, not in [crater], no higher than [from], the
/// lava's level, and not on the tongue's way on: their [descent] no
/// smaller than that of [at], so the tongue never runs into lava it laid.
/// In the order of the sides.
List<int> banks(
  WorldLand land,
  List<int> descent,
  int from,
  int at, {
  required Set<int> crater,
}) => [
  for (final j in _sides(at, land.size))
    if (land.inside[j] &&
        land.water[j] == Water.none &&
        !crater.contains(j) &&
        land.height[j] <= land.height[from] &&
        descent[j] >= descent[at])
      j,
];

/// Where the volcano is in its waking. Its name is written with the
/// volcano: not to be renamed.
enum VolcanoPhase {
  /// Asleep: only a thin smoke rises.
  quiet,

  /// The precursor: the smoke thickens a year or two before it erupts.
  smoking,

  /// Lava runs down from the crater.
  erupting,
}

/// The volcano began to smoke ([Volcano.wake]): the chronicle's line.
final class SmokeNote implements NatureNote {
  const SmokeNote();

  @override
  ChronicleEvent get event => ChronicleEvent.volcanoSmoke;

  @override
  Map<String, String> get args => const {};
}

/// What an eruption did, told when its lava stood and the fire it lit went
/// out: the chronicle's line.
final class EruptionNote implements NatureNote {
  const EruptionNote(this.trees, this.animals, [this.land = 0]);

  /// Trees burnt, under the lava and in the fire it lit.
  final int trees;

  /// Animals that died in the lava and in the fire.
  final int animals;

  /// Cells of new land the lava built where it met the sea; the chronicle
  /// tells it only when above 0.
  final int land;

  @override
  ChronicleEvent get event => ChronicleEvent.volcanoErupted;

  @override
  Map<String, String> get args => {
    'trees': '$trees',
    'animals': '$animals',
    if (land > 0) 'land': '$land',
  };

  @override
  bool operator ==(Object other) =>
      other is EruptionNote &&
      other.trees == trees &&
      other.animals == animals &&
      other.land == land;

  @override
  int get hashCode => Object.hash(trees, animals, land);

  @override
  String toString() =>
      'EruptionNote($trees trees, $animals animals, $land land)';
}

/// The ash of an eruption fell: the chronicle's line. The ash spreads out
/// of the crater as the eruption begins, but is told right after the
/// eruption ([EruptionNote]), on the same step, so the chronicle reads
/// smoke, eruption, ash.
final class AshNote implements NatureNote {
  const AshNote();

  @override
  ChronicleEvent get event => ChronicleEvent.ashFell;

  @override
  Map<String, String> get args => const {};
}

/// A tongue of lava on its way down: the cell it has come to and how many
/// cells it has run.
final class _Tongue {
  _Tongue(this.head, this.length);

  int head;
  int length;
}

/// The volcano of a world: asleep, it wakes ([wake]) and smokes a year or
/// two, then erupts. One to three tongues of lava run down from the rim of
/// its [crater] cell by cell ([downhill]), laying stone where they pass
/// ([Forest.coverWithLava]), on a stream they run down too and on its
/// [banks], and the first grown tree beside them catches fire
/// ([Fire.igniteAt]); a
/// cloud of ash spreads from the crater over a band of the land and settles
/// on each cell as it passes ([Forest.dropAsh]). When the tongues stand,
/// their fire is out and the cloud has settled, the eruption is told
/// ([EruptionNote]), then its ash ([AshNote]), and the volcano sleeps again;
/// its lava glows a while longer ([heat]), and animals flee it as they flee
/// smoke ([Fire.flee]).
///
/// A stream bed under the stone is no water, but the stream runs on under
/// the stone: above and below it the bed keeps its water; when the stone
/// is gone, the stream comes back over it. A tongue that comes to the sea builds land
/// there, a fan of a delta, land for good ([_delta]); a stream whose mouth
/// it covers runs on over it to the sea ([_runsOn]). The volcano changes
/// the land at the end of a step of nature on which its lava came to a bed
/// or to the sea ([settle]), and at the end of a year ([year]); the world
/// takes the new land ([takeLand]).
///
/// The crater, the beds of the streams and the ways down are read off the
/// land, the crater and the beds off the land as it was made, before lava
/// buried a bed or built land; the volcano writes only where it is in its
/// waking, the first water of the cells its lava changed and the cells of
/// sea it built on ([toJson]), and nothing while it sleeps cold with no bed
/// buried and no land built.
final class Volcano {
  Volcano._(
    this._land,
    this._first,
    this.crater,
    this._core,
    this._descent,
    this._outlets,
  ) : heat = Float64List(_land.size * _land.size) {
    final n = _land.size;
    if (crater.isNotEmpty) {
      var sx = 0.0, sy = 0.0;
      for (final i in crater) {
        sx += i % n;
        sy += i ~/ n;
      }
      _mx = sx / crater.length;
      _my = sy / crater.length;
    } else {
      _mx = _my = (n - 1) / 2;
    }
  }

  /// The volcano of [land], grown by the conditions [c], asleep and cold:
  /// its crater a lake where [c] has a crater lake.
  factory Volcano.start(WorldLand land, StartConditions c) =>
      Volcano._on(land, c, const {}, const {});

  /// The volcano of [land], grown by the conditions [c], asleep and cold,
  /// that remembers of the land what the volcano written by [toJson] as
  /// [json] did: the beds its lava buried and the sea it built into land.
  /// The rest of [json] is let go. For a nature grown anew on a land the
  /// volcano changed. Bad input may throw any error.
  factory Volcano.remembered(
    Map<String, Object?> json,
    WorldLand land,
    StartConditions c,
  ) {
    final cells = land.size * land.size;
    final was = json['was'] as List<Object?>? ?? const [];
    if (was.length.isOdd) {
      throw FormatException('was: odd length', was.length);
    }
    return Volcano._on(
      land,
      c,
      {
        for (var k = 0; k < was.length; k += 2)
          RangeError.checkValueInInterval(was[k]! as int, 0, cells - 1, 'was'):
              Water.values.byName(was[k + 1]! as String),
      },
      {
        for (final i in json['risen'] as List<Object?>? ?? const [])
          RangeError.checkValueInInterval(i! as int, 0, cells - 1, 'risen'),
      },
    );
  }

  /// The volcano of [land], cold and asleep, that remembers the first
  /// water of the cells of [was] and the sea of the cells of [risen]: its
  /// crater and the beds of its streams read off [land] with that water
  /// and that sea back, its ways down off [land].
  factory Volcano._on(
    WorldLand land,
    StartConditions c,
    Map<int, Water> was,
    Set<int> risen,
  ) {
    final first = was.isEmpty && risen.isEmpty
        ? land
        : land.changed(water: {...was, for (final i in risen) i: Water.sea});
    final crater = craterOf(first, lake: c.spec.water.of(c.water).craterLake);
    final rim = craterRim(first, crater);
    final core = craterCore(crater, rim);
    final steps = descent(land, core);
    final v = Volcano._(
      land,
      first,
      List.unmodifiable(crater),
      core,
      steps,
      outlets(rim, steps),
    );
    v._was.addAll(was);
    v._risen.addAll(risen);
    return v;
  }

  /// Reads the volcano written by [toJson] for the [land] grown by the
  /// conditions [c]; an empty [json] is the volcano asleep and cold. One
  /// written before lava buried beds remembers none, and one written
  /// before lava built land no land built. Bad input may throw any error.
  factory Volcano.fromJson(
    Map<String, Object?> json,
    WorldLand land,
    StartConditions c,
  ) {
    final v = Volcano.remembered(json, land, c);
    double seconds(String key) => (json[key] as num?)?.toDouble() ?? 0;
    v
      .._phase = VolcanoPhase.values.byName(
        json['phase'] as String? ?? VolcanoPhase.quiet.name,
      )
      .._smoke = seconds('smoke')
      .._lavaIn = seconds('lavaIn')
      .._trees = json['trees'] as int? ?? 0
      .._killed = json['killed'] as int? ?? 0
      .._landAdded = json['landAdded'] as int? ?? 0
      .._lit = json['lit'] as bool? ?? false
      .._told = json['told'] as bool? ?? false
      .._ashToTell = json['ashToTell'] as bool? ?? false
      .._ashWay = (json['ashWay'] as num?)?.toDouble();
    // An eruption written before its ash spread as a cloud has no front:
    // its ash fell as it began.
    if (json['ashFront'] case final num front) {
      final way = v._ashWay;
      if (way == null) throw const FormatException('ashFront without ashWay');
      if (v._phase != VolcanoPhase.erupting) {
        throw FormatException('ashFront while ${v._phase.name}');
      }
      v
        .._ashFront = front.toDouble()
        .._band = v._bandOf(way);
      while (v._ashNext < v._band.length &&
          v._distance(v._band[v._ashNext]) <= v._ashFront) {
        v._ashNext++;
      }
    }
    for (final t in json['tongues'] as List<Object?>? ?? const []) {
      final pair = t! as List<Object?>;
      v._tongues.add(_Tongue(pair[0]! as int, pair[1]! as int));
    }
    final hot = json['heat'] as List<Object?>? ?? const [];
    if (hot.length.isOdd) {
      throw FormatException('heat: odd length', hot.length);
    }
    for (var k = 0; k < hot.length; k += 2) {
      final i = hot[k]! as int;
      final h = (hot[k + 1]! as num).toDouble();
      if (!(h > 0) || !h.isFinite) throw FormatException('heat: $h', i);
      if (!(v.heat[i] > 0)) v._hot++;
      v.heat[i] = h;
    }
    return v;
  }

  /// Seconds between two steps of a tongue down the slope.
  static const _lavaStep = 0.4;

  /// The most cells a tongue runs.
  static const _longest = 40;

  /// Seconds fresh lava glows: about a year.
  static const _hotSeconds = Nature.secondsPerYear;

  /// Years the stone of a lava cell lies, the fewest and the most: a whole
  /// number drawn for each cell, every one as likely.
  static const stoneLeast = 8, stoneMost = 15;

  /// Years the ash of an eruption lies, the fewest and the most, drawn as
  /// the stone's.
  static const ashfallLeast = 2, ashfallMost = 4;

  /// How fast the cloud of ash spreads from the crater, in cells a second,
  /// on a map of any size: on the volcanic island of 104 cells it reaches
  /// the farthest cell of its band, 22 to 31 cells out, 27.7 in the middle,
  /// in 5.6 to 7.8 seconds; on a smaller map, nearer and sooner.
  static const ashSpeed = 4.0;

  /// Half the width of the band of ash, as an angle seen from the crater:
  /// the band takes a third of the way round, so about a third of the
  /// island, and lies on the forest below the bare cone. A sixth of the
  /// way round and a third of the way out, it lay on the cone alone in
  /// 112 eruptions of 122 measured.
  static const ashHalfAngle = math.pi / 3;

  /// The step of the land the animals leave as the volcano begins to
  /// smoke: the highest they walk on.
  static const _topRing = WorldLand.mountainFrom - 1;

  /// The most cells looked through for a lower place to send an animal to.
  static const _chaseCells = 400;

  /// The eight ways round a cell, in the order of the fire's.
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

  final WorldLand _land;

  /// The land as it was made: [_land] with the water of [_was] back, and
  /// the sea of [_risen].
  final WorldLand _first;

  /// The first water of each bed cell lava buried ([Water.none] there):
  /// the land as it was made is [_land] with it back.
  final _was = <int, Water>{};

  /// The cells of sea lava built into land ([_delta]), land for good. A
  /// fan often covers the mouth of the stream its tongue came down: the
  /// beds are read off the land as made, with this sea back, so that the
  /// stream keeps its mouth.
  /// Never in [_was]: the sea never comes back.
  final _risen = <int>{};

  /// The beds of the streams of the land as it was made.
  late final StreamBeds _beds = StreamBeds.of(_first);

  /// The land this volcano last made ([_reshape]); null while it made none.
  WorldLand? _made;

  /// Whether lava came to a bed on this step of nature ([settle]).
  bool _bedLaid = false;

  /// The cells of sea lava came to on this step of nature, in the order it
  /// came: land when the step is over ([settle]).
  final _rising = <int>[];

  /// Cells of land this eruption built at the sea ([_delta]).
  int _landAdded = 0;

  /// The cells of the crater ([craterOf]).
  final List<int> crater;

  /// The cells lava never runs over ([craterCore]).
  final Set<int> _core;

  /// The steps down from each cell ([descent]).
  final List<int> _descent;

  /// The cells of the rim tongues start from ([outlets]).
  final List<int> _outlets;

  /// The middle of the crater, in cells.
  late final double _mx, _my;

  /// Seconds the lava on each cell still glows; 0 where none does.
  final Float64List heat;

  /// How many cells glow.
  int _hot = 0;

  VolcanoPhase _phase = VolcanoPhase.quiet;

  /// Seconds of the precursor left.
  double _smoke = 0;

  /// Seconds until the tongues step down again.
  double _lavaIn = 0;

  /// The tongues still running.
  final _tongues = <_Tongue>[];

  /// Trees burnt and animals killed by this eruption.
  int _trees = 0, _killed = 0;

  /// Whether this eruption set the forest alight, and whether that fire's
  /// count is taken ([takeFire]).
  bool _lit = false, _told = false;

  /// Whether this eruption's ash fell and is still to be told ([AshNote]),
  /// after the eruption.
  bool _ashToTell = false;

  /// The way this eruption's ash spreads, an angle from the crater as
  /// `atan2` of the rows and the columns; null while it does not erupt, or
  /// where it was written before the ash spread as a cloud.
  double? _ashWay;

  /// How far the cloud of ash has come from the middle of the crater, in
  /// cells.
  double _ashFront = 0;

  /// The cells of the band of ash, by their distance from the middle of
  /// the crater, then by index: empty unless the cloud spreads. The first
  /// [_ashNext] of them are ashed.
  List<int> _band = const [];
  int _ashNext = 0;

  /// The cells whose lava came, cooled or was taken ([retake]), or whose
  /// ash fell, since [takeChanged] last gave them.
  final _changed = <int>{};

  /// The middle of the crater, in cells: the mean of the columns and of
  /// the rows of its cells; the middle of the map where it has none.
  ({double x, double y}) get middle => (x: _mx, y: _my);

  /// Where the volcano is in its waking.
  VolcanoPhase get phase => _phase;

  /// Whether the cloud of this eruption's ash still spreads: until it has
  /// come to the farthest cell of its band.
  bool get ashSpreads => _band.isNotEmpty;

  /// The way this eruption's ash spreads, as [_erupt] draws it: the angle
  /// from the crater's [middle], in cells, of `atan2(dy, dx)`. Kept while
  /// the volcano erupts, after the cloud has settled too; null otherwise,
  /// and in an eruption written before the ash spread as a cloud.
  double? get ashWay => _ashWay;

  /// How far the cloud of ash has come from the crater's [middle], in
  /// cells, while it spreads ([ashSpreads]); 0 otherwise.
  double get ashFront => ashSpreads ? _ashFront : 0;

  /// How far from the crater's [middle] the farthest cell of the band of
  /// ash lies, in cells, while the cloud spreads ([ashSpreads]); 0
  /// otherwise.
  double get ashReach => ashSpreads ? _distance(_band.last) : 0;

  /// Whether the fire this eruption lit is still to be counted
  /// ([takeFire]).
  bool get awaitsFire => _lit && !_told;

  /// Whether the volcano is awake or its lava glows anywhere.
  bool get active => _phase != VolcanoPhase.quiet || _hot > 0;

  /// The cells whose lava came, cooled or was taken, or whose ash fell,
  /// since the last call, as a picture of the land would show them.
  /// Forgets them.
  List<int> takeChanged() {
    final cells = List.of(_changed);
    _changed.clear();
    return cells;
  }

  /// The land as the volcano last changed it, not yet taken.
  WorldLand? _newLand;

  /// Whether cell [i] is a bed of a stream lava left dry: buried, or held
  /// by people where it was buried ([_reshape]); no water there
  /// now, its first water a stream, a spring or a hot spring. Its stone,
  /// if it lies there yet, is the forest's ([Forest.lava]).
  bool dryBed(int i) =>
      _isBed(_was[i] ?? Water.none) && _land.water[i] == Water.none;

  /// The new land, if the volcano changed it since the last call ([settle],
  /// [year]); null otherwise. Forgets it. The world asks after each step of
  /// nature and each year and goes on on the new land ([Nature.reland]).
  WorldLand? takeLand() {
    final land = _newLand;
    _newLand = null;
    return land;
  }

  /// Gives [land] to the next [takeLand], as the volcano does when its
  /// lava changes the land. Not written: the world takes it on the same
  /// tick.
  @visibleForTesting
  void landChanged(WorldLand land) => _newLand = land;

  /// The end of a step of nature: where lava came to a bed of a stream or
  /// to the sea on it, the volcano makes the land anew ([_reshape]). Draws
  /// nothing.
  void settle(Forest f, Pasture p, Wildlife w) {
    if (!_bedLaid && _rising.isEmpty) return;
    _bedLaid = false;
    _reshape(f, p, w);
  }

  /// The end of a year, after the forest's ([Forest.year]): where the stone
  /// of a buried bed or of the land built at a mouth is gone and people
  /// hold it no more, its stream comes back or runs on, and the volcano
  /// makes the land anew ([_reshape]). Draws nothing; nothing at all where
  /// no bed is buried and no land was built.
  void year(Forest f, Pasture p, Wildlife w) {
    if (_was.isEmpty && _risen.isEmpty) return;
    _reshape(f, p, w);
  }

  /// The volcano asleep wakes: it smokes for one to two years, drawn from
  /// [r], or none at all when [now], and then erupts. The animals of [w]
  /// on the highest step they walk on go down from it once, each to the
  /// nearest lower place it can stand on, not fenced in [p]. Returns the
  /// chronicle's line; null, drawing nothing, when the volcano is awake.
  SmokeNote? wake(Wildlife w, Pasture p, WorldRandom r, {bool now = false}) {
    if (_phase != VolcanoPhase.quiet) return null;
    _phase = VolcanoPhase.smoking;
    _smoke = now ? 0 : Nature.secondsPerYear * (1 + r.next());
    _chaseDown(w, p);
    return const SmokeNote();
  }

  /// One step of the volcano, [dt] seconds. The lava cools. Smoking, the
  /// precursor runs out and the volcano erupts: one to three tongues start
  /// from different cells of the rim, and a cloud of ash starts out of the
  /// crater. Erupting, the cloud comes [ashSpeed] cells a second farther,
  /// and its ash settles on the cells of its band it has come to
  /// ([_spread]); each tongue steps down a cell every [_lavaStep] seconds; it
  /// stands at water that stops lava ([stopsLava]), at glowing lava, where
  /// the way down ends, or [_longest] cells on. A fire they lit that went
  /// out with no tree burnt, its cells under the lava, is no longer theirs
  /// to await. When all stand, the fire they lit is counted and the cloud
  /// has settled, the eruption is told ([EruptionNote]), its ash right
  /// after ([AshNote]), and the volcano sleeps. While lava glows, the
  /// animals flee it, and those in it may die; when the last cools, and no
  /// fire burns, none flees any more. Draws from [r] nothing while the
  /// volcano sleeps cold.
  List<NatureNote> step(
    Forest f,
    Pasture p,
    Wildlife w,
    Fire fire,
    double dt,
    WorldRandom r,
  ) {
    final notes = <NatureNote>[];
    final wasHot = _hot > 0;
    var over = false;
    if (wasHot) _cool(dt);
    switch (_phase) {
      case VolcanoPhase.quiet:
        break;
      case VolcanoPhase.smoking:
        _smoke -= dt;
        if (_smoke <= 0) {
          _erupt(f, p, w, fire, r);
          _ashToTell = true;
        }
      case VolcanoPhase.erupting:
        _lavaIn -= dt;
        while (_lavaIn <= 0 && _tongues.isNotEmpty) {
          _lavaIn += _lavaStep;
          _runDown(f, p, w, fire, r);
        }
        if (ashSpreads) _spread(f, p, dt, r);
        // The fire went out untold: the lava took its burning cells before
        // a tree burnt out. It was no forest fire, so lava further down may
        // light another.
        if (awaitsFire && !fire.burning) {
          _trees += fire.burnt;
          _killed += fire.killed;
          _lit = false;
        }
        over = _tongues.isEmpty && !awaitsFire && !ashSpreads;
    }
    if (_hot > 0) {
      Fire.flee(
        w,
        p,
        dt,
        r,
        danger: (i) => heat[i] > 0,
        kill: (a) => _kill({a}, w),
      );
    } else if (wasHot && !fire.burning) {
      for (final a in w.all) {
        a.fleeing = false;
      }
    }
    // Told after the animals fled the lava: one that ran into it on this
    // step is counted too.
    if (over) {
      notes.add(EruptionNote(_trees, _killed, _landAdded));
      if (_ashToTell) notes.add(const AshNote());
      p.update(f);
      _phase = VolcanoPhase.quiet;
      _lavaIn = 0;
      _trees = _killed = _landAdded = 0;
      _lit = _told = _ashToTell = false;
      _ashWay = null;
    }
    return notes;
  }

  /// People take [cells]: the lava there glows no more, and the cells are
  /// told as changed ([takeChanged]). Where that was the last lava that
  /// glowed and no [fire] burns, the animals of [w] flee no more, as when
  /// the last cools ([step]). Draws nothing.
  void retake(List<int> cells, Wildlife w, Fire fire) {
    if (_hot == 0) return;
    for (final i in cells) {
      if (!(heat[i] > 0)) continue;
      heat[i] = 0;
      _hot--;
      _changed.add(i);
    }
    if (_hot == 0 && !fire.burning) {
      for (final a in w.all) {
        a.fleeing = false;
      }
    }
  }

  /// Takes the count of the fire this eruption lit, as it went out: its
  /// trees and animals are the eruption's. Nothing where no fire is
  /// awaited ([awaitsFire]).
  void takeFire(FireNote note) {
    if (!awaitsFire) return;
    _trees += note.trees;
    _killed += note.animals;
    _told = true;
  }

  /// Where the volcano is in its waking, its tongues, what this eruption
  /// did and has still to tell, the way of its ash and how far its cloud
  /// has come while it spreads, the lava that glows, the cells of land this
  /// eruption built, the first water of the cells its lava changed, cell
  /// and the name of the water by turns, and the cells of sea it built land
  /// on ([_risen]), in order; each only where there is any, so the volcano
  /// asleep and cold, with no bed buried and no land built, writes nothing.
  Map<String, Object?> toJson() => {
    if (_phase != VolcanoPhase.quiet) 'phase': _phase.name,
    if (_phase == VolcanoPhase.smoking) 'smoke': _smoke,
    if (_phase == VolcanoPhase.erupting) 'lavaIn': _lavaIn,
    if (_tongues.isNotEmpty)
      'tongues': [
        for (final t in _tongues) [t.head, t.length],
      ],
    if (_trees > 0) 'trees': _trees,
    if (_killed > 0) 'killed': _killed,
    if (_landAdded > 0) 'landAdded': _landAdded,
    if (_lit) 'lit': true,
    if (_told) 'told': true,
    if (_ashToTell) 'ashToTell': true,
    'ashWay': ?_ashWay,
    if (ashSpreads) 'ashFront': _ashFront,
    if (_hot > 0)
      'heat': [
        for (var i = 0; i < heat.length; i++)
          if (heat[i] > 0) ...[i, heat[i]],
      ],
    if (_was.isNotEmpty)
      'was': [
        for (final i in _was.keys.toList()..sort()) ...[i, _was[i]!.name],
      ],
    if (_risen.isNotEmpty) 'risen': _risen.toList()..sort(),
  };

  /// How far cell [i] lies from the middle of the crater, in cells.
  double _distance(int i) {
    final n = _land.size;
    final dx = i % n - _mx, dy = i ~/ n - _my;
    return math.sqrt(dx * dx + dy * dy);
  }

  void _cool(double dt) {
    for (var i = 0; i < heat.length; i++) {
      if (!(heat[i] > 0)) continue;
      heat[i] -= dt;
      if (heat[i] <= 0) {
        heat[i] = 0;
        _hot--;
        _changed.add(i);
      }
    }
  }

  /// The animals on [_topRing] go down: each to the nearest cell lower
  /// than it, by the cells feet can stand on, that is not fenced, in a
  /// hurry and scared, as an animal shies from a hunter. Draws nothing.
  void _chaseDown(Wildlife w, Pasture p) {
    final n = _land.size, walk = w.map.land;
    final below = <int, int?>{};
    int? lower(int from) {
      final seen = {from};
      final queue = [from];
      for (var k = 0; k < queue.length && k < _chaseCells; k++) {
        final a = queue[k];
        if (_land.height[a] < _topRing && !p.closed[a]) return a;
        for (final j in _sides(a, n)) {
          if (walk[j] && seen.add(j)) queue.add(j);
        }
      }
      return null;
    }

    for (final a in w.all) {
      if (a.hidden || a.leaving || a.gone) continue;
      final x = a.x.floor(), y = a.y.floor();
      if (x < 0 || y < 0 || x >= n || y >= n) continue;
      final i = y * n + x;
      if (_land.height[i] != _topRing || !walk[i]) continue;
      final to = below.putIfAbsent(i, () => lower(i));
      if (to == null) continue;
      final tx = to % n + 0.5, ty = to ~/ n + 0.5;
      a
        ..tx = tx
        ..ty = ty
        ..rest = 0
        ..hurry = true
        ..scared = 2
        ..home = (to % n, to ~/ n)
        ..axis = (tx - a.x).abs() > (ty - a.y).abs() ? StepAxis.x : StepAxis.y;
    }
  }

  /// The volcano erupts: one to three tongues, drawn from [r], start from
  /// different outlets of the rim, each laying lava on its first cell;
  /// then a cloud of ash starts out of the crater in a way drawn from [r],
  /// over the band of the dry land within [ashHalfAngle] of it, from the
  /// crater to the shore ([_bandOf]). Its ash falls as it spreads
  /// ([_spread]).
  void _erupt(Forest f, Pasture p, Wildlife w, Fire fire, WorldRandom r) {
    _phase = VolcanoPhase.erupting;
    _smoke = 0;
    _lavaIn = _lavaStep;
    final from = List.of(_outlets);
    final count = 1 + r.nextInt(3);
    for (var k = 0; k < count && from.isNotEmpty; k++) {
      final i = from.removeAt(r.nextInt(from.length));
      _tongues.add(_Tongue(i, 1));
      _pour(i, f, p, w, fire, r);
    }
    final way = r.next() * 2 * math.pi;
    _ashWay = way;
    _ashFront = 0;
    _ashNext = 0;
    _band = _bandOf(way);
  }

  /// The band of ash of an eruption whose cloud spreads in [way]: the dry
  /// cells within [ashHalfAngle] of it seen from the middle of the crater,
  /// and those at the middle itself, by their distance from it, then by
  /// index.
  List<int> _bandOf(double way) {
    final n = _land.size;
    final band = <(double, int)>[];
    for (var i = 0; i < n * n; i++) {
      if (!_dry(_land, i)) continue;
      final away = _distance(i);
      if (away > 0) {
        final off = math.atan2(i ~/ n - _my, i % n - _mx) - way;
        final turn = (off + math.pi) % (2 * math.pi) - math.pi;
        if (turn.abs() > ashHalfAngle) continue;
      }
      band.add((away, i));
    }
    band.sort((a, b) {
      final by = a.$1.compareTo(b.$1);
      return by != 0 ? by : a.$2.compareTo(b.$2);
    });
    return [for (final (_, i) in band) i];
  }

  /// The cloud of ash comes [ashSpeed] cells a second farther, [dt]
  /// seconds; on the cells of its band it has now come to, in the order of
  /// their index, its ash settles for years drawn from [r], their grass
  /// gone. Past the farthest, it has settled.
  void _spread(Forest f, Pasture p, double dt, WorldRandom r) {
    _ashFront += ashSpeed * dt;
    final from = _ashNext;
    while (_ashNext < _band.length && _distance(_band[_ashNext]) <= _ashFront) {
      _ashNext++;
    }
    if (_ashNext > from) {
      for (final i in _band.sublist(from, _ashNext)..sort()) {
        f.dropAsh(
          i,
          (ashfallLeast + r.nextInt(ashfallMost - ashfallLeast + 1)).toDouble(),
        );
        p.grass[i] = 0;
        _changed.add(i);
      }
      p.update(f);
    }
    if (_ashNext == _band.length) {
      _band = const [];
      _ashNext = 0;
      _ashFront = 0;
    }
  }

  /// Each tongue steps one cell down, or stands and is done. Lava is laid
  /// on the cell it comes to ([_pour]); on a stream, a spring or a hot
  /// spring it runs down, on its [banks] not yet hot too. A tongue that
  /// comes to the sea builds land there ([_delta]) and stands.
  void _runDown(Forest f, Pasture p, Wildlife w, Fire fire, WorldRandom r) {
    for (var k = 0; k < _tongues.length;) {
      final t = _tongues[k];
      final next = t.length >= _longest
          ? null
          : downhill(_land, _descent, t.head, r, crater: _core);
      if (next != null && _land.water[next] == Water.sea && !(heat[next] > 0)) {
        _delta(next, f, p, w, fire, r);
        _tongues.removeAt(k);
        continue;
      }
      if (next == null || stopsLava(_land.water[next]) || heat[next] > 0) {
        _tongues.removeAt(k);
        continue;
      }
      final from = t.head;
      t
        ..head = next
        ..length += 1;
      _pour(next, f, p, w, fire, r);
      if (_land.water[next] != Water.none) {
        for (final j in banks(_land, _descent, from, next, crater: _core)) {
          if (!(heat[j] > 0)) _pour(j, f, p, w, fire, r);
        }
      }
      k++;
    }
  }

  /// A tongue comes to the sea at cell [entry]: lava builds land there, a
  /// fan of a delta, and lies on it ([_pour]), land when the step of nature
  /// is over ([settle]). The fan is [entry] and the cells of sea round it,
  /// all of them `4 + r.nextInt(5)` cells, or as many as there are: within
  /// two steps by the sides of [entry] and of the land as it is, each with
  /// a side of the land or of a cell the fan took before it, the nearer to
  /// [entry] first, the smaller index on a tie. No cell of it is glowing,
  /// nor in the two rings of the edge of the map ([_offEdge]); where
  /// [entry] lies in them, the tongue builds nothing and draws nothing.
  void _delta(
    int entry,
    Forest f,
    Pasture p,
    Wildlife w,
    Fire fire,
    WorldRandom r,
  ) {
    if (!_offEdge(entry)) return;
    final count = 4 + r.nextInt(5);
    final n = _land.size, ex = entry % n, ey = entry ~/ n;
    final risen = _rising.toSet();
    bool old(int i) => _land.inside[i] && _land.water[i] != Water.sea;
    bool shore(int i) => _within2(i).any(old);
    int from(int i) => (i % n - ex).abs() + (i ~/ n - ey).abs();
    final near = [
      for (final i in _within2(entry))
        if (_land.water[i] == Water.sea &&
            !(heat[i] > 0) &&
            !risen.contains(i) &&
            _offEdge(i) &&
            shore(i))
          i,
    ]..sort((a, b) => from(a) != from(b) ? from(a) - from(b) : a - b);
    // Cells as far from [entry] are never side by side, and one is touched
    // only by cells a step nearer or farther: one pass sees each cell after
    // every nearer one it could hang on.
    final fan = <int>{};
    bool holds(int j) => fan.contains(j) || old(j) || risen.contains(j);
    for (final i in near) {
      if (fan.length == count) break;
      if (i == entry || _sides(i, n).any(holds)) fan.add(i);
    }
    for (final i in fan) {
      _rising.add(i);
      _pour(i, f, p, w, fire, r);
    }
    _landAdded += fan.length;
  }

  /// The cells of the map within two steps by the sides of [i], [i] among
  /// them, row by row.
  Iterable<int> _within2(int i) sync* {
    final n = _land.size, x = i % n, y = i ~/ n;
    for (var dy = -2; dy <= 2; dy++) {
      for (var dx = -2; dx <= 2; dx++) {
        final a = x + dx, b = y + dy;
        if (dx.abs() + dy.abs() > 2 || a < 0 || b < 0 || a >= n || b >= n) {
          continue;
        }
        yield b * n + a;
      }
    }
  }

  /// Whether land may rise at [i]: every cell within two steps by its sides
  /// is on the map and inside, so the sea keeps a ring two cells wide round
  /// the land.
  bool _offEdge(int i) {
    final n = _land.size, x = i % n, y = i ~/ n;
    if (x < 2 || y < 2 || x >= n - 2 || y >= n - 2) return false;
    return _within2(i).every((j) => _land.inside[j]);
  }

  /// Lava runs over cell [i]: its tree burns, counted; the animals on it
  /// die; it is stone for years drawn from [r], its grass gone and growing
  /// no more, and it glows [_hotSeconds]. Until this eruption has lit a
  /// fire, and while no fire burns, the first grown tree of the eight round
  /// it catches. A bed of a stream it buries ([settle]).
  void _pour(int i, Forest f, Pasture p, Wildlife w, Fire fire, WorldRandom r) {
    final n = _land.size, x = i % n, y = i ~/ n;
    if (_isBed(_first.water[i])) _bedLaid = true;
    if (f.tree[i] != null) {
      _trees++;
      w.tally.burntTrees++;
    }
    Set<Creature>? dead;
    for (final a in w.all) {
      if (!a.hidden && a.x.floor() == x && a.y.floor() == y) {
        (dead ??= {}).add(a);
      }
    }
    if (dead != null) _kill(dead, w);
    f.coverWithLava(
      i,
      (stoneLeast + r.nextInt(stoneMost - stoneLeast + 1)).toDouble(),
    );
    p
      ..grass[i] = 0
      ..grassMax[i] = 0;
    if (!(heat[i] > 0)) _hot++;
    heat[i] = _hotSeconds;
    _changed.add(i);
    if (_lit || fire.burning) return;
    for (final (dx, dy) in _eight) {
      final a = x + dx, b = y + dy;
      if (a < 0 || b < 0 || a >= n || b >= n) continue;
      final j = b * n + a;
      if (!f.adult(j)) continue;
      fire.igniteAt(j, f, w, r, cause: FireCause.volcano);
      _lit = fire.burning;
      break;
    }
  }

  static bool _isBed(Water w) =>
      w == Water.stream || w == Water.spring || w == Water.hotSpring;

  /// Makes the land anew from the stone on the beds of its streams: a cell
  /// of a bed under lava ([Forest.lava]) is buried, no water, and so is one
  /// people hold ([Pasture.closed], [Forest.taken]) while they hold it,
  /// though the field or the fence took its stone. The stream runs on
  /// under them: every other cell has its first water. The sea lava came
  /// to on this step is land, meadow ([Ground.meadow]), for good
  /// ([_risen]), and a stream whose mouth the land built covers runs on
  /// over it to the sea ([_runsOn]). Where that is not the land as it is,
  /// the volcano gives the new land to [takeLand], remembering the first
  /// water of every cell whose water is not that ([_was]): on a cell
  /// water comes to, the forest drowns ([Forest.drown]), the grass is
  /// gone and the animals step off to the nearest cell of their own piece
  /// of land still dry ([Wildlife.stepOff]). Draws nothing.
  void _reshape(Forest f, Pasture p, Wildlife w) {
    final now = _made ?? _land;
    final beds = _beds;
    // A bed cell people hold is buried while they hold it: no stream comes
    // back into a field or a fence.
    final want = <int, Water>{
      for (final i in beds.cells)
        if (f.lava[i] > 0 || p.closed[i] || f.taken[i]) i: Water.none,
    };
    Water first(int i) => _was[i] ?? now.water[i];
    final change = <int, Water>{};
    for (final i in {...want.keys, ..._was.keys}.toList()..sort()) {
      final was = first(i);
      final to = want[i] ?? was;
      if (to != now.water[i]) change[i] = to;
      if (to == was) {
        _was.remove(i);
      } else {
        _was[i] = was;
      }
    }
    // The sea lava came to is land for good, meadow at the height of the
    // sea: never in [_was], it never goes back.
    final risen = {for (final i in _rising) i: Water.none};
    _rising.clear();
    _risen.addAll(risen.keys);
    // The streams run on over the land built at their mouths.
    final runs = _runsOn(now, risen.keys.toSet());
    for (final i in _risen) {
      if (risen.containsKey(i)) continue;
      final to =
          runs.contains(i) &&
              f.lava[i] == 0 &&
              !(heat[i] > 0) &&
              !p.closed[i] &&
              !f.taken[i]
          ? Water.stream
          : Water.none;
      if (to != now.water[i]) change[i] = to;
    }
    if (change.isEmpty && risen.isEmpty) return;
    final wet = <int>{};
    for (final MapEntry(key: i, value: to) in change.entries) {
      _changed.add(i);
      if (now.water[i] != Water.none || to == Water.none) continue;
      f.drown(i);
      p.grass[i] = 0;
      wet.add(i);
    }
    if (wet.isNotEmpty) w.stepOff(wet);
    _newLand = _made = now.changed(
      water: {...change, ...risen},
      ground: {for (final i in risen.keys) i: Ground.meadow},
    );
  }

  /// The cells of the land built at the sea ([_risen]) the streams run on
  /// over to the sea: from each mouth of a bed that runs to the sea as the
  /// land was made, with no side of sea left on [now] with [rising] land,
  /// buried or not, the fewest steps by the sides
  /// over the land built to a cell with a side of sea; of such cells the
  /// smaller index, and on the way each cell came to first from the cells
  /// a step nearer the mouth in order of index. A cell of the way under
  /// stone, glowing or held by people shows no water: the stream runs under
  /// it ([_reshape]).
  Set<int> _runsOn(WorldLand now, Set<int> rising) {
    final n = now.size, runs = <int>{};
    if (_risen.isEmpty) return runs;
    bool sea(int i) => now.water[i] == Water.sea && !rising.contains(i);
    for (final m in _beds.cells) {
      if (!_sides(m, n).any((j) => _first.water[j] == Water.sea)) continue;
      if (_sides(m, n).any(sea)) continue;
      final from = <int, int>{};
      var level = [m];
      int? end;
      while (level.isNotEmpty && end == null) {
        final next = <int>[];
        for (final c in level) {
          for (final j in _sides(c, n)) {
            if (j == m || !_risen.contains(j) || from.containsKey(j)) continue;
            from[j] = c;
            next.add(j);
          }
        }
        next.sort();
        for (final j in next) {
          if (_sides(j, n).any(sea)) {
            end = j;
            break;
          }
        }
        level = next;
      }
      for (var c = end; c != null && c != m; c = from[c]) {
        runs.add(c);
      }
    }
    return runs;
  }

  /// Takes the animals [dead] in the lava out of the world, counting them
  /// for this eruption while it lasts.
  void _kill(Set<Creature> dead, Wildlife w) {
    if (_phase != VolcanoPhase.quiet) _killed += dead.length;
    w.tally.burntAnimals += dead.length;
    w.remove(dead);
  }
}
