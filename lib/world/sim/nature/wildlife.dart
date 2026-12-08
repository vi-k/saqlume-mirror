import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../chronicle.dart';
import '../preset.dart';
import '../start_conditions.dart';
import '../world_random.dart';
import 'creature.dart';
import 'forest.dart';
import 'moves.dart';
import 'nature.dart';
import 'nature_map.dart';
import 'nature_specs.dart';
import 'nature_tally.dart';
import 'pasture.dart';
import 'species.dart';

/// What a milestone of the animals tells the chronicle.
enum WildlifeNoteKind {
  /// The last of the kind left or died.
  gone,

  /// The kind came back over the edge after it was [gone].
  back,

  /// The kind is gone and no way leads to its land from the edge.
  neverBack,
}

/// A milestone of the animals for the chronicle: what happened to which
/// kind. The world turns it into a line of the chronicle.
final class WildlifeNote implements NatureNote {
  const WildlifeNote.gone(this.species) : kind = WildlifeNoteKind.gone;
  const WildlifeNote.back(this.species) : kind = WildlifeNoteKind.back;
  const WildlifeNote.neverBack(this.species)
    : kind = WildlifeNoteKind.neverBack;

  final WildlifeNoteKind kind;
  final Species species;

  @override
  ChronicleEvent get event => switch (kind) {
    WildlifeNoteKind.gone => ChronicleEvent.speciesGone,
    WildlifeNoteKind.back => ChronicleEvent.speciesBack,
    WildlifeNoteKind.neverBack => ChronicleEvent.speciesNeverBack,
  };

  /// The kind by its name.
  @override
  Map<String, String> get args => {'species': species.name};

  @override
  bool operator ==(Object other) =>
      other is WildlifeNote && other.kind == kind && other.species == species;

  @override
  int get hashCode => Object.hash(kind, species);

  @override
  String toString() => 'WildlifeNote.${kind.name}(${species.name})';
}

/// What a world knows of a kind while it is missing.
final class Gone {
  Gone({
    this.seen = false,
    this.since,
    this.back,
    this.lost = false,
    this.told = false,
    Map<int, int?>? pieces,
  }) : pieces = pieces ?? {};

  factory Gone.fromJson(Map<String, Object?> json) => Gone(
    seen: json['seen']! as bool,
    since: json['since'] as int?,
    back: json['back'] as int?,
    lost: json['lost']! as bool,
    told: json['told']! as bool,
    pieces: {
      for (final MapEntry(:key, :value)
          in (json['pieces'] as Map<String, Object?>? ?? const {}).entries)
        int.parse(key): value as int?,
    },
  );

  /// Whether the kind has ever lived here: the first animals brought it,
  /// newcomers came from beyond the edge, or some were found at the end of
  /// a year. Only a kind that lived here can be gone; of one that never did
  /// the chronicle hears nothing.
  bool seen;

  /// The first year at whose end none of the kind was found, once it had
  /// lived here; null while there are some, and for a kind never seen.
  int? since;

  /// The year newcomers of the kind are due from beyond the edge; null
  /// when none are due.
  int? back;

  /// Whether the chronicle has heard that no way leads to the kind's land:
  /// it hears it once.
  bool lost;

  /// Whether the chronicle has heard that the kind is gone, and so is to
  /// hear of it coming back.
  bool told;

  /// The cut-off pieces of land the kind has lived on, newcomers from
  /// beyond the edge never coming to them ([Pieces.open]): null on a piece
  /// it lives on now, the year it is due back on one it died out on.
  final Map<int, int?> pieces;

  Map<String, Object?> toJson() => {
    'seen': seen,
    'since': since,
    'back': back,
    'lost': lost,
    'told': told,
    // Written only when there are some: a world saved before there were
    // reads back to the same.
    if (pieces.isNotEmpty)
      'pieces': {
        for (final MapEntry(key: c, value: due) in pieces.entries) '$c': due,
      },
  };
}

/// The animals of a world and what their kinds are in its preset.
///
/// [all] holds the animals in the order of their [Creature.id]: new ones
/// are added at the end with an id from [newId], and none is ever moved
/// within the list. Their steps are `moves.dart`'s; their year, [year],
/// holds every kind near the number its land feeds, the sketch's count.
///
/// Each piece of land a kind can reach ([NatureMap.piecesFor] its swim)
/// feeds its own: a grazing kind by its fitting land and the grass on it,
/// a bank kind by its bank, a hunting kind by its main prey on the piece
/// over five years. What the year reads from one year to the next is
/// written with the animals ([toJson]).
final class Wildlife {
  Wildlife(this.map, this.pasture, this.forest, this.conditions, this.tally)
    : spec = natureSpecs[conditions.preset]!,
      _land = conditions.spec {
    for (final s in kinds) {
      gone[s] = Gone();
    }
  }

  /// Reads animals written by [toJson] for the world whose nature [map],
  /// [pasture] and [forest] are read with them; throws [FormatException]
  /// on an animal following one that is not there. A piece of land the
  /// [map] does not have, written for land since changed
  /// ([Nature.reland]), is left out of [capBy] and of [Gone.pieces].
  factory Wildlife.fromJson(
    Map<String, Object?> json,
    NatureMap map,
    Pasture pasture,
    Forest forest,
    StartConditions conditions,
    NatureTally tally,
  ) {
    final w = Wildlife(map, pasture, forest, conditions, tally);
    Species kind(String name) => Species.values.byName(name);
    double number(Object? v) => (v! as num).toDouble();
    w.all.addAll(Creature.readAll(json['all']! as List<Object?>));
    w.nextId = json['nextId']! as int;
    bool onMap(Species s, int c) =>
        c >= 0 && c < map.piecesFor(s.swim).cells.length;
    for (final MapEntry(:key, :value)
        in (json['capBy']! as Map<String, Object?>).entries) {
      final s = kind(key);
      w.capBy[s] = {
        for (final pair in (value! as List<Object?>).cast<List<Object?>>())
          if (onMap(s, pair[0]! as int)) pair[0]! as int: number(pair[1]),
      };
    }
    for (final MapEntry(:key, :value)
        in (json['foodRatio']! as Map<String, Object?>).entries) {
      w.foodRatio[kind(key)] = number(value);
    }
    for (final MapEntry(:key, :value)
        in (json['per']! as Map<String, Object?>).entries) {
      w.per[kind(key)] = value == null ? null : number(value);
    }
    if (json['baseFood'] case final Map<String, Object?> base) {
      w.baseFood = {
        for (final MapEntry(:key, :value) in base.entries)
          kind(key): number(value),
      };
    }
    for (final MapEntry(:key, :value)
        in (json['gone']! as Map<String, Object?>).entries) {
      final s = kind(key);
      w.gone[s] = Gone.fromJson(value! as Map<String, Object?>)
        ..pieces.removeWhere((c, _) => !onMap(s, c));
    }
    for (final year in json['history']! as List<Object?>) {
      w.history.add({
        for (final MapEntry(:key, :value)
            in (year! as Map<String, Object?>).entries)
          kind(key): value! as int,
      });
    }
    return w;
  }

  /// Cells of a kind's land, the sum of its fit, that a piece needs for the
  /// floor ([floorOf]) to hold there.
  static const floorLand = 40;

  /// Cells of a grazing kind's land from which its floor begins to hold on
  /// a cut-off piece it lives on: it grows from none here to the whole at
  /// [floorLand]. An island whose fit wavers round [floorLand] with the
  /// forest loses a few of its herd in a bad year, not half of it. On a
  /// small wooded island the forest's edge, which some kinds live on, comes
  /// and goes as trees fall and grow, and the fit swings by ten cells from
  /// one year to the next: from 30 a bad stretch of 20 to 30 cells starved
  /// the archipelago's rabbits out once every 20 to 30 years. A piece
  /// with none of the kind on it, and open land, which newcomers from
  /// beyond the edge keep, hold the floor at [floorLand] whole: the floor
  /// keeps a kind where it is, it does not call it to new land.
  static const floorFrom = 20;

  /// The most cells of water a kind swims over to a cut-off piece it died
  /// out on ([Crossing]); the years it is on its way at the most; the years
  /// one that sets out has left at the least.
  static const crossWater = 3, crossYears = 4, crossLife = 2;

  /// Years of prey a hunting kind's number follows.
  static const historyYears = 5;

  /// Years a lost kind waits before newcomers come back, the fewest and
  /// the most.
  static const _backSoonest = 6.0, _backLatest = 18.0;

  final NatureMap map;
  final Pasture pasture;
  final Forest forest;
  final StartConditions conditions;

  /// The nature of the preset: its grazing and hunting kinds.
  final NatureSpec spec;

  final PresetSpec _land;

  /// The quiet counters the animals add to.
  final NatureTally tally;

  /// Every animal, in the order of [Creature.id].
  final List<Creature> all = [];

  /// The [id] the next animal gets.
  int nextId = 0;

  /// How many of each kind each piece of land feeds, as [capacities] last
  /// counted them, by the piece's number in [NatureMap.piecesFor] the
  /// kind's swim.
  final Map<Species, Map<int, double>> capBy = {};

  /// How much prey there is for each hunting kind against the start, 0 to
  /// 1.2: the less, the faster its hunger grows. A kind not in the map
  /// counts as 1.
  final Map<Species, double> foodRatio = {};

  /// How much of its main prey feeds one hunter of each hunting kind, from
  /// the start; null for a kind with nothing to hunt or no land, which the
  /// land then never feeds.
  final Map<Species, double?> per = {};

  /// The main prey of each hunting kind on the start, as the land held it;
  /// null before the first animals came.
  Map<Species, double>? baseFood;

  /// What the world knows of each kind while it is missing.
  final Map<Species, Gone> gone = {};

  /// The people on the land as the animals sense them, or null: then no
  /// animal keeps off people, and nature goes as it went before people
  /// came. The world sets it before each step; it is not written.
  PeopleSense? sense;

  /// How many of each grazing kind there were at the end of each of the
  /// last [historyYears] years, the latest last.
  final List<Map<Species, int>> history = [];

  /// Whether the preset's berries cover its open land, as the tundra's:
  /// bears eat them on the meadow.
  bool get berriesOnLand => _land.berriesOnLand;

  /// The preset's grazing kinds, in its order.
  Iterable<Species> get grazers => spec.grazers.keys;

  /// The preset's hunting kinds, in its order.
  Iterable<Species> get hunters => spec.hunters.keys;

  /// The preset's kinds, grazers first, in its order.
  List<Species> get kinds => [...grazers, ...hunters];

  /// How the preset keeps grazing kind [s]; null for any other kind.
  Grazer? grazerOf(Species s) => spec.grazers[s];

  /// How the preset keeps hunting kind [s]; null for any other kind.
  Hunter? hunterOf(Species s) => spec.hunters[s];

  /// A number for a new animal: larger than every number given before.
  int newId() => nextId++;

  /// Adds [a], whose id is new, at the end of [all].
  void add(Creature a) {
    assert(all.isEmpty || all.last.id < a.id, 'ids must grow');
    if (a.id >= nextId) nextId = a.id + 1;
    all.add(a);
  }

  /// The animal numbered [id]; null if there is none.
  Creature? byId(int id) {
    var lo = 0, hi = all.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      final v = all[mid].id;
      if (v == id) return all[mid];
      if (v < id) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return null;
  }

  /// Takes [gone] out of the world, then lets the oldest of each group
  /// whose leader went lead it on ([regroup]).
  void remove(Set<Creature> gone) {
    if (gone.isEmpty) return;
    all.removeWhere(gone.contains);
    regroup();
  }

  /// A plague, the sketch's test tool `plague`: half of every kind dies,
  /// rounded down, so a lone animal lives on. Who dies is
  /// drawn from [random], kind by kind in the order of [Species.values],
  /// among the animals of the kind in the order of [all], those leaving
  /// and those still coming too. The rest regroup ([remove]). Returns how
  /// many died.
  ///
  /// The sketch let each animal die at even odds; here each kind loses
  /// half exactly, so a case can count it. Nothing in the world's own life
  /// calls it: it is a debug control of the world's page.
  int plague(WorldRandom random) {
    final of = <Species, List<Creature>>{};
    for (final a in all) {
      (of[a.species] ??= []).add(a);
    }
    final dead = HashSet<Creature>.identity();
    for (final s in Species.values) {
      final kin = of[s];
      if (kin == null) continue;
      // A partial Fisher–Yates shuffle: the first half of [kin] dies.
      for (var k = 0; k < kin.length ~/ 2; k++) {
        final j = k + random.nextInt(kin.length - k);
        final a = kin[j];
        kin[j] = kin[k];
        kin[k] = a;
        dead.add(a);
      }
    }
    remove(dead);
    return dead.length;
  }

  /// When a leader is gone the oldest of its group leads it on, from the
  /// leader's place, so herds and packs outlive their leaders instead of
  /// falling apart; the sketch's `regroup`.
  ///
  /// Whoever takes animals out of [all] calls it before anything else
  /// reads the groups: an animal's [Creature.lead] is always among [all].
  void regroup() {
    Set<Creature>? alive;
    final heirs = HashMap<Creature, Creature>.identity();
    for (final a in all) {
      final old = a.lead;
      if (old == null) continue;
      alive ??= HashSet<Creature>.identity()..addAll(all);
      if (alive.contains(old)) continue;
      final heir = heirs[old] ??= _heirOf(old);
      a.lead = identical(a, heir) ? null : heir;
    }
  }

  /// The oldest animal whose leader was [old], first of equals; it takes
  /// over [old]'s place.
  Creature _heirOf(Creature old) {
    Creature? heir;
    for (final o in all) {
      if (identical(o.lead, old) && (heir == null || o.age > heir.age)) {
        heir = o;
      }
    }
    return heir!..home = old.home;
  }

  // --- counting -------------------------------------------------------------

  /// How many animals of kind [s] there are, those leaving aside; those
  /// still coming count.
  int count(Species s) {
    var n = 0;
    for (final a in all) {
      if (a.species == s && !a.leaving) n++;
    }
    return n;
  }

  /// [count] of every kind there is.
  Map<Species, int> _counts() {
    final n = <Species, int>{};
    for (final a in all) {
      if (!a.leaving) n[a.species] = (n[a.species] ?? 0) + 1;
    }
    return n;
  }

  Pieces _piecesOf(Species s) => map.piecesFor(s.swim);

  /// The piece of land [a] is on, among those of its kind's swim; a swimmer
  /// in the water counts where its place is. -1 where neither is land.
  int pieceOf(Creature a) => _pieceAt(_piecesOf(a.species), a);

  int _pieceAt(Pieces p, Creature a) {
    final size = map.size;
    int clamp(int v) => math.min(size - 1, math.max(0, v));
    final c = p.id[clamp(a.y.floor()) * size + clamp(a.x.floor())];
    if (c >= 0) return c;
    final (hx, hy) = a.home;
    return p.id[clamp(hy) * size + clamp(hx)];
  }

  /// The fewest of kind [s] a piece of land holds with at least [floorLand]
  /// cells of the kind's land, as the sketch's `floorOf`: the world is made
  /// in balance, and two or three of a kind is no balance.
  ///
  /// A grazing kind on an [open] piece is at least two small herds;
  /// hunters there may be rarer, newcomers from beyond the edge keep them.
  /// On land no newcomer reaches every kind is at least ten, a herd or a
  /// pack kind two herds or packs: fewer die out by chance. Of cut-off
  /// land, hunters live only on the largest piece of the whole map
  /// ([capacities]).
  int floorOf(Species s, {required bool open}) {
    final herds = 2 * s.group.$1;
    if (!open) return math.max(10, herds);
    if (hunterOf(s) == null) return math.max(4, herds);
    return 0;
  }

  /// What feeds hunting kind [s] when there are [n] of each grazing kind:
  /// its main prey, worth 0.5 to it and more, each by its worth.
  double _foodOf(Species s, double Function(Species) n) {
    var f = 0.0;
    for (final h in grazers) {
      final v = s.prey[h] ?? 0;
      if (v >= 0.5) f += n(h) * v;
    }
    return f;
  }

  /// How many of each kind the land feeds, and by piece in [capBy]; the
  /// sketch's `capacities`.
  ///
  /// A grazing kind: its density times the sum of its fit over the piece
  /// over 1000, those that eat grass by how much is left of it, 0.3 to 1.1.
  /// A bank kind: one to so many cells of its bank, a fresh bank with a
  /// tree whole and a bare one at 0.4. A hunting kind follows its main
  /// prey of the last five years, each piece getting its share by the prey
  /// on it now, at [per] to one hunter. The floor ([floorOf]) holds on
  /// each piece with room for a home ground ([floorLand]); a hunting
  /// kind's only where at least half a hunter is fed. Of cut-off land a
  /// hunting kind lives only on the largest piece of the whole map; where
  /// that is open mainland (the delta, the lakeland) no cut-off piece has
  /// hunters, however large. On an islet ten lions or two are no
  /// population, they die out and churn the counts (R34 and R42 in
  /// `docs/records/2026-10-27-world-nature-report.md`; the sketch fed
  /// hunters on every piece and held the floor there).
  Map<Species, double> capacities() {
    final cap = <Species, double>{};
    capBy.clear();
    final cells = map.size * map.size;
    double sum(Map<int, double> by) => by.values.fold(0.0, (a, b) => a + b);

    for (final MapEntry(key: s, value: g) in spec.grazers.entries) {
      final p = _piecesOf(s);
      final by = <int, double>{};
      if (g.dens case final dens?) {
        // By piece, in the order of each piece's first fitting cell.
        final pieces = p.cells.length;
        final area = Float64List(pieces), food = Float64List(pieces);
        final full = Float64List(pieces);
        final order = <int>[];
        final lives = <int>{
          for (final a in all)
            if (a.species == s && !a.leaving) _pieceAt(p, a),
        };
        for (var i = 0; i < cells; i++) {
          final c = p.id[i];
          if (c < 0) continue;
          final f = pasture.fit(s, i);
          if (f == 0) continue;
          if (area[c] == 0) order.add(c);
          area[c] += f;
          food[c] += f * pasture.grass[i];
          full[c] += f * pasture.grassMax[i];
        }
        for (final c in order) {
          final a = area[c];
          final fed = full[c] > 0 ? (food[c] / full[c]).clamp(0.3, 1.1) : 0.0;
          final k = dens * a / 1000 * (s.browse > 0 ? fed : 1);
          final share = p.open[c] || !lives.contains(c)
              ? (a >= floorLand ? 1.0 : 0.0)
              : ((a - floorFrom) / (floorLand - floorFrom)).clamp(0.0, 1.0);
          by[c] = math.max(k, floorOf(s, open: p.open[c]) * share);
        }
      } else {
        // Beavers live along fresh water, seals along the sea: one to so
        // many cells of bank, not over an area.
        final fresh = g.bankOn == Bank.fresh;
        final bank = <int, double>{};
        final size = map.size;
        for (var i = 0; i < cells; i++) {
          if (!map.land[i] || forest.taken[i] || pasture.closed[i]) continue;
          if (fresh && pasture.habitat[i] == Habitat.rock) continue;
          final x = i % size, y = i ~/ size;
          var banked = false;
          for (var dy = -1; dy <= 1 && !banked; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
              final u = x + dx, v = y + dy;
              if ((dx == 0 && dy == 0) ||
                  u < 0 ||
                  v < 0 ||
                  u >= size ||
                  v >= size) {
                continue;
              }
              final j = v * size + u;
              if (fresh ? map.drinkable[j] : map.sea[j]) {
                banked = true;
                break;
              }
            }
          }
          if (!banked) continue;
          final c = p.id[i];
          bank[c] =
              (bank[c] ?? 0) + (fresh ? (forest.tree[i] != null ? 1 : 0.4) : 1);
        }
        for (final MapEntry(key: c, value: b) in bank.entries) {
          final k = b / g.bank!;
          by[c] = k >= 1
              ? math.max(k, floorOf(s, open: p.open[c]).toDouble())
              : k;
        }
      }
      capBy[s] = by;
      cap[s] = sum(by);
    }

    // Hunters follow their main prey of the last five years: a bad year
    // does not drive them off at once, and a squirrel feeds no wolf.
    final counts = _counts();
    final past = history.length > historyYears
        ? history.sublist(history.length - historyYears)
        : history;
    for (final s in hunters) {
      final now = _foodOf(s, (h) => (counts[h] ?? 0).toDouble());
      var food = now;
      if (past.isNotEmpty) {
        for (final year in past) {
          food += _foodOf(s, (h) => (year[h] ?? 0).toDouble());
        }
        food /= past.length + 1;
      }
      final p = _piecesOf(s);
      final room = Float64List(p.cells.length);
      for (var i = 0; i < cells; i++) {
        final c = p.id[i];
        if (c >= 0) room[c] += pasture.fit(s, i);
      }
      final here = <int, double>{};
      for (final a in all) {
        final v = s.prey[a.species] ?? 0;
        if (v < 0.5 || a.leaving) continue;
        final c = _pieceAt(p, a);
        if (c >= 0 && room[c] > 0) here[c] = (here[c] ?? 0) + v;
      }
      final smooth = food / math.max(1e-9, now);
      final one = per[s];
      final by = <int, double>{};
      for (final MapEntry(key: c, value: f) in here.entries) {
        // Of cut-off land a hunting kind lives only on the largest piece
        // of the whole map.
        if (!p.open[c] && c != p.largest) {
          by[c] = 0;
          continue;
        }
        final k = one == null ? 0.0 : f * smooth / one;
        by[c] = !p.open[c] && room[c] >= floorLand && k >= 0.5
            ? math.max(k, floorOf(s, open: false).toDouble())
            : k;
      }
      capBy[s] = by;
      cap[s] = sum(by);
      if (baseFood case final base?) {
        foodRatio[s] = math.min(1.2, food / math.max(1, base[s] ?? 0));
      }
    }
    return cap;
  }

  // --- the first animals ----------------------------------------------------

  /// The first animals drop from the air onto their places, as many as
  /// each piece of land holds, the herds first; the end of the sketch's
  /// `makeWorld`.
  ///
  /// Grazers come 0.8 to 1.0 of what their land holds. Hunters come as the
  /// preset has them, one to so many grazers (the small ones at the presets
  /// record's number: 0.4 of theirs) or one to so many cells of river,
  /// whence [per]; then 0.7 to 0.9 of what their prey feeds. From then on
  /// their number follows the prey they hunt, against [baseFood].
  void populate(WorldRandom r) {
    double between(double a, double b) => a + r.next() * (b - a);
    // A kind is cut off when none of its land has a way by land to the
    // edge.
    final cells = map.size * map.size;
    final cutOff = <Species>{
      for (final s in kinds)
        if (s.swim < Species.seaSwim &&
            !Iterable<int>.generate(cells).any(
              (i) =>
                  map.edgeSteps[i] < NatureMap.unreached &&
                  pasture.fit(s, i) >= 0.6,
            ))
          s,
    };
    final cap = capacities();
    for (final s in grazers) {
      for (final MapEntry(key: c, value: k) in List.of(capBy[s]!.entries)) {
        place(this, s, _round(k * between(0.8, 1.0)), 0, 4, r, piece: c);
      }
    }
    var river = 0;
    for (var i = 0; i < cells; i++) {
      if (map.river[i]) river++;
    }
    for (final MapEntry(key: s, value: h) in spec.hunters.entries) {
      double want;
      if (h.perRiver case final one?) {
        want = river / one;
      } else {
        var prey = 0.0;
        for (final g in h.ratioOf ?? grazers) {
          prey += (cap[g] ?? 0) * (g.stay ? 0.4 : 1);
        }
        want = prey / h.ratio!;
      }
      want = math.max(want, floorOf(s, open: !cutOff.contains(s)).toDouble());
      final food = _foodOf(s, (g) => cap[g] ?? 0);
      per[s] = want > 0 && food > 0 ? food / want : null;
    }
    capacities();
    for (final s in hunters) {
      for (final MapEntry(key: c, value: k) in List.of(capBy[s]!.entries)) {
        place(this, s, _round(k * between(0.7, 0.9)), 3, 6, r, piece: c);
      }
    }
    final held = capacities();
    baseFood = {for (final s in hunters) s: _foodOf(s, (g) => held[g] ?? 0)};
    for (final s in kinds) {
      if (count(s) > 0) gone[s]!.seen = true;
    }
  }

  // --- people ---------------------------------------------------------------

  /// Every animal standing on a cell people fenced ([Pasture.closed]) steps
  /// to the nearest open cell of its own piece of land, the piece of
  /// [NatureMap.piecesFor] its kind's swim, the lower cell of equals; its
  /// goal and place are there, in the middle of the cell or, among trunks,
  /// just out of the room they keep ([clearOfTrunks]). It is there at once,
  /// with no walk between: [Creature.px] too. The sketch looked only four
  /// cells round and over any land, so a fence threw islanders across the
  /// sea; here they stay on their land, however far its open part, and
  /// only those whose whole piece is fenced stay on their cell.
  void stepOffClosed() {
    final closed = pasture.closed;
    _stepOff((i) => closed[i], (i) => closed[i]);
  }

  /// Every animal standing on one of [cells], land water is coming to,
  /// steps off it as from a fence ([stepOffClosed]): to the nearest cell
  /// of its own piece of land that is neither among [cells] nor fenced.
  void stepOff(Set<int> cells) {
    final closed = pasture.closed;
    _stepOff(cells.contains, (i) => closed[i] || cells.contains(i));
  }

  /// Every animal standing on a cell [from] holds steps to the nearest cell
  /// of its own piece of land [shut] does not hold, as [stepOffClosed]
  /// tells.
  void _stepOff(bool Function(int) from, bool Function(int) shut) {
    final n = map.size;
    List<int>? open;
    for (final a in all) {
      final cx = a.x.floor(), cy = a.y.floor();
      if (cx < 0 || cy < 0 || cx >= n || cy >= n) continue;
      if (!from(cy * n + cx)) continue;
      // Fencing also acts while paused: do not carry aquatic food off its bank.
      if (a.species.waterForager) {
        a.waterForaging = null;
        a.feeding = 0;
      }
      open ??= [
        for (var i = 0; i < n * n; i++)
          if (map.land[i] && !shut(i)) i,
      ];
      final id = _piecesOf(a.species).id;
      final piece = id[cy * n + cx];
      var best = cy * n + cx, far = -1;
      for (final j in open) {
        if (id[j] != piece) continue;
        final dx = j % n - cx, dy = j ~/ n - cy;
        final d = dx * dx + dy * dy;
        if (far < 0 || d < far) {
          far = d;
          best = j;
        }
      }
      final (x, y) = clearOfTrunks(
        this,
        a.species,
        best % n + 0.5,
        best ~/ n + 0.5,
      );
      a
        ..x = x
        ..y = y
        ..px = a.x
        ..py = a.y
        ..tx = a.x
        ..ty = a.y
        ..home = (best % n, best ~/ n);
    }
  }

  // --- the year -------------------------------------------------------------

  /// The end of [year] for the animals, after the forest and the grass:
  /// the second half of the sketch's `year`, from its `regroup` on.
  ///
  /// Hunters move their places after their prey ([followPrey]). Every
  /// animal ages a year and those past their life die. Then each kind, on
  /// each piece of land, leans back toward what the land feeds: newcomers
  /// come over the edge to a thin open piece, the young are born while
  /// there are fewer than the land holds, and those too many sicken, the
  /// oldest and the youngest first, or leave over the edge with their
  /// groups, or the old give way. A herd grown past 1.3 of its largest
  /// size splits. Without water or ground left they go off to look for
  /// it. A kind with none left is waited for 6 to 18 years before
  /// newcomers come; so is one gone from a cut-off piece it lived on,
  /// while it lives elsewhere.
  ///
  /// Returns the milestones for the chronicle: the last of a kind gone,
  /// its coming back after that, and a kind whose land no way leads to
  /// from the edge.
  List<WildlifeNote> year(int year, WorldRandom r) {
    final notes = <WildlifeNote>[];
    regroup();
    followPrey(this, r);
    final before = _counts();
    final old = HashSet<Creature>.identity();
    for (final a in all) {
      a.age += 1;
      if (a.age > a.life) old.add(a);
    }
    remove(old);
    _shore.clear();
    for (final a in all) {
      // One still on its way gives up on the land; in the water it swims on.
      if (a.crossing case final c?
          when c.until <= year && map.land[_cellOf(a)]) {
        a.crossing = null;
      }
    }
    final cap = capacities();
    final room = <Species, bool>{};
    for (final s in kinds) {
      final k = cap[s] ?? 0;
      final live = [
        for (final a in all)
          if (a.species == s && !a.leaving) a,
      ];
      final g = gone[s]!;
      if (live.isEmpty) {
        _missing(s, g, k, before[s] ?? 0, year, r, notes);
        continue;
      }
      g
        ..seen = true
        ..since = null
        ..told = false;
      if (!s.solo) _splitHerds(s, live, r);
      final p = _piecesOf(s);
      final on = <int, List<Creature>>{};
      for (final a in live) {
        (on[_pieceAt(p, a)] ??= []).add(a);
      }
      final by = capBy[s] ?? const <int, double>{};
      for (final c in <int>{...on.keys, ...by.keys}) {
        // Off the land, home too (swimming a wide water as the year
        // ends): on no piece, so not counted, nor thinned as surplus.
        if (c < 0) continue;
        final kc = by[c] ?? 0, here = on[c] ?? const <Creature>[];
        if (!p.open[c]) _backToPiece(s, g, c, kc, on, p, year, r);
        _countPiece(s, c, kc, here, p, room, r);
      }
    }
    for (final a in all) {
      if (a.lead case final lead? when lead.leaving != a.leaving) {
        a.lead = null;
      }
    }
    regroup();
    final counts = _counts();
    history.add({for (final s in grazers) s: counts[s] ?? 0});
    if (history.length > historyYears) history.removeAt(0);
    return notes;
  }

  /// Kind [s], of which the land feeds [k], has none left at the end of
  /// [year]; there were [before] at its start. Newcomers come back from
  /// beyond the edge 6 to 18 years after the last went, if the land feeds
  /// at least one; where no way leads in, onto the cut-off pieces it lived
  /// on ([Gone.pieces]), as on one it died out on alone; if none, never. The chronicle hears of it
  /// only if the kind once lived here ([Gone.seen]).
  void _missing(
    Species s,
    Gone g,
    double k,
    int before,
    int year,
    WorldRandom r,
    List<WildlifeNote> notes,
  ) {
    if (before > 0) g.back = year + _backIn(r);
    // A kind that never lived here is not gone: its newcomers may still
    // come, but the chronicle hears nothing of it.
    if (g.seen && g.since == null) {
      g.since = year;
      if (!g.lost) {
        g.told = true;
        notes.add(WildlifeNote.gone(s));
      }
    }
    final due = g.back;
    if (due != null && year >= due && k >= 1) {
      g.back = null;
      if (arrive(this, s, math.max(2, _round(k * 0.3)), r) > 0 ||
          _backToPieces(s, g, r)) {
        if (g.told) notes.add(WildlifeNote.back(s));
        // They come after the count: dead before the next, they still lived
        // here.
        g
          ..seen = true
          ..since = null
          ..told = false;
      } else if (!g.lost) {
        g.lost = true;
        if (g.seen) notes.add(WildlifeNote.neverBack(s));
      }
    } else if (due == null && k >= 1) {
      g.back = year + _backIn(r);
    }
  }

  /// Kind [s], which lives elsewhere, [on] the pieces of its land [p], is
  /// on cut-off piece [c], which feeds [kc] of it, or not, at the end of
  /// [year]. No newcomer from beyond the edge ever comes to such a piece,
  /// so a kind that died out there would never be seen there again: as
  /// across the whole world, it is back 6 to 18 years after its last there
  /// went, if the piece feeds at least one. A group of it swims over from
  /// a piece it lives on across a strait ([_swimOver]); where none is
  /// near, it is dropped onto the land as the first animals were
  /// ([place]). Only a piece the kind lived on gets it back. A lone kind
  /// left there with males alone is waited for the same way, from the
  /// year its last female went: a plague took them all.
  void _backToPiece(
    Species s,
    Gone g,
    int c,
    double kc,
    Map<int, List<Creature>> on,
    Pieces p,
    int year,
    WorldRandom r,
  ) {
    final here = on[c] ?? const <Creature>[];
    // A lone kind of no female there raises no young: its males age out
    // and it dies out on the piece all the same, so it is waited for as
    // one gone.
    final noShe = s.solo && here.isNotEmpty && !here.any((a) => a.female);
    if (here.isNotEmpty && !noShe) {
      g.pieces[c] = null;
      return;
    }
    if (noShe) g.pieces.putIfAbsent(c, () => null);
    if (!g.pieces.containsKey(c)) return;
    final due = g.pieces[c];
    if (due == null) {
      g.pieces[c] = year + _pieceBackIn(s, c, year);
      return;
    }
    if (year < due || kc < 1) return;
    g.pieces[c] = _swimOver(s, c, kc, on, p, year) || _placeOn(s, c, kc, r)
        ? null
        : year + _pieceBackIn(s, c, year);
  }

  /// [shoreSteps] found, by the kind's swim and the shore; found anew
  /// every year.
  final Map<int, Uint16List> _shore = {};

  /// Side to side steps over the land of its piece, of kind [s]'s swim, from
  /// each cell to [cell], the shore a crossing sets out from;
  /// [NatureMap.unreached] off that piece.
  Uint16List shoreSteps(Species s, (int, int) cell) {
    final size = map.size, start = cell.$2 * size + cell.$1;
    return _shore[s.swim << 24 | start] ??= () {
      final id = _piecesOf(s).id, piece = id[start];
      final steps = Uint16List(size * size)
        ..fillRange(0, size * size, NatureMap.unreached);
      steps[start] = 0;
      final queue = Queue<int>()..add(start);
      while (queue.isNotEmpty) {
        final i = queue.removeFirst();
        final x = i % size, y = i ~/ size;
        for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
          final u = x + dx, v = y + dy;
          if (u < 0 || v < 0 || u >= size || v >= size) continue;
          final j = v * size + u;
          if (!map.land[j] ||
              id[j] != piece ||
              steps[j] != NatureMap.unreached) {
            continue;
          }
          steps[j] = steps[i] + 1;
          queue.add(j);
        }
      }
      return steps;
    }();
  }

  int _cellOf(Creature a) {
    final size = map.size;
    int clamp(int v) => math.min(size - 1, math.max(0, v));
    return clamp(a.y.floor()) * size + clamp(a.x.floor());
  }

  /// A group of kind [s] swims over to cut-off piece [c], which feeds [kc]
  /// of it, from another piece of its land [p] it lives [on], across a
  /// strait of at most [crossWater] cells of water in a line along one
  /// axis: the strait whose group is nearest by land. As many set out as
  /// would be dropped there ([_placeOn]), the grown ones with [crossLife]
  /// years left at least that are nearest that shore, of both sexes, and
  /// two at least stay behind. They walk to the shore, swim over and stay
  /// ([Crossing]). Whether any set out; drawn from no random, as the
  /// waiting.
  bool _swimOver(
    Species s,
    int c,
    double kc,
    Map<int, List<Creature>> on,
    Pieces p,
    int year,
  ) {
    final want = math.max(2, _round(kc * 0.3));
    final size = map.size, cells = size * size;
    final closed = pasture.closed;
    // The year has thinned the kind and sent some off since [on] was
    // counted: those still here, not leaving, not already on their way.
    final alive = HashSet<Creature>.identity()..addAll(all);
    final live = <int, List<Creature>>{};
    List<Creature> here(int piece) => live[piece] ??= [
      for (final a in on[piece] ?? const <Creature>[])
        if (!a.leaving && !a.hidden && a.crossing == null && alive.contains(a))
          a,
    ];
    // Two years' walk at the pace of one on its way, the rest of its years
    // for the water.
    final reach = (s.speed * 1.3 * Nature.secondsPerYear * 2).floor();
    bool grown(Creature a) => a.age >= 1 && a.life - a.age >= crossLife;
    // Every strait to a piece with enough of the kind on it: the piece, the
    // cell it is left from, the cell landed on.
    final ways = <(int, int, int)>[];
    for (var j = 0; j < cells; j++) {
      if (p.id[j] != c || !map.land[j] || closed[j]) continue;
      final x = j % size, y = j ~/ size;
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        for (var n = 1; n <= crossWater + 1; n++) {
          final u = x + dx * n, v = y + dy * n;
          if (u < 0 || v < 0 || u >= size || v >= size) break;
          final i = v * size + u;
          if (map.land[i]) {
            final from = p.id[i];
            if (n > 1 &&
                from != c &&
                from >= 0 &&
                !closed[i] &&
                here(from).length >= 4) {
              ways.add((from, i, j));
            }
            break;
          }
          if (!map.inside[i] || !(map.fresh[i] || map.sea[i])) break;
        }
      }
    }
    if (ways.isEmpty) return false;
    // Steps over the land from every strait at once, each cell to the
    // strait it is nearest.
    final dist = Uint16List(cells)..fillRange(0, cells, NatureMap.unreached);
    final nearest = Int32List(cells);
    final queue = Queue<int>();
    for (var k = 0; k < ways.length; k++) {
      final i = ways[k].$2;
      if (dist[i] == 0) continue;
      dist[i] = 0;
      nearest[i] = k;
      queue.add(i);
    }
    while (queue.isNotEmpty) {
      final i = queue.removeFirst();
      final x = i % size, y = i ~/ size;
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final u = x + dx, v = y + dy;
        if (u < 0 || v < 0 || u >= size || v >= size) continue;
        final j = v * size + u;
        if (!map.land[j] || p.id[j] != p.id[i]) continue;
        if (dist[j] != NatureMap.unreached) continue;
        dist[j] = dist[i] + 1;
        nearest[j] = nearest[i];
        queue.add(j);
      }
    }
    final near = <int, List<int>>{};
    for (final from in {for (final w in ways) w.$1}) {
      for (final a in here(from)) {
        final i = _cellOf(a);
        if (grown(a) && dist[i] <= reach) {
          (near[nearest[i]] ??= []).add(dist[i]);
        }
      }
    }
    // Straits in turn, the one whose own group is nearest first; then
    // those with the most of the kind nearest them. A group may lie
    // between two straits: each is tried with steps of its own.
    int need(int w) => math.min(want, here(ways[w].$1).length - 2);
    int far(int w) {
      final d = near[w];
      if (d == null || d.length < need(w)) return NatureMap.unreached;
      return (d..sort())[need(w) - 1];
    }

    final order =
        [for (final w in near.keys) (w: w, far: far(w), n: near[w]!.length)]
          ..sort((p, q) {
            if (p.far != q.far) return p.far.compareTo(q.far);
            if (p.n != q.n) return q.n.compareTo(p.n);
            return p.w.compareTo(q.w);
          });
    for (final (:w, far: _, n: _) in order.take(_crossTries)) {
      final (from, i, j) = ways[w];
      final take = need(w);
      if (take < 2) continue;
      final ix = i % size, iy = i ~/ size;
      final steps = shoreSteps(s, (ix, iy));
      int to(Creature a) => steps[_cellOf(a)];
      final fit =
          [
            for (final a in here(from))
              if (grown(a) && to(a) <= reach) a,
          ]..sort((a, b) {
            final d = to(a).compareTo(to(b));
            return d != 0 ? d : a.id.compareTo(b.id);
          });
      if (fit.length < take) continue;
      final go = fit.sublist(0, take);
      if (go.every((a) => a.female == go.first.female)) {
        for (final o in fit.skip(take)) {
          if (o.female != go.first.female) {
            go[take - 1] = o;
            break;
          }
        }
      }
      _setOut(go, (ix, iy), (j % size, j ~/ size), year);
      return true;
    }
    return false;
  }

  /// The straits [_swimOver] tries at the most.
  static const _crossTries = 8;

  /// Animals [go] set out over the water from cell [from] to cell [to] at
  /// the end of [year]: at once, hurrying. Those that followed one of them
  /// stay as a group, after the oldest of them.
  void _setOut(List<Creature> go, (int, int) from, (int, int) to, int year) {
    final going = HashSet<Creature>.identity()..addAll(go);
    final heirs = HashMap<Creature, Creature>.identity();
    for (final a in all) {
      final lead = a.lead;
      if (lead == null || !going.contains(lead) || going.contains(a)) continue;
      final heir = heirs[lead];
      if (heir == null || a.age > heir.age) heirs[lead] = a;
    }
    for (final a in all) {
      final lead = a.lead;
      if (lead == null || !going.contains(lead) || going.contains(a)) continue;
      final heir = heirs[lead]!;
      a.lead = identical(a, heir) ? null : heir;
      heir.home = lead.home;
    }
    for (final a in go) {
      a
        ..lead = null
        ..rest = math.min(a.rest, 0.05)
        ..tx = a.x
        ..ty = a.y
        ..hurry = true
        ..crossing = Crossing(from: from, to: to, until: year + crossYears);
    }
  }

  /// Years till kind [s] is back on piece [c], gone at the end of [year]:
  /// 6 to 18, as [_backIn], but drawn from no random, so that the waiting
  /// changes nothing in a world till someone comes back.
  static int _pieceBackIn(Species s, int c, int year) =>
      _backSoonest.toInt() +
      (s.index * 7 + c * 5 + year * 3) %
          (_backLatest - _backSoonest + 1).toInt();

  /// Kind [s], gone from the whole world, back on every cut-off piece it
  /// lived on that feeds at least one of it; whether any came.
  bool _backToPieces(Species s, Gone g, WorldRandom r) {
    var any = false;
    for (final c in List.of(g.pieces.keys)) {
      final kc = capBy[s]?[c] ?? 0;
      if (kc >= 1 && _placeOn(s, c, kc, r)) {
        g.pieces[c] = null;
        any = true;
      }
    }
    return any;
  }

  /// Newcomers of kind [s] dropped onto piece [c], which feeds [kc] of it,
  /// as the first animals were ([place]): a pair at least, and of both
  /// sexes, or they die out again. Whether any came.
  bool _placeOn(Species s, int c, double kc, WorldRandom r) {
    final at = all.length;
    place(this, s, math.max(2, _round(kc * 0.3)), 3, 6, r, piece: c);
    final came = all.sublist(at);
    if (came.length > 1 && came.every((a) => a.female == came.first.female)) {
      came.last.female = !came.first.female;
    }
    return came.isNotEmpty;
  }

  int _backIn(WorldRandom r) =>
      _round(_backSoonest + r.next() * (_backLatest - _backSoonest));

  /// A herd or pack of kind [s] grown past 1.3 of its largest size splits:
  /// half of it, the leader aside, follows the first of that half to the
  /// nearest good ground of their own.
  void _splitHerds(Species s, List<Creature> live, WorldRandom r) {
    final alive = HashSet<Creature>.identity()..addAll(live);
    final herds = <Creature, List<Creature>>{};
    for (final a in live) {
      final lead = a.lead;
      (herds[lead != null && alive.contains(lead) ? lead : a] ??= []).add(a);
    }
    for (final MapEntry(key: lead, value: herd) in herds.entries) {
      if (herd.length <= s.group.$2 * 1.3) continue;
      final part = [
        for (final a in herd)
          if (!identical(a, lead)) a,
      ].skip(herd.length ~/ 2).toList();
      if (part.isEmpty) continue;
      final head = part.first;
      final home =
          nearGood(this, s, head.x.floor(), head.y.floor(), 5, lead, r) ??
          head.home;
      for (final a in part) {
        a
          ..lead = identical(a, head) ? null : head
          ..home = home;
      }
    }
  }

  /// The year of kind [s] on piece [c] of its land [p], which feeds [kc]
  /// of it and has [here] on it: newcomers, young, sickness and leaving.
  /// [room] keeps whether the kind has ground left anywhere, asked once a
  /// year.
  void _countPiece(
    Species s,
    int c,
    double kc,
    List<Creature> here,
    Pieces p,
    Map<Species, bool> room,
    WorldRandom r,
  ) {
    final nc = here.length;
    final open = c >= 0 && p.open[c];
    // The land beyond the edge is alive too: a thin kind gets newcomers
    // from it, and a female first if it has no grown one. A lone kind
    // with no grown female gets her even where it is not thin: else its
    // males age out together, as the tundra's foxes did.
    final females = here.any((a) => a.female && a.age >= 2);
    final thin = nc < kc * 0.6;
    if (open &&
        (thin || s.solo && nc > 0 && !females && kc >= 1) &&
        r.next() < 0.3) {
      final size = s.solo
          ? 1
          : math.max(1, math.min(s.group.$1, _round(kc - nc)));
      final at = all.length;
      if (arrive(this, s, size, r, piece: c) > 0 && s.solo && !females) {
        all[at].female = true;
      }
    }
    if (nc == 0) return;
    // With no bank left that they can reach, they do not sicken of
    // crowding: they go off to look for water.
    if ((!s.dry || s.seldom) && here.every(_dry)) {
      for (final a in here) {
        a.leaving = true;
        NatureTally.count(tally.leftForWater, s);
        NatureTally.count(tally.thisYear.leftForWater, s);
      }
      return;
    }
    // And a kind with no ground of its own left anywhere goes off as well.
    if (!(room[s] ??= pasture.roomLeft(s))) {
      for (final a in here) {
        a.leaving = true;
        NatureTally.count(tally.leftForLand, s);
        NatureTally.count(tally.thisYear.leftForLand, s);
      }
      return;
    }
    // Where no newcomer comes, the young go on replacing the old even when
    // the land is full, and the oldest give way: else a full piece grows
    // old together and its last mothers die in one year.
    final cut = !open;
    if (nc < kc || cut && nc <= kc + 1) {
      _bear(s, here, kc, cut, r);
    } else if (nc > kc + 1) {
      _thin(s, here, kc, cut, r);
    }
  }

  /// Whether [a] stands on land with no way to a bank.
  bool _dry(Creature a) {
    final size = map.size;
    final x = math.min(size - 1, math.max(0, a.x.floor()));
    final y = math.min(size - 1, math.max(0, a.y.floor()));
    final i = y * size + x;
    return map.land[i] && pasture.drinkSteps[i] >= NatureMap.unreached;
  }

  /// The young of [here], fewer than [kc] or, on [cut] land, about as many:
  /// each year a share of one a life and more the more room is left. A
  /// hungry hunter raises no young; a lone kind's mothers are its females
  /// from two years.
  void _bear(
    Species s,
    List<Creature> here,
    double kc,
    bool cut,
    WorldRandom r,
  ) {
    final nc = here.length;
    final m = hunterOf(s) != null
        ? here.where((a) => a.hunger < Nature.secondsPerYear * 1.5).length
        : nc;
    final room = kc > 0 ? math.max(0.0, 1 - nc / kc) : 0.0;
    final born = m >= 2
        ? (m / s.life + s.r * m * room + r.next()).floor()
        : m > 0 && r.next() < 0.3
        ? 1
        : 0;
    final mothers = s.solo
        ? [
            for (final a in here)
              if (a.female && a.age >= 2) a,
          ]
        : here;
    for (var b = 0; b < born && mothers.isNotEmpty; b++) {
      final p = mothers[(r.next() * mothers.length).floor()];
      final x = p.x + (r.next() - 0.5) * 0.4;
      final y = p.y + (r.next() - 0.5) * 0.4;
      final life = s.life * (0.75 + r.next() * 0.45);
      final female = cut && s.solo ? _sexOfYoung(here, r) : r.next() < 0.5;
      final rest = r.next() * 4;
      add(
        Creature(
          id: newId(),
          species: s,
          x: x,
          y: y,
          tx: p.tx,
          ty: p.ty,
          home: p.home,
          rest: rest,
          age: 0,
          life: life,
          lead: s.solo ? p : p.lead ?? p,
          dir: p.dir,
          axis: p.axis,
          female: female,
          thirstAt: p.thirstAt,
          hurry: p.hurry,
          scared: p.scared,
          fleeing: p.fleeing,
          drinking: p.drinking,
          head: p.head,
        ),
      );
    }
  }

  /// Where no newcomer comes, a lone kind short of one sex raises more
  /// young of that sex: a handful of foxes on an island otherwise dies out
  /// all male. Only those of [here] with two years ahead count: old
  /// mothers about to die are no mothers.
  bool _sexOfYoung(List<Creature> here, WorldRandom r) {
    var grown = 0, females = 0;
    for (final a in here) {
      if (a.life - a.age < 2) continue;
      grown++;
      if (a.female) females++;
    }
    return r.next() < (grown > 0 ? 1 - females / grown : 0.5);
  }

  /// Half of those of [here] over [kc] go each year, all but two. Past 1.3
  /// of [kc] they sicken, the oldest and the youngest first; else whole
  /// groups leave over the edge, those that stay where they are born
  /// aside, and old age takes the rest. On [cut] land a lone kind loses
  /// those of the sex it has more of, and none walk off.
  void _thin(
    Species s,
    List<Creature> here,
    double kc,
    bool cut,
    WorldRandom r,
  ) {
    final nc = here.length;
    var extra = math.min(nc - 2, ((nc - kc) * 0.5).ceil());
    final fem = here.where((a) => a.female).length;
    final pool = cut && s.solo && fem * 2 != nc
        ? [
            for (final a in here)
              if (a.female == fem * 2 > nc) a,
          ]
        : here;
    if (nc > kc * 1.3) {
      // Too many: sickness takes the old and the young first, give or take
      // a quarter of a year each.
      final middle = s.life / 2;
      final weak = [
        for (final a in pool)
          if (!a.leaving) (a, (a.age - middle).abs() + (r.next() - 0.5) * 0.5),
      ];
      weak.sort((p, q) {
        final d = q.$2.compareTo(p.$2);
        return d != 0 ? d : p.$1.id.compareTo(q.$1.id);
      });
      final n = math.min(extra, weak.length);
      remove({for (final (a, _) in weak.take(n)) a});
      if (n > 0) {
        NatureTally.count(tally.sick, s, n);
        NatureTally.count(tally.thisYear.sick, s, n);
      }
      return;
    }
    if (!s.stay && identical(pool, here) && extra > 0) {
      final groups = <Creature, List<Creature>>{};
      for (final a in here) {
        (groups[a.lead ?? a] ??= []).add(a);
      }
      final order = groups.values.toList();
      for (var i = order.length - 1; i > 0; i--) {
        final j = (r.next() * (i + 1)).floor();
        final t = order[i];
        order[i] = order[j];
        order[j] = t;
      }
      for (final g in order) {
        if (extra <= 0) break;
        if (g.length > extra + 1) continue;
        for (final a in g) {
          a
            ..leaving = true
            ..rest = math.min(a.rest, 1);
        }
        extra -= g.length;
      }
    }
    if (extra <= 0) return;
    final old =
        [
          for (final a in pool)
            if (!a.leaving) a,
        ]..sort((p, q) {
          final d = q.age.compareTo(p.age);
          return d != 0 ? d : p.id.compareTo(q.id);
        });
    remove(old.take(extra).toSet());
  }

  // --- disk -----------------------------------------------------------------

  /// The animals and everything their year reads from one year to the
  /// next; pieces of land by their number, kinds by name.
  Map<String, Object?> toJson() => {
    'nextId': nextId,
    'all': [for (final a in all) a.toJson()],
    'capBy': {
      for (final MapEntry(key: s, value: by) in capBy.entries)
        s.name: [
          for (final MapEntry(key: c, value: k) in by.entries) [c, k],
        ],
    },
    'foodRatio': {
      for (final MapEntry(key: s, value: v) in foodRatio.entries) s.name: v,
    },
    'per': {for (final MapEntry(key: s, value: v) in per.entries) s.name: v},
    'baseFood': baseFood == null
        ? null
        : {
            for (final MapEntry(key: s, value: v) in baseFood!.entries)
              s.name: v,
          },
    'gone': {
      for (final MapEntry(key: s, value: g) in gone.entries) s.name: g.toJson(),
    },
    'history': [
      for (final year in history)
        {for (final MapEntry(key: s, value: n) in year.entries) s.name: n},
    ],
  };
}

/// JavaScript's `Math.round`, as the sketch counts: halves go up.
int _round(double v) => (v + 0.5).floor();
