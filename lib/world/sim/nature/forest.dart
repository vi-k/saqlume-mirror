import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../land/woods.dart';
import '../preset.dart';
import '../start_conditions.dart';
import '../world_land.dart';
import '../world_random.dart';
import 'nature_map.dart';
import 'nature_specs.dart';
import 'nature_tally.dart';
import 'trunks.dart';

/// What became of a grove of the start forest.
enum GroveState {
  /// Trees stand on it, or a living tree can still sow it.
  standing,

  /// Not a tree of it is left, and no living tree can sow it: lost for good.
  lost,

  /// People took the whole of it; given back, it stands again.
  taken,
}

/// A grove of the start forest: at least [Forest.groveCells] wooded cells
/// joined side to side or corner to corner.
final class Grove {
  Grove(List<int> cells, {required this.wet, this._state = GroveState.standing})
    : cells = List.unmodifiable(cells);

  /// Reads a grove written by [toJson].
  factory Grove.fromJson(Map<String, Object?> json) => Grove(
    [for (final v in json['cells']! as List<Object?>) v! as int],
    wet: json['wet']! as bool,
    state: GroveState.values.byName(json['state']! as String),
  );

  /// The cells of the grove, in the order the walk over it found them.
  final List<int> cells;

  /// Whether the grove stands by the water: a cell of it at most two steps
  /// from water, fresh or sea.
  final bool wet;

  GroveState _state;

  /// Whether the grove stands, people took it, or it is lost; only the
  /// forest changes it.
  GroveState get state => _state;

  Map<String, Object?> toJson() => {
    'cells': cells,
    'wet': wet,
    'state': state.name,
  };
}

/// The trees of a world's nature: each lives, ages, dies and stands dead a
/// few years, and seeds the free ground round it; the forest keeps, place by
/// place, as thick as it stood when the world was made.
///
/// Every list holds one entry per cell, in the order of [WorldLand]'s lists.
/// [tree], [age], [dead], [deadKind], [ash] and [burn] are the forest's
/// state as it stands, and the fire changes them; the land people hold,
/// [taken], changes only through [retake] and [giveBack].
///
/// Scrub and reeds live by the same rules as the trees, each species to its
/// own [Tree.lifeYears]; a seed takes only on its species' own ground (see
/// [wild]). Scrub, reeds, the trees of the shore ([Tree.byWater]) and the
/// trees that live at most 40 years hold the cells creation set them on:
/// no other species takes such a cell, and on it, free, they sprout again
/// from their roots. A line along a bank or a levee, or a short-lived tree
/// under taller ones, cannot seed itself back fast enough, and so keeps
/// creation's pattern this way. A fire that burns the cell down, or people
/// taking it for a field, kill the roots: from then on the cell sprouts
/// no more, and where the ground is the mix's, it is any species' that
/// seeds it (`docs/records/2026-10-29-lost-roots-report.md`). The date
/// palm, the acacia and the fig a fire burns down sprout again from their
/// stumps ([_resprouts]): an oasis burnt to the last tree has no other
/// to sow it (`docs/records/2026-11-01-desert-fire-report.md`). Berries
/// without a tree are not the forest's.
final class Forest {
  Forest._(this._ground)
    : tree = List.filled(_ground.cells, null),
      age = Float64List(_ground.cells),
      dead = Float64List(_ground.cells),
      deadKind = List.filled(_ground.cells, null),
      ash = Float64List(_ground.cells),
      lava = Float64List(_ground.cells),
      ashfall = Float64List(_ground.cells),
      burn = Float64List(_ground.cells),
      _taken = List.filled(_ground.cells, false),
      _unrooted = List.filled(_ground.cells, false),
      _stump = List.filled(_ground.cells, null),
      _startWood = List.filled(_ground.cells, false);

  /// Grows the start forest on [land], grown by the conditions [c]: two
  /// centuries of the trees alone on the land creation gave them, before
  /// any animal comes.
  ///
  /// Every tree of creation stands with an age drawn as often as trees of
  /// its species live to it. The trees live two centuries, seeding only the
  /// cells they were given; every twenty years, as their gaps eat into the
  /// share, the forest takes as many cells of free [wild] ground nearest it
  /// as creation's trees of the mix outnumber its wooded cells, each cell
  /// the species of its nearest tree. What stands wooded then is the start
  /// wood each place remembers, and its pieces of at least [groveCells]
  /// cells are the [groves].
  ///
  /// This differs on purpose from the design's step 3, one top-up to the
  /// share squared over the cover after a century: creation's small forests
  /// are scattered, mostly die out in that century, and the one top-up then
  /// grew them several times over; topping up the shortfall as it shows
  /// keeps the start at creation's share.
  factory Forest.start(
    WorldLand land,
    StartConditions c,
    NatureMap map,
    WorldRandom random,
  ) {
    final forest = Forest._(_Ground.of(land, c, map));
    forest._growStart(land, random);
    return forest;
  }

  /// Reads a forest written by [toJson] for the [land] grown by the
  /// conditions [c], with its nature [map]; throws [FormatException] on a
  /// list of the wrong length, a cell off the map, cells out of their
  /// order or written twice, a grove's cell off the map, or a number that
  /// is not finite.
  factory Forest.fromJson(
    Map<String, Object?> json,
    WorldLand land,
    StartConditions c,
    NatureMap map,
  ) {
    final forest = Forest._(_Ground.of(land, c, map));
    final cells = forest._ground.cells;
    List<Object?> list(String key) {
      final v = json[key]! as List<Object?>;
      if (v.length != cells) {
        throw FormatException('$key: not $cells cells', v.length);
      }
      return v;
    }

    // Cells written in their order, each once: the cell after [last].
    int cell(String key, Object? v, int last) {
      final i = v! as int;
      if (i < 0 || i >= cells) {
        throw FormatException('$key: cell off the map', i);
      }
      if (i <= last) throw FormatException('$key: cell out of order', i);
      return i;
    }

    double finite(String key, Object? v) {
      final x = (v! as num).toDouble();
      if (!x.isFinite) throw FormatException('$key: not finite', x);
      return x;
    }

    // Written only where not 0: each cell, then its value.
    void sparse(String key, Float64List into) {
      final v = json[key]! as List<Object?>;
      if (v.length.isOdd) throw FormatException('$key: odd length', v.length);
      var last = -1;
      for (var k = 0; k < v.length; k += 2) {
        final i = last = cell(key, v[k], last);
        into[i] = finite(key, v[k + 1]);
      }
    }

    void trees(String key, List<Tree?> into) {
      final v = list(key);
      for (var i = 0; i < cells; i++) {
        into[i] = v[i] == null ? null : Tree.values.byName(v[i]! as String);
      }
    }

    void marks(String key, List<bool> into) {
      var last = -1;
      for (final v in json[key]! as List<Object?>) {
        into[last = cell(key, v, last)] = true;
      }
    }

    trees('tree', forest.tree);
    // Written for the cells with a tree only, in their order.
    final ages = json['age']! as List<Object?>;
    var k = 0;
    for (var i = 0; i < cells; i++) {
      if (forest.tree[i] == null) continue;
      if (k == ages.length) throw FormatException('age: too few', k);
      forest.age[i] = finite('age', ages[k++]);
    }
    if (k != ages.length) throw FormatException('age: too many', ages.length);
    sparse('dead', forest.dead);
    trees('deadKind', forest.deadKind);
    sparse('ash', forest.ash);
    if (json['lava'] != null) sparse('lava', forest.lava);
    if (json['ashfall'] != null) sparse('ashfall', forest.ashfall);
    sparse('burn', forest.burn);
    marks('taken', forest._taken);
    // A forest written before fire and fields killed roots has all of them.
    if (json['unrooted'] != null) marks('unrooted', forest._unrooted);
    // A forest written before stumps sprouted has none.
    if (json['stump'] case final List<Object?> v) {
      if (v.length.isOdd) throw FormatException('stump: odd length', v.length);
      var last = -1;
      for (var k = 0; k < v.length; k += 2) {
        final i = last = cell('stump', v[k], last);
        final name = v[k + 1];
        final t = Tree.values.where((t) => t.name == name).firstOrNull;
        if (t == null || !_resprouts(t)) {
          throw FormatException('stump: no such species', name);
        }
        forest._stump[i] = t;
      }
    }
    marks('startWood', forest._startWood);
    forest._groves.addAll([
      for (final g in json['groves']! as List<Object?>)
        Grove.fromJson(g! as Map<String, Object?>),
    ]);
    for (final g in forest._groves) {
      for (final i in g.cells) {
        if (i < 0 || i >= cells) {
          throw FormatException('groves: cell off the map', i);
        }
      }
    }
    forest._rebase();
    return forest;
  }

  /// How many cells each way the measure of the forest round a place
  /// reaches: an 11 by 11 square.
  static const near = 5;

  /// The farthest a seed flies from its tree, in cells.
  static const seedFlight = 12;

  /// The fewest cells of start wood that make a grove.
  static const groveCells = 6;

  /// The part of its grown age from which a tree of the mix counts as
  /// forest: young trees already make a wood, only seedlings stand in the
  /// grass.
  static const woodedFrom = 0.3;

  /// Years the start forest lives before any animal comes.
  static const _startYears = 200;

  /// Every so many years of the start, the forest takes as much free
  /// ground as its gaps cover.
  static const _topUpYears = 20;

  /// A year's odds that a seed falls on a free cell, per grown tree beside
  /// it, and at most.
  static const _seed = 0.012;
  static const _seedCap = 0.08;

  /// A year's odds that a free cell where creation stood a tree that holds
  /// its ground ([_rooted]) sprouts it again from its roots.
  static const _sprout = 0.3;

  /// A year's odds that a free cell with a stump ([_resprouts]) sprouts
  /// from it.
  static const _resprout = 0.3;

  /// The longest life of a tree that holds its ground, in years.
  static const _rootLife = 40;

  /// A year's odds that a grown tree drops a seed far away.
  static const _farSeed = 0.012;

  /// How fast grazing kills seedlings: `1 - e^(-kill * graze)`.
  static const _kill = 3.0;

  /// How much thicker than at the start the forest round a place may stand
  /// before grown trees there sicken.
  static const _sickFrom = 1.05;

  /// How sharply seeds take where less wood stands than at the start.
  static const _boostPow = 8;

  final _Ground _ground;

  /// The tree on each cell; null where none stands.
  final List<Tree?> tree;

  /// The age of the tree on each cell, in years; 0 where none stands.
  final Float64List age;

  /// Years the dead trunk on each cell still stands; 0 where none does.
  final Float64List dead;

  /// The species of the last tree that died on each cell.
  final List<Tree?> deadKind;

  /// Years the ash of a fire still lies on each cell.
  final Float64List ash;

  /// Years the stone of cooled lava still lies on each cell: nothing grows
  /// there and no seed takes.
  final Float64List lava;

  /// Years the ash of an eruption still lies on each cell: it kills the
  /// young trees it falls on, spares the grown, and keeps seeds and grass
  /// off; no young tree takes the place of a grown one dying under it.
  final Float64List ashfall;

  /// Seconds the fire on each cell still burns.
  final Float64List burn;

  final List<bool> _taken;

  /// Whether people hold each cell: no tree grows there.
  late final List<bool> taken = UnmodifiableListView(_taken);

  /// Whether a fire or people killed the roots on each cell ([burnDown],
  /// [retake]): a tree that holds its ground ([_rooted]) holds it no more.
  final List<bool> _unrooted;

  /// The species a fire burnt down on each cell that sprouts again from
  /// its stump ([_resprouts]), until the sprout grows into the forest
  /// ([woodedFrom]); null elsewhere. Grazed off, it sprouts again.
  final List<Tree?> _stump;

  final List<bool> _startWood;

  /// Whether each cell stood wooded when the world was made.
  late final List<bool> startWood = UnmodifiableListView(_startWood);

  final _groves = <Grove>[];

  /// The groves of the start forest, in the order of their first cell.
  late final List<Grove> groves = UnmodifiableListView(_groves);

  /// The ground the forest may stand on, people's land aside: the land
  /// creation lets trees stand on, but the cores of the first meadows and,
  /// in the steppe and the desert, all but two steps round the water, and
  /// the cells of creation's scrub and reeds outside the mix.
  /// The trees of the preset's mix seed only here; scrub, reeds and trees
  /// creation set elsewhere seed only on the cells creation gave their
  /// species.
  List<bool> get wild => _ground.wild;

  /// How much start wood, people's land left out, stood within [near]
  /// cells of each place; null until the start forest is grown.
  Int32List? _base;

  /// Reused by [_grownAround].
  final _around = <Tree>[];

  /// The spots of [Trunks.spots] where a trunk stands on cell [i], as
  /// bits ([Trunks.of]): those of the trees the map draws there, a living
  /// tree from its first year on, a dead one while it stands, a burning one
  /// until it burns out; 0 where none stands.
  int trunks(int i) {
    final t = tree[i];
    final standing = t != null
        ? (age[i] > 0 ? t : null)
        : dead[i] > 0
        ? deadKind[i]
        : null;
    if (standing == null) return 0;
    return standing == _ground.made[i]
        ? _ground.madeTrunks[i]
        : Trunks.of(standing, null, 0, i);
  }

  /// Whether a grown tree stands on cell [i].
  bool adult(int i) {
    final t = tree[i];
    return t != null && age[i] >= t.growYears;
  }

  /// Whether forest stands on cell [i]: a tree of the preset's mix at
  /// least [woodedFrom] of its grown age.
  bool wooded(int i) {
    final t = tree[i];
    return t != null &&
        _ground.inMix[t.index] &&
        age[i] >= t.growYears * woodedFrom;
  }

  /// The share of the forest, in percent: [wooded] cells to the land
  /// without rock.
  double share() {
    if (_ground.soilCount == 0) return 0;
    var wood = 0;
    for (var i = 0; i < _ground.cells; i++) {
      if (_ground.soil[i] && wooded(i)) wood++;
    }
    return 100 * wood / _ground.soilCount;
  }

  /// One year of the trees: they grow, age out and seed the free ground;
  /// seedlings die where grazers ate the cell, by [graze]. Then the groves
  /// nothing can sow any more are lost; returns them.
  List<Grove> year(WorldRandom random, Float64List graze, NatureTally tally) {
    _grow(random, graze, null, tally);
    return _loseGroves();
  }

  /// People take [cells]: what stood, burnt or lay there is gone, nothing
  /// grows there, and the forest there leaves the measure, so no other
  /// place makes up for it. A [field] kills the roots there too
  /// ([_unroot]); a fence round the water does not.
  void retake(List<int> cells, {bool field = true}) {
    for (final i in cells) {
      _taken[i] = true;
      if (field) _unroot(i);
      _stump[i] = null;
      tree[i] = null;
      age[i] = 0;
      dead[i] = 0;
      ash[i] = 0;
      lava[i] = 0;
      ashfall[i] = 0;
      burn[i] = 0;
    }
    _rebase();
  }

  /// A fire burns cell [i] down: its tree is gone, [ashYears] of ash lie
  /// there, and the roots a tree that holds its ground ([_rooted]) keeps
  /// in it are dead. A tree that sprouts from its stump ([_resprouts])
  /// leaves it.
  void burnDown(int i, double ashYears) {
    if (tree[i] case final t? when _resprouts(t)) _stump[i] = t;
    tree[i] = null;
    age[i] = 0;
    dead[i] = 0;
    ash[i] = ashYears;
    _unroot(i);
  }

  /// Lava runs over cell [i] and sets to stone for [years]: the tree, the
  /// standing dead, the ash of a fire and the roots are gone.
  void coverWithLava(int i, double years) {
    tree[i] = null;
    age[i] = 0;
    dead[i] = 0;
    ash[i] = 0;
    burn[i] = 0;
    _unroot(i);
    _stump[i] = null;
    lava[i] = years;
  }

  /// Water comes to cell [i]: the tree, the standing dead, the ash of a
  /// fire and the roots are gone, as under lava ([coverWithLava]), and no
  /// stone is laid.
  void drown(int i) {
    tree[i] = null;
    age[i] = 0;
    dead[i] = 0;
    ash[i] = 0;
    burn[i] = 0;
    _unroot(i);
    _stump[i] = null;
  }

  /// An eruption's ash falls on cell [i] for [years]: a young tree (younger
  /// than [woodedFrom] of its growing years) dies, a grown one stands. A
  /// layer already lying keeps the longer of the two.
  void dropAsh(int i, double years) {
    final t = tree[i];
    if (t != null && age[i] < t.growYears * woodedFrom) {
      tree[i] = null;
      age[i] = 0;
    }
    ashfall[i] = math.max(ashfall[i], years);
  }

  /// Kills the roots on cell [i], where creation set a tree that holds its
  /// ground ([_rooted]); other cells have none to kill.
  void _unroot(int i) {
    final root = _ground.made[i];
    if (root != null && _rooted(root)) _unrooted[i] = true;
  }

  /// People give [cells] back: the forest may seed them again, they count
  /// in the measure again, and a grove people took stands again.
  void giveBack(List<int> cells) {
    for (final i in cells) {
      _taken[i] = false;
    }
    for (final g in _groves) {
      if (g.state == GroveState.taken && g.cells.any((i) => !_taken[i])) {
        g._state = GroveState.standing;
      }
    }
    _rebase();
  }

  /// The forest as it stands. The [age] of the cells with a tree only, and
  /// [dead], [ash] and [burn] only where not 0, cell and value by turns:
  /// everywhere else they are 0, and most cells have none of them. [lava]
  /// and [ashfall] the same, and their keys only when a cell has any.
  Map<String, Object?> toJson() => {
    'tree': [for (final t in tree) t?.name],
    'age': [
      for (var i = 0; i < _ground.cells; i++)
        if (tree[i] != null) age[i],
    ],
    'dead': _sparse(dead),
    'deadKind': [for (final t in deadKind) t?.name],
    'ash': _sparse(ash),
    if (lava.any((y) => y != 0)) 'lava': _sparse(lava),
    if (ashfall.any((y) => y != 0)) 'ashfall': _sparse(ashfall),
    'burn': _sparse(burn),
    'taken': [
      for (var i = 0; i < _ground.cells; i++)
        if (_taken[i]) i,
    ],
    // Only once roots died: a forest without dead roots writes as before.
    if (_unrooted.contains(true))
      'unrooted': [
        for (var i = 0; i < _ground.cells; i++)
          if (_unrooted[i]) i,
      ],
    // Only once a fire left stumps: a forest without writes as before.
    if (_stump.any((t) => t != null))
      'stump': [
        for (var i = 0; i < _ground.cells; i++)
          if (_stump[i] case final t?) ...[i, t.name],
      ],
    'startWood': [
      for (var i = 0; i < _ground.cells; i++)
        if (_startWood[i]) i,
    ],
    'groves': [for (final g in _groves) g.toJson()],
  };

  /// The cells of [values] that are not 0, each followed by its value.
  static List<num> _sparse(Float64List values) => [
    for (var i = 0; i < values.length; i++)
      if (values[i] != 0) ...[i, values[i]],
  ];

  void _growStart(WorldLand land, WorldRandom random) {
    final cells = _ground.cells;
    final room = List.filled(cells, false);
    var want = 0;
    for (var i = 0; i < cells; i++) {
      final t = land.tree[i];
      if (t == null) continue;
      tree[i] = t;
      age[i] = _ageOf(t, random);
      room[i] = true;
      if (_ground.inMix[t.index]) want++;
    }
    final graze = Float64List(cells);
    for (var y = 1; y <= _startYears; y++) {
      _grow(random, graze, room, null);
      if (y % _topUpYears != 0 || y == _startYears) continue;
      var cover = 0;
      for (var i = 0; i < cells; i++) {
        if (room[i] && wooded(i)) cover++;
      }
      _topUp(random, room, want - cover);
    }

    for (var i = 0; i < cells; i++) {
      _startWood[i] = wooded(i);
    }
    _rebase();
    _findGroves();
  }

  /// Plants [count] free cells of [wild] ground outside [room] nearest the
  /// standing trees of the mix, each with the species of its nearest tree
  /// where that species takes there, and adds them to [room].
  void _topUp(WorldRandom random, List<bool> room, int count) {
    if (count <= 0) return;
    final cells = _ground.cells;
    final steps = Int32List(cells)..fillRange(0, cells, -1);
    final from = List<Tree?>.filled(cells, null);
    final queue = <int>[];
    for (var i = 0; i < cells; i++) {
      final t = tree[i];
      if (t != null && _ground.inMix[t.index]) {
        steps[i] = 0;
        from[i] = t;
        queue.add(i);
      }
    }
    final land = _ground.map.land;
    for (var h = 0; h < queue.length; h++) {
      final i = queue[h];
      for (final j in _ground.aroundOf(i)) {
        if (land[j] && steps[j] < 0) {
          steps[j] = steps[i] + 1;
          from[j] = from[i];
          queue.add(j);
        }
      }
    }
    final free = [
      for (var i = 0; i < cells; i++)
        if (steps[i] > 0 && _ground.wild[i] && !room[i] && tree[i] == null) i,
    ]..sort((a, b) => steps[a] != steps[b] ? steps[a] - steps[b] : a - b);
    var left = count;
    for (final i in free) {
      if (left == 0) break;
      final t = from[i]!;
      if (!_takes(t, i)) continue;
      tree[i] = t;
      age[i] = _ageOf(t, random);
      room[i] = true;
      left--;
    }
  }

  /// Finds the [groves]: pieces of start wood, corners too, of at least
  /// [groveCells] cells, in the order of their first cell.
  void _findGroves() {
    final seen = List.filled(_ground.cells, false);
    final water = _ground.map.waterSteps;
    for (var i = 0; i < _ground.cells; i++) {
      if (!_startWood[i] || seen[i]) continue;
      seen[i] = true;
      final queue = [i];
      for (var h = 0; h < queue.length; h++) {
        for (final k in _ground.aroundOf(queue[h])) {
          if (_startWood[k] && !seen[k]) {
            seen[k] = true;
            queue.add(k);
          }
        }
      }
      if (queue.length >= groveCells) {
        _groves.add(Grove(queue, wet: queue.any((j) => water[j] <= 2)));
      }
    }
  }

  /// One year of the trees, seeding only the cells [room] lets in where it
  /// is given; counts the sick trees in [tally] where it is given.
  ///
  /// More wood round a place than it was made with: grown trees there
  /// sicken; less: seeds take better, and sharply so, since no other place
  /// makes up for it. Where no wood stood, a lone tree already crowds.
  /// Before the measure is made, every place is as it was.
  void _grow(
    WorldRandom r,
    Float64List graze,
    List<bool>? room,
    NatureTally? tally,
  ) {
    final base = _base;
    final now = base == null ? null : _nearSum(wooded);
    double crowd(int i) =>
        base == null ? 1 : now![i] / math.max(0.25, base[i].toDouble());
    double sickOdds(int i) => math.max(0, crowd(i) - _sickFrom) * 0.2;
    double boost(int i) =>
        math.min(4, math.max(0.25, math.pow(crowd(i), -_boostPow).toDouble()));

    final cells = _ground.cells;
    for (var i = 0; i < cells; i++) {
      if (ash[i] > 0) ash[i] = math.max(0, ash[i] - 1);
      if (lava[i] > 0) lava[i] = math.max(0, lava[i] - 1);
      if (ashfall[i] > 0) ashfall[i] = math.max(0, ashfall[i] - 1);
      if (dead[i] > 0) dead[i] = math.max(0, dead[i] - 1);
      final t = tree[i];
      if (t == null) continue;
      age[i] += 1;
      // An old tree dies more likely each year and stands dead a few years.
      final grown = age[i] >= t.growYears;
      final ill = grown && r.next() < sickOdds(i);
      if (ill || r.next() < _dieOdds(t, age[i])) {
        dead[i] = _between(r, 3, 8) * (_bush(t) ? 0.4 : 1);
        deadKind[i] = t;
        tree[i] = null;
        age[i] = 0;
        if (ill && tally != null) {
          tally.sickTrees++;
          tally.thisYear.sickTrees++;
        }
        // Under a closed canopy young trees already wait for the light:
        // one of them takes the place of a grown tree, unless the ash of an
        // eruption killed them. A young one that dies leaves it to seeds.
        final near = grown ? _grownAround(i) : const <Tree>[];
        if (ashfall[i] <= 0 && near.length >= 4 && r.next() < near.length / 8) {
          final k = near[r.nextInt(near.length)];
          if (_takes(k, i)) {
            tree[i] = k;
            age[i] = k.growYears * _between(r, 0.05, 0.2);
            dead[i] = 0;
          }
        }
        continue;
      }
      if (age[i] < t.growYears * woodedFrom &&
          r.next() > math.exp(-graze[i] * _kill)) {
        tree[i] = null;
        age[i] = 0;
      } else if (_stump[i] != null && age[i] >= t.growYears * woodedFrom) {
        _stump[i] = null;
      }
    }

    final seeds = <(int, Tree)>[];
    bool free(int i) =>
        (_ground.wild[i] || _ground.own[i] != null) &&
        !_taken[i] &&
        (room == null || room[i]) &&
        tree[i] == null &&
        ash[i] <= 0 &&
        lava[i] <= 0 &&
        ashfall[i] <= 0 &&
        dead[i] <= 0;
    for (var i = 0; i < cells; i++) {
      if (!free(i)) continue;
      // A stump holds its cell: it sprouts, or nothing takes it this year.
      // It is the tree that stood there, whatever a seed of it would need.
      if (_stump[i] case final t?) {
        if (r.next() < _resprout) seeds.add((i, t));
        continue;
      }
      // Scrub, reeds, the trees of the shore and the short-lived trees
      // outlive their stems in their roots: they come back where creation
      // set them.
      final root = _ground.made[i];
      if (root != null &&
          _rooted(root) &&
          !_unrooted[i] &&
          r.next() < _sprout) {
        seeds.add((i, root));
        continue;
      }
      final near = _grownAround(i);
      if (near.isEmpty) continue;
      final b = boost(i);
      if (r.next() < math.min(_seedCap * b, _seed * near.length * b)) {
        final k = near[r.nextInt(near.length)];
        if (_takes(k, i)) seeds.add((i, k));
      }
    }
    // Now and then the wind or a bird carries a seed far from its tree.
    final n = _ground.size;
    for (var j = 0; j < cells; j++) {
      if (!adult(j) || r.next() >= _farSeed) continue;
      final a = r.next() * 2 * math.pi;
      final d = _between(r, 3, seedFlight.toDouble());
      final x = _round(j % n + math.cos(a) * d);
      final y = _round(j ~/ n + math.sin(a) * d);
      if (x < 0 || y < 0 || x >= n || y >= n) continue;
      final i = y * n + x;
      final k = tree[j]!;
      if (free(i) && r.next() < boost(i) / 4 && _takes(k, i)) {
        seeds.add((i, k));
      }
    }
    for (final (i, k) in seeds) {
      tree[i] = k;
      age[i] = 0;
    }
  }

  /// The groves of the start forest lost for good this year: not a tree of
  /// the mix of them is left, nothing burns there, and no living tree can
  /// sow them, seed after seed over places that had wood round them. Land
  /// people took is theirs, not lost.
  List<Grove> _loseGroves() {
    List<bool>? reach;
    final lost = <Grove>[];
    for (final g in _groves) {
      if (g.state != GroveState.standing) continue;
      if (g.cells.any(
        (i) =>
            _ofMix(i) ||
            burn[i] > 0 ||
            (_stump[i] != null && _ground.inMix[_stump[i]!.index]),
      )) {
        continue;
      }
      if (g.cells.every((i) => _taken[i])) {
        g._state = GroveState.taken;
        continue;
      }
      reach ??= _reach();
      if (g.cells.any((i) => reach![i])) continue;
      g._state = GroveState.lost;
      lost.add(g);
    }
    return List.unmodifiable(lost);
  }

  /// Where a seed of the living trees of the mix can come, flight after
  /// flight of at most [seedFlight] cells, over the [wild] ground people
  /// do not hold that had start wood round it.
  List<bool> _reach() {
    final cells = _ground.cells, n = _ground.size, base = _base!;
    final reach = List.filled(cells, false);
    final queue = <int>[];
    for (var i = 0; i < cells; i++) {
      if (_ofMix(i) || burn[i] > 0) {
        reach[i] = true;
        queue.add(i);
      }
    }
    for (var h = 0; h < queue.length; h++) {
      final x = queue[h] % n, y = queue[h] ~/ n;
      for (final (dx, dy) in _flight) {
        final a = x + dx, b = y + dy;
        if (a < 0 || b < 0 || a >= n || b >= n) continue;
        final j = b * n + a;
        if (!reach[j] && _ground.wild[j] && !_taken[j] && base[j] >= 1) {
          reach[j] = true;
          queue.add(j);
        }
      }
    }
    return reach;
  }

  /// Whether a tree of the preset's mix stands on cell [i], of any age.
  bool _ofMix(int i) {
    final t = tree[i];
    return t != null && _ground.inMix[t.index];
  }

  /// Whether a seed of [t] takes on cell [i]: the species' own ground,
  /// not people's, by the water for a species of the water, and not a
  /// cell another species holds by its living roots ([_rooted]).
  bool _takes(Tree t, int i) {
    final root = _ground.made[i];
    return ((_ground.inMix[t.index] && _ground.wild[i]) ||
            _ground.own[i] == t) &&
        !_taken[i] &&
        (!_ground.waterside[t.index] || _ground.nearWater[i]) &&
        (root == null || root == t || !_rooted(root) || _unrooted[i]);
  }

  /// The species of the grown trees round cell [i], corners too, in the
  /// sketch's order. The list is reused: read it before the next call.
  List<Tree> _grownAround(int i) {
    _around.clear();
    for (final j in _ground.aroundOf(i)) {
      if (adult(j)) _around.add(tree[j]!);
    }
    return _around;
  }

  void _rebase() => _base = _nearSum((i) => _startWood[i] && !_taken[i]);

  /// How many cells within [near] steps of each cell, a square, pass [has]:
  /// by sums over the corners, not cell by cell.
  Int32List _nearSum(bool Function(int) has) {
    final n = _ground.size, m = n + 1;
    final sums = Int32List(m * m);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        sums[(y + 1) * m + x + 1] =
            (has(y * n + x) ? 1 : 0) +
            sums[y * m + x + 1] +
            sums[(y + 1) * m + x] -
            sums[y * m + x];
      }
    }
    final out = Int32List(n * n);
    for (var y = 0; y < n; y++) {
      final y0 = math.max(0, y - near), y1 = math.min(n, y + near + 1);
      for (var x = 0; x < n; x++) {
        final x0 = math.max(0, x - near), x1 = math.min(n, x + near + 1);
        out[y * n + x] =
            sums[y1 * m + x1] -
            sums[y0 * m + x1] -
            sums[y1 * m + x0] +
            sums[y0 * m + x0];
      }
    }
    return out;
  }

  /// A year's odds that a tree of [t] at [age] dies: little while it
  /// grows, then more and more past seven tenths of its life.
  static double _dieOdds(Tree t, double age) {
    if (age < t.growYears) return 0.002;
    final life = t.lifeYears;
    final past = math.max(0, (age - life * 0.7) / (life * 0.3));
    return 0.003 + 0.08 * past * past;
  }

  /// An age for a tree of [t], drawn as often as trees of the species
  /// live to it by [_dieOdds].
  static double _ageOf(Tree t, WorldRandom r) {
    final s = _survival[t] ??= _survivalOf(t);
    var left = r.next() * s.total;
    var a = 0;
    while (a < s.live.length - 1 && left > s.live[a]) {
      left -= s.live[a++];
    }
    return a + r.next();
  }

  static final _survival = <Tree, ({List<double> live, double total})>{};

  /// How many of the trees of [t] live to each year, the first all of them,
  /// while more than a thousandth do.
  static ({List<double> live, double total}) _survivalOf(Tree t) {
    final live = <double>[];
    var n = 1.0;
    for (var a = 0; n > 1e-3; a++) {
      live.add(n);
      n *= 1 - _dieOdds(t, a.toDouble());
    }
    return (live: live, total: live.fold(0.0, (s, v) => s + v));
  }

  /// Whether [t] is scrub or reeds.
  static bool _scrub(Tree t) =>
      t.kind == TreeKind.shrub || t.kind == TreeKind.reed;

  /// Whether [t] holds the cells creation set it on: scrub, reeds, the
  /// trees of the shore and those that live at most [_rootLife] years. No
  /// other species takes such a cell, and it sprouts again from its roots,
  /// until a fire or people kill them ([burnDown], [retake]).
  /// Whether a tree of [t] a fire burns down sprouts again from its stump:
  /// the date palm, the acacia and the fig.
  static bool _resprouts(Tree t) =>
      t == Tree.datePalm || t == Tree.acacia || t == Tree.fig;

  static bool _rooted(Tree t) =>
      _scrub(t) || t.byWater || t.lifeYears <= _rootLife;

  /// Whether [t] is a bush: its dead stem stands 0.4 as long.
  static bool _bush(Tree t) =>
      t.kind == TreeKind.shrub ||
      t.kind == TreeKind.reed ||
      t == Tree.hazel ||
      t == Tree.dwarfBirch;

  static double _between(WorldRandom r, double a, double b) =>
      a + r.next() * (b - a);

  /// Rounds half up, as the sketch's `Math.round` does.
  static int _round(double v) => (v + 0.5).floor();

  /// The cells a seed flies to in one flight, round a tree.
  static final _flight = [
    for (var dy = -seedFlight; dy <= seedFlight; dy++)
      for (var dx = -seedFlight; dx <= seedFlight; dx++)
        if ((dx != 0 || dy != 0) &&
            dx * dx + dy * dy <= seedFlight * seedFlight)
          (dx, dy),
  ];
}

/// What the forest of one world stands on, fixed for the world's life and
/// read off its land: the same for a forest grown and one read back.
final class _Ground {
  _Ground._({
    required this.map,
    required this.inMix,
    required this.waterside,
    required this.wild,
    required this.made,
    required this.madeTrunks,
    required this.own,
    required this.nearWater,
    required this.soil,
  }) : size = map.size,
       cells = map.size * map.size,
       soilCount = soil.where((s) => s).length;

  factory _Ground.of(WorldLand land, StartConditions c, NatureMap map) {
    final cells = land.size * land.size;
    final spec = c.spec;
    final mix = spec.treesOf(c.forest);
    final inMix = [for (final t in Tree.values) mix.containsKey(t)];
    bool ofMix(Tree? t) => t != null && inMix[t.index];
    final ground = treeGround(land, c);
    final soil = [
      for (var i = 0; i < cells; i++)
        map.land[i] && land.ground[i] != Ground.rock && !land.snow[i],
    ];
    final soilCount = soil.where((s) => s).length;

    // The cores of the first meadows stay meadows: the share of the land
    // without rock that the preset keeps open, on the tree ground farthest
    // from the trees creation grew.
    final steps = Int32List(cells)..fillRange(0, cells, NatureMap.unreached);
    final queue = <int>[];
    for (var i = 0; i < cells; i++) {
      if (map.land[i] && ofMix(land.tree[i])) {
        steps[i] = 0;
        queue.add(i);
      }
    }
    final around = _aroundAll(land.size);
    for (var h = 0; h < queue.length; h++) {
      final i = queue[h];
      for (final j in around[i]) {
        if (map.land[j] && steps[j] > steps[i] + 1) {
          steps[j] = steps[i] + 1;
          queue.add(j);
        }
      }
    }
    final open = (natureSpecs[c.preset]!.open * soilCount).round();
    final meadow = [
      for (var i = 0; i < cells; i++)
        if (ground[i] && !ofMix(land.tree[i])) i,
    ]..sort((a, b) => steps[a] != steps[b] ? steps[b] - steps[a] : a - b);
    final core = List.filled(cells, false);
    for (final i in meadow.take(open)) {
      core[i] = true;
    }
    // In the steppe and the desert trees stand only by the water; scrub
    // and reeds outside the mix keep the cells creation gave them.
    final near = natureSpecs[c.preset]!.treesNear;
    bool scrub(Tree? t) => t != null && !inMix[t.index] && Forest._scrub(t);
    final wild = [
      for (var i = 0; i < cells; i++)
        ground[i] &&
            !core[i] &&
            (near == null || map.waterSteps[i] <= near) &&
            !scrub(land.tree[i]),
    ];

    return _Ground._(
      map: map,
      inMix: inMix,
      waterside: [
        for (final t in Tree.values) t.byWater || spec.waterside.contains(t),
      ],
      wild: List.unmodifiable(wild),
      made: List.unmodifiable(land.tree),
      madeTrunks: Uint8List.fromList([
        for (var i = 0; i < cells; i++)
          switch (land.tree[i]) {
            final t? => Trunks.of(t, t, land.timber[i], i),
            null => 0,
          },
      ]),
      own: List.unmodifiable([
        for (var i = 0; i < cells; i++)
          switch (land.tree[i]) {
            final t? when !(inMix[t.index] && wild[i]) => t,
            _ => null,
          },
      ]),
      nearWater: waterTreeGround(land),
      soil: soil,
    )..around = around;
  }

  final NatureMap map;
  final int size;
  final int cells;

  /// Whether each species, by [Tree.index], is of the preset's mix.
  final List<bool> inMix;

  /// Whether each species, by [Tree.index], stands only by the water.
  final List<bool> waterside;

  /// See [Forest.wild].
  final List<bool> wild;

  /// The species of the tree creation set on each cell: [WorldLand.tree].
  final List<Tree?> made;

  /// The spots of creation's tree on each cell ([Trunks.of]), for one of
  /// its species standing there; 0 where creation set none.
  final Uint8List madeTrunks;

  /// The species of a tree creation set off the [wild] ground or outside
  /// the mix, scrub and reeds, on each cell: that species' own ground.
  final List<Tree?> own;

  /// Where a species of the water may stand: [waterTreeGround].
  final List<bool> nearWater;

  /// The land without rock, and how many cells of it there are.
  final List<bool> soil;
  final int soilCount;

  late final List<List<int>> around;

  /// The cells round [i], corners too, in the sketch's order.
  List<int> aroundOf(int i) => around[i];

  static List<List<int>> _aroundAll(int n) => [
    for (var i = 0; i < n * n; i++)
      [
        for (final (dx, dy) in _eight)
          if (i % n + dx >= 0 &&
              i ~/ n + dy >= 0 &&
              i % n + dx < n &&
              i ~/ n + dy < n)
            (i ~/ n + dy) * n + i % n + dx,
      ],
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
}
