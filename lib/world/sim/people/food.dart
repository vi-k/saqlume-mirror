import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../nature/creature.dart';
import '../nature/nature.dart';
import '../nature/nature_map.dart';
import '../nature/nature_tally.dart';
import '../nature/species.dart';
import '../preset.dart';
import '../world_land.dart';
import '../world_random.dart';
import 'drink_map.dart';
import 'fog.dart';
import 'knowledge.dart';
import 'life_tally.dart';
import 'people_map.dart';
import 'person.dart';
import 'tribe.dart';

/// What people eat. Written by case name.
///
/// [worth] is how long a helping keeps a person fed, in seconds of the
/// sketch: `Nature.secondsPerYear` of them a year. The first eight lie on
/// the land as a stock of each cell ([FoodStock]); [smallGame] and [game]
/// are animals of nature.
enum Food {
  berries(2.5, sorts: ['red', 'black', 'blue', 'white']),
  fruit(4),
  mushrooms(3, sorts: ['redCap', 'white', 'brown', 'yellow', 'spotted']),
  roots(3),
  shellfish(4),
  fish(5),
  insects(1.5),
  eggs(4),

  /// Hares, marmots, rabbits and the like: one grown person catches them
  /// with no danger. A catch is worth a helping for each of the animal's
  /// [Species.meat].
  smallGame(12),

  /// The big animals, hunted together.
  game(30);

  const Food(this.worth, {this.sorts = const []});

  /// Seconds a helping keeps a person fed.
  final double worth;

  /// The names of the sorts of this food, for the chronicle's words; empty
  /// for a food of one sort.
  final List<String> sorts;

  /// Whether some sorts of it are poison: berries and mushrooms.
  bool get poisonable => sorts.isNotEmpty;

  /// Whether it lies on the land as a stock of each cell.
  bool get stocked => index < _stocked;

  static const _stocked = 8;
}

/// What people ate and what it cost them, counted while the world runs and
/// not written: the cases and the acceptance read it.
final class FoodTally {
  /// Seconds of being fed each food gave.
  final eaten = <Food, double>{};

  /// How many died of hunger.
  var starved = 0;

  /// How many fell ill of poison, and how many of them died.
  var poisoned = 0, diedOfPoison = 0;

  /// How many small animals were caught.
  var caught = 0;
}

/// One meal: who ate what of which sort where, and whether it was poison.
typedef Meal = ({Person person, Food food, int sort, int cell, bool poisoned});

/// The food lying on the land for people: a stock of each cell for each
/// [Food.stocked] food, which people eat and which grows back.
///
/// The most a cell carries is read off the land and nature once a year
/// ([year]): berries where the land has bushes or berries, fruit under a
/// grown fruit tree, mushrooms in the wood, roots on open ground, shellfish
/// by the sea, fish by the sea and by fresh water (less by a small one),
/// insects on all the land, eggs by the water in spring. Only the cells eaten grow back, a step at a time
/// ([regrow]); only they are written ([toJson]).
///
/// Berries and mushrooms come in sorts, each cell of its own ([sortOf]);
/// some sorts are poison ([poisonous]), drawn once for the world when the
/// first people come and the same for every tribe after.
final class FoodStock {
  FoodStock._(this._cells, this._seed, this._poison)
    : _most = Float64List(_cells * Food._stocked),
      _stock = Float64List(_cells * Food._stocked),
      _isEaten = Uint8List(_cells);

  /// The stock of the land of [m] and [n] as the first people find it, all
  /// of it there; the sorts and the poison drawn from [r].
  factory FoodStock.start(PeopleMap m, Nature n, WorldRandom r) {
    final seed = r.nextInt(1 << 30);
    final berry = r.nextInt(Food.berries.sorts.length);
    final first = r.nextInt(Food.mushrooms.sorts.length);
    var second = r.nextInt(Food.mushrooms.sorts.length - 1);
    if (second >= first) second++;
    final stock = FoodStock._(m.size * m.size, seed, {
      Food.berries: {berry},
      Food.mushrooms: {first, second},
    });
    stock.year(m, n);
    return stock;
  }

  /// Reads a stock written by [toJson] for the land of [m] and [n]. Bad
  /// input may throw any error.
  factory FoodStock.fromJson(Map<String, Object?> json, PeopleMap m, Nature n) {
    final poison = json['poison']! as Map<String, Object?>;
    final stock = FoodStock._(m.size * m.size, json['seed']! as int, {
      for (final f in [Food.berries, Food.mushrooms])
        f: {
          for (final s in poison[f.name]! as List<Object?>)
            RangeError.checkValueInInterval(s! as int, 0, f.sorts.length - 1),
        },
    })..year(m, n);
    // A food of a name not known now is let go; one not written is whole.
    final eaten = json['eaten'] as Map<String, Object?>? ?? const {};
    for (final MapEntry(:key, :value) in eaten.entries) {
      final f = Food.values.asNameMap()[key];
      if (f == null || !f.stocked) continue;
      final cells = value! as List<Object?>;
      for (var k = 0; k + 1 < cells.length; k += 2) {
        final i = cells[k]! as int;
        RangeError.checkValueInInterval(i, 0, stock._cells - 1);
        final v = (cells[k + 1]! as num).toDouble();
        if (!v.isFinite) throw FormatException('food: not finite', v);
        final at = f.index * stock._cells + i;
        stock._stock[at] = v.clamp(0, stock._most[at]);
        stock._markEaten(i);
      }
    }
    stock._dropFull();
    return stock;
  }

  final int _cells;

  /// What the sorts of cells are drawn from.
  final int _seed;

  /// The poison sorts of each poisonable food.
  final Map<Food, Set<int>> _poison;

  /// The most and the stock of each food on each cell, food by food.
  final Float64List _most, _stock;

  /// Whether each cell has been eaten and not grown back yet, and those
  /// cells, the first eaten first.
  final Uint8List _isEaten;
  final _eaten = <int>[];

  /// Whether it is spring, the first quarter of the year: eggs are only
  /// found then. The people set it each step.
  var spring = true;

  /// The years an eaten cell takes to grow back whole, from nothing.
  static const _regrowYears = 2.0;

  /// The share of a cell's berries or fruit ([WorldLand.fruit]) that is a
  /// helping each; the fruit of a tree that grew after the start.
  static const _fruitShare = 1.5;
  static const _grownFruit = 6.0;

  /// Helpings on a cell of each kind, at most.
  static const _forestMushrooms = 4.0, _edgeMushrooms = 3.0;

  /// The least grass the land grows of itself ([WorldLand.grassMax]) for
  /// mushrooms to grow on it: the wood of every preset but the desert's.
  static const _dampGround = 0.1;
  static const _roots = 4.0;
  static const _shellfish = 5.0, _freshFish = 4.0, _seaFish = 3.0;

  /// The cells of fresh water, side to side, that carry all the fish they
  /// can: a smaller water, an oasis or a stream, carries its share.
  static const _fishWater = 20;
  static const _insects = 1.0, _openInsects = 2.0, _rockInsects = 0.5;
  static const _eggs = 2.0;

  /// The most of [f] cell [i] carries this year; 0 for a food not stocked.
  double most(Food f, int i) => f.stocked ? _most[f.index * _cells + i] : 0;

  /// The stock of [f] on cell [i] now: 0 for eggs but in [spring], and for
  /// a food not stocked.
  double of(Food f, int i) {
    if (!f.stocked || (f == Food.eggs && !spring)) return 0;
    return _stock[f.index * _cells + i];
  }

  /// Takes up to [want] helpings of [f] off cell [i]; returns how many it
  /// took.
  double take(Food f, int i, double want) {
    final have = of(f, i);
    if (have <= 0 || want <= 0) return 0;
    final got = math.min(have, want);
    final at = f.index * _cells + i;
    _stock[at] = got == have ? 0 : have - got;
    _markEaten(i);
    return got;
  }

  /// The cells eaten and not grown back yet, the first eaten first.
  Iterable<int> get eatenCells => _eaten.skip(0);

  /// The share of cell [i]'s food still on it, by [Food.worth]: 1 for a
  /// cell not eaten or carrying nothing. Eggs, which come and go with the
  /// year, count for nothing.
  double left(int i) {
    if (_isEaten[i] == 0) return 1;
    var whole = 0.0, have = 0.0;
    for (var f = 0; f < Food.eggs.index; f++) {
      final worth = Food.values[f].worth, at = f * _cells + i;
      whole += _most[at] * worth;
      have += _stock[at] * worth;
    }
    return whole > 0 ? have / whole : 1;
  }

  void _markEaten(int i) {
    if (_isEaten[i] != 0) return;
    _isEaten[i] = 1;
    _eaten.add(i);
  }

  /// Grows the eaten cells back over [dt] seconds: from nothing to the
  /// most in two years. Eggs come back only with the year ([year]).
  void regrow(double dt) {
    if (_eaten.isEmpty) return;
    final share = dt / (_regrowYears * Nature.secondsPerYear);
    final eaten = _eaten, stock = _stock, mostOf = _most, cells = _cells;
    // Grows each cell, then keeps it only if it still lacks some: the
    // cells that came to all they carry are let go ([_dropFull]) in the
    // same pass.
    var kept = 0;
    for (var k = 0; k < eaten.length; k++) {
      final i = eaten[k];
      var full = true;
      for (var f = 0; f < Food._stocked; f++) {
        final at = f * cells + i;
        final most = mostOf[at];
        if (f < Food.eggs.index && stock[at] < most) {
          stock[at] = math.min(most, stock[at] + most * share);
        }
        if (stock[at] < most) full = false;
      }
      if (full) {
        _isEaten[i] = 0;
      } else {
        eaten[kept++] = i;
      }
    }
    eaten.length = kept;
  }

  /// Lets go of the eaten cells that have all they can carry.
  void _dropFull() {
    _eaten.removeWhere((i) {
      for (var f = 0; f < Food._stocked; f++) {
        final at = f * _cells + i;
        if (_stock[at] < _most[at]) return false;
      }
      _isEaten[i] = 0;
      return true;
    });
  }

  /// A year begins: the most each cell carries is read anew off the land
  /// of [m] and the nature [n] as they stand now ([follow]), and the eggs
  /// are laid anew.
  void year(PeopleMap m, Nature n) => _read(m, n, eggs: true);

  /// Follows the land of [m] and the nature [n] through the year: where
  /// they may have changed since the last call, a fire or the volcano on
  /// now or on the last call, the land or nature new, or an act of people
  /// ([Nature.peopleActs]), the most each cell carries is read anew, so
  /// that a burnt cell bears no berries from the step it burns. The stock
  /// of the land so is always what a stock read back ([FoodStock.fromJson])
  /// on the land as it stands has. The people call it each step, first.
  void follow(PeopleMap m, Nature n) {
    final changing = n.fire.burning || n.volcano.active;
    if (_changing ||
        changing ||
        !identical(m, _followed) ||
        !identical(n, _nature) ||
        n.peopleActs != _acts) {
      _read(m, n, eggs: false);
    }
    _changing = changing;
    _followed = m;
    _nature = n;
    _acts = n.peopleActs;
  }

  /// What [follow] saw on its last call; nothing at first, so that its
  /// first call reads the land.
  var _changing = false;
  PeopleMap? _followed;
  Nature? _nature;
  var _acts = 0;

  /// The fish of fresh water by each cell ([_freshFishOf]) of
  /// [_watersOf].
  Float64List? _fish;
  NatureMap? _watersOf;

  /// Reads the most each cell carries off [m] and [n]: a cell not eaten
  /// carries its most, an eaten one keeps what it has if no more than the
  /// most; the eggs too where [eggs] is false, laid anew where it is true.
  void _read(PeopleMap m, Nature n, {required bool eggs}) {
    final land = m.land;
    final pasture = n.pasture, forest = n.forest, coast = n.map.coast;
    final habitat = pasture.habitat,
        walk = m.walk,
        afloat = m.afloat,
        drink = m.drinkSteps;
    final fruit = land.fruit, tree = land.tree, grassMax = land.grassMax;
    final ash = forest.ash, lava = forest.lava, ashfall = forest.ashfall;
    if (!identical(_watersOf, n.map)) {
      _fish = _freshFishOf(_waters(n.map.fresh, m.size), m.size);
      _watersOf = n.map;
    }
    final fish = _fish!, most = _most, cells = _cells;
    final stock = _stock, isEaten = _isEaten;
    final berries = Food.berries.index * cells,
        fruits = Food.fruit.index * cells,
        mushrooms = Food.mushrooms.index * cells,
        roots = Food.roots.index * cells,
        shellfish = Food.shellfish.index * cells,
        fishes = Food.fish.index * cells,
        insects = Food.insects.index * cells,
        laid = Food.eggs.index * cells;
    // Each cell in one pass: its most of each food, then its stock.
    for (var i = 0; i < cells; i++) {
      for (var at = i; at < most.length; at += cells) {
        most[at] = 0;
      }
      if (walk[i] && !afloat[i]) {
        final h = habitat[i];
        final burnt = ash[i] > 0 || lava[i] > 0 || ashfall[i] > 0;
        if (h != null && !burnt) {
          if (fruit[i] > 0 && tree[i]?.kind != TreeKind.fruit) {
            most[berries + i] = fruit[i] * _fruitShare;
          }
          if (h == Habitat.grove) {
            most[fruits + i] = fruit[i] > 0
                ? fruit[i] * _fruitShare
                : _grownFruit;
          }
        }
        // Mushrooms want damp ground: none where the land grows almost no
        // grass of itself (the desert's).
        if (grassMax[i] >= _dampGround) {
          if (h == Habitat.forest) {
            most[mushrooms + i] = _forestMushrooms;
          } else if (h == Habitat.edge) {
            most[mushrooms + i] = _edgeMushrooms;
          }
        }
        if (h == Habitat.meadow || h == Habitat.edge || h == Habitat.sand) {
          most[roots + i] = _roots * pasture.grassMax[i];
        }
        final shore = coast[i];
        if (shore) most[shellfish + i] = _shellfish;
        most[fishes + i] = math.max(fish[i], shore ? _seaFish : 0);
        most[insects + i] = switch (h) {
          Habitat.sand || Habitat.meadow => _openInsects,
          Habitat.rock => _rockInsects,
          null => 0,
          _ => _insects,
        };
        // Birds nest on the shore: beside fresh water or the sea.
        if (h != null && (drink[i] <= 1 || shore)) most[laid + i] = _eggs;
      }
      if (isEaten[i] == 0) {
        for (var at = i; at < most.length; at += cells) {
          stock[at] = most[at];
        }
        continue;
      }
      for (var at = i; at < most.length; at += cells) {
        stock[at] = eggs && at == laid + i
            ? most[at]
            : math.min(stock[at], most[at]);
      }
    }
    _dropFull();
  }

  /// The fish of fresh water each cell of a map [size] across has by it,
  /// from the bodies of fresh water [water] ([_waters]): the more, the
  /// larger the largest body on the cell or beside it ([_waterBy]).
  static Float64List _freshFishOf(Int32List water, int size) {
    final fish = Float64List(water.length);
    for (var i = 0; i < water.length; i++) {
      final by = _waterBy(water, i, size);
      if (by > 0) fish[i] = _freshFish * math.min(1, by / _fishWater);
    }
    return fish;
  }

  /// The cells of the body of [fresh] water (side to side) each cell is
  /// of; 0 off the water.
  static Int32List _waters(List<bool> fresh, int size) {
    final cells = Int32List(fresh.length);
    final queue = <int>[];
    for (var s = 0; s < fresh.length; s++) {
      if (!fresh[s] || cells[s] != 0) continue;
      queue
        ..clear()
        ..add(s);
      cells[s] = -1;
      for (var h = 0; h < queue.length; h++) {
        final i = queue[h], x = i % size;
        for (final j in [
          if (x > 0) i - 1,
          if (x < size - 1) i + 1,
          if (i >= size) i - size,
          if (i < size * (size - 1)) i + size,
        ]) {
          if (fresh[j] && cells[j] == 0) {
            cells[j] = -1;
            queue.add(j);
          }
        }
      }
      for (final i in queue) {
        cells[i] = queue.length;
      }
    }
    return cells;
  }

  /// The largest body of fresh water of [water] on cell [i] or beside it;
  /// 0 where none is.
  static int _waterBy(Int32List water, int i, int size) {
    final x = i % size;
    var most = water[i];
    for (final j in [
      if (x > 0) i - 1,
      if (x < size - 1) i + 1,
      if (i >= size) i - size,
      if (i < size * (size - 1)) i + size,
    ]) {
      most = math.max(most, water[j]);
    }
    return most;
  }

  /// The sort of [f] on cell [i]: drawn for the cell from the world's
  /// seed, the same each time; 0 for a food of one sort.
  int sortOf(Food f, int i) {
    if (!f.poisonable) return 0;
    var h =
        (i * 0x9E3779B1 + _seed * 0x85EBCA77 + f.index * 0xC2B2AE3D) &
        0xFFFFFFFF;
    h = ((h ^ (h >>> 16)) * 0x7FEB352D) & 0xFFFFFFFF;
    h = ((h ^ (h >>> 15)) * 0x846CA68B) & 0xFFFFFFFF;
    h ^= h >>> 16;
    return h % f.sorts.length;
  }

  /// Whether the sort [sort] of [f] is poison in this world.
  bool poisonous(Food f, int sort) => _poison[f]?.contains(sort) ?? false;

  /// Makes the sort [sort] of [f] poison or not: for tests.
  @visibleForTesting
  void setPoisonous(Food f, int sort, {required bool poisonous}) {
    final sorts = _poison.putIfAbsent(f, () => {});
    poisonous ? sorts.add(sort) : sorts.remove(sort);
  }

  /// The world's sorts and poison, and what is eaten off the land: for
  /// each food by name, the cells that carry less than their most, each
  /// its index and its stock; a food with none is left out.
  Map<String, Object?> toJson() {
    final cells = [..._eaten]..sort();
    final eaten = <String, Object?>{};
    for (final f in Food.values) {
      if (!f.stocked) continue;
      final at = f.index * _cells;
      final less = [
        for (final i in cells)
          if (_stock[at + i] < _most[at + i]) ...[i, _stock[at + i]],
      ];
      if (less.isNotEmpty) eaten[f.name] = less;
    }
    return {
      'seed': _seed,
      'poison': {
        for (final f in [Food.berries, Food.mushrooms])
          f.name: [...?_poison[f]]..sort(),
      },
      'eaten': eaten,
    };
  }
}

/// The eating of a tribe for one step of the people: who goes for food,
/// what they eat, who falls ill or starves, and what the witnesses bring
/// to the camp.
final class Feeding {
  Feeding({
    required this.stock,
    required this.map,
    required this.nature,
    required this.tribe,
    required this.fog,
    required this.random,
    required this.year,
    required this.tally,
    this.onMeal,
    this.shun,
    this.hot,
    this.hunt,
    this.drink,
    this.lives,
    this.settled = false,
  });

  final FoodStock stock;
  final PeopleMap map;
  final Nature nature;
  final Tribe tribe;
  final Fog? fog;
  final WorldRandom random;

  /// The year of the world, for what is learnt.
  final int year;

  final FoodTally tally;

  /// Told of every meal: for tests.
  final void Function(Meal meal)? onMeal;

  /// Whether people keep off a cell, for an animal they know is too
  /// dangerous for one alone near it: no food is gone for there, but by
  /// one hungry past [desperate].
  final bool Function(int cell)? shun;

  /// Whether a cell burns or its lava glows: no food is gone for there by
  /// anyone.
  final bool Function(int cell)? hot;

  /// Sends a party with [Person] after big game, if one is worth more than
  /// the food worth most on the land, of the given worth for the way
  /// ([_best]), or, `craving`, after any for want of meat ([meatWant]);
  /// whether it went. The big game, once near, is the hunt's to decide,
  /// not [chase]'s or [arrive]'s.
  final bool Function(Person p, double worth, {bool craving})? hunt;

  /// Where people drink: with it they thirst, go to drink in time
  /// ([thirsty]) and die of thirst ([after]), and go for food only with
  /// water in reach ([_best]). Without it no one thirsts.
  final DrinkMap? drink;

  /// Where the dead of thirst are counted ([LifeTally.thirst]).
  final LifeTally? lives;

  /// Whether the tribe is settled: a roof of its own stands whole at its
  /// camp ([People.settledAt]). Its grown people go for food up to
  /// [homeReach] steps from the camp, not [reach]; where it has children,
  /// the grown, not past [desperate], leave them the land within
  /// [_childRound] steps of the camp ([_best]): children look for food
  /// only round the grown person nearest, often at the camp. In the
  /// acceptance of 2026-11-10 children starved at settled camps without
  /// it; letting the grown take that land where there is no other brought
  /// the hunger back, 0.086 to 0.132 in the probe
  /// (`docs/records/2026-11-10-world-settled-report.md`).
  final bool settled;

  /// Whether the tribe has children ([settled]).
  late final bool _withChildren = tribe.people.any((q) => q.child);

  /// Those who died this step, taken out of the tribe by [after].
  final _dead = <Person>{};

  /// Seconds of hunger past which a person eats, and past which a grown
  /// person and a child die.
  static const hungry = 0.4 * Nature.secondsPerYear;
  static const _starveGrown = 2 * Nature.secondsPerYear;
  static const _starveChild = 1.5 * Nature.secondsPerYear;

  /// Seconds of hunger past which a person goes for food by an animal they
  /// know too dangerous ([shun]) rather than starve: hungry, and as long
  /// again as the way out to the farthest food ([reach]). The same in a
  /// [settled] tribe, whose grown go farther ([homeReach]): kept so on
  /// purpose, the acceptance of 2026-11-10 took its hunger gate with it
  /// (`docs/records/2026-11-10-world-settled-report.md`).
  static const desperate = hungry + reach / Person.speed;

  /// Seconds without meat ([Person.meatless]) past which a grown person,
  /// sated, well and at the camp, on the way to it or gathering, calls a
  /// hunt for want of it: half a year. Meat is a taste and a want, not
  /// only food.
  static const meatWant = 0.5 * Nature.secondsPerYear;

  /// Seconds between the calls of one who wants meat and found no party:
  /// about five steps.
  static const cravingEvery = 1.0;

  /// How many steps from the camp a grown person goes for food; how far
  /// round a grown person a child looks; how far round the place they
  /// stand someone looks who came out and found nothing.
  static const reach = 6, _childRound = 4, _onRound = 3;

  /// How many steps from the camp a grown person of a [settled] tribe goes
  /// for food, in place of [reach]: one at home lives off the land round
  /// it farther out rather than move. Nine by the probe of 2026-11-10, 36
  /// worlds of nine presets at usual water: with [homeRound] 9 and
  /// [People.homeMargin] 0.5 a settlement stood at the end in 17 of the 26
  /// cold and mild worlds with trees and a living tribe, against 11
  /// before, starved deaths per 100 person-years 0.116 against 0.120; 12
  /// settled no more and starved more (0.141). See
  /// `docs/records/2026-11-10-world-settled-report.md`.
  static const homeReach = 9;

  /// How many steps of the way from its camp a [settled] tribe counts the
  /// food it has in hand ([Tribe.foodWithin]): the land its grown people
  /// go to ([homeReach]). Counted on six steps, the probe of 2026-11-10
  /// settled no more than before (9 of 26 worlds): a tribe that walks far
  /// but counts near leaves as soon.
  static const homeRound = homeReach;

  /// How many steps from the camp [p] goes for food: [homeReach] for a
  /// grown person of a [settled] tribe, [reach] otherwise.
  int _reachOf(Person p) => settled && !p.child ? homeReach : reach;

  /// How far from the camp small game is looked for, and hunters keep
  /// after it: [homeReach] in a [settled] tribe, [reach] otherwise.
  int get _gameReach => settled ? homeReach : reach;

  /// The least of a food on a cell worth going for, in helpings.
  static const _least = 0.25;

  /// The share of the poisoned who die; how long the rest are sick, at
  /// least and at most, in seconds.
  static const _poisonDeath = 0.25;
  static const _sickFrom = 1.0, _sickTo = 2.0;

  /// How near a hunter must come to small game to catch it, in cells.
  static const _catch = 1.0;

  /// The foods of the land, the most worth first.
  static final _byWorth =
      [
        for (final f in Food.values)
          if (f.stocked) f,
      ]..sort((a, b) {
        final byWorth = b.worth.compareTo(a.worth);
        return byWorth != 0 ? byWorth : a.index.compareTo(b.index);
      });

  /// Whether [s] is small game: an animal of little meat that hunts none.
  static bool smallGame(Species s) => s.meat <= 1 && !s.hunter;

  bool isHungry(Person p) => p.hunger > hungry;

  /// Whether [p] must go to drink now: their thirst and the walk to the
  /// nearer of the water ([DrinkMap.nearest]) and the camp, with
  /// [Thirst.spare] cells over, come to their [Thirst.limit]. The camp
  /// counts only where people drink there ([Tribe.drinksAtCamp]). Never
  /// without [drink].
  bool thirsty(Person p) => _thirsty(p, map.waysTo(tribe.camp));

  bool _thirsty(Person p, List<int> ways) {
    final drink = this.drink;
    if (drink == null) return false;
    return drink.thirsty(
      p,
      tribe.drinksAtCamp(drink.drinks) ? ways : null,
      vessels: tribe.knowsVessels,
    );
  }

  /// [p] came where they went to drink, and drank, keeping what water they
  /// carry: hungry and not [thirsty], they go on to food near by
  /// ([_seek]). Returns whether they went; if not, they go back to the
  /// camp.
  bool drank(Person p) {
    final here = p.y.floor() * map.size + p.x.floor();
    if (drink?.drinks[here] ?? false) p.thirst = math.min(p.thirst, 0);
    if (!isHungry(p) || p.sick > 0 || _dead.contains(p)) return false;
    if (thirsty(p)) return false;
    return _seek(p);
  }

  /// How many steps from the camp [p] may scout: as far as they walk before
  /// they would starve, less two for the way, since they eat out there and
  /// come back fed ([arrive]); never under [_scoutLeast].
  int scoutReach(Person p) => math.max(
    _scoutLeast,
    ((_starveGrown - p.hunger) * Person.speed - _scoutSpare).floor(),
  );

  static const _scoutLeast = 6;

  /// The steps a scout keeps in hand, out and back.
  static const _scoutSpare = 2;

  /// Whether the tribe has less food in the seen land round its camp than
  /// it eats in two years ([Tribe.foodAround]); in a [settled] tribe, in
  /// the seen land its grown people walk to ([Tribe.foodWithin],
  /// [homeRound] steps of the way).
  bool lowOnFood() {
    final two = tribe.people.length * 2 * Nature.secondsPerYear;
    final seen = fog?.isSeen;
    return (settled
            ? tribe.foodWithin(
                tribe.camp,
                map,
                stock,
                steps: homeRound,
                seen: seen,
                enough: two,
              )
            : tribe.foodAround(tribe.camp, map, stock, seen: seen)) <
        two;
  }

  /// Sets [p], whose rest at the camp is over, out for food when hungry:
  /// to the food worth most for the way to it ([Food.worth] over one and
  /// the steps), among the land seen. A grown person goes up to [reach]
  /// steps from the camp, [homeReach] in a [settled] tribe, for small game
  /// too; a child round the grown person nearest. Returns whether [p]
  /// went.
  bool setOut(Person p) {
    if (!isHungry(p)) return false;
    final size = map.size;
    if (p.child) {
      final from = _grownCell(p);
      final cx = p.x.floor(), cy = p.y.floor();
      return _go(
        p,
        _best(
          p,
          from % size,
          from ~/ size,
          _childRound,
          (i) => (i % size - cx).abs() + (i ~/ size - cy).abs(),
          _childRound,
          game: false,
          // Steps from the child, not from the grown person.
          nearFirst: false,
        ),
      );
    }
    final ways = map.waysTo(tribe.camp);
    final reach = _reachOf(p);
    final goal = _best(
      p,
      tribe.camp % size,
      tribe.camp ~/ size,
      reach,
      (i) => ways[i],
      reach,
      game: true,
    );
    if (hunt?.call(p, goal?.score ?? 0) ?? false) return true;
    return _go(p, goal);
  }

  /// [p] came where they went: a hunter catches the animal if it is near;
  /// a hungry person eats what the cell has, but in a cell that burns or
  /// glows ([hot]), and where it has too little goes on to food near by,
  /// unless [thirsty].
  /// Returns whether [p] went on.
  bool arrive(Person p) {
    if (p.task == Task.hunt) {
      final a = _preyOf(p);
      // Big game is the hunt's: the party waits on it.
      if (a != null && !smallGame(a.species)) return true;
      p.prey = null;
      if (a != null && _distance(p, a) <= 1.5 * _catch) _take(p, a);
    }
    if (!isHungry(p) || _dead.contains(p)) return false;
    final size = map.size;
    final here = p.y.floor() * size + p.x.floor();
    final hot = this.hot;
    if (hot == null || !hot(here)) _eat(p, here);
    if (!isHungry(p) || p.sick > 0 || _dead.contains(p)) return false;
    // The thirsty go to drink first ([after]).
    if (thirsty(p)) return false;
    return _seek(p, not: here);
  }

  /// Sends hungry [p] on to food within [_onRound] cells of where they
  /// stand, never to cell [not], or, grown, with a party after big game
  /// near the camp worth more ([hunt]); returns whether [p] went.
  bool _seek(Person p, {int not = -1}) {
    final size = map.size;
    final cx = p.x.floor(), cy = p.y.floor();
    final goal = _best(
      p,
      cx,
      cy,
      _onRound,
      (i) => (i % size - cx).abs() + (i ~/ size - cy).abs(),
      2 * _onRound,
      game: !p.child,
      not: not,
    );
    // Not only one whose rest at the camp is over calls a hunt.
    if (!p.child &&
        (p.task == Task.home || p.task == Task.gather || p.task == Task.rest) &&
        (hunt?.call(p, goal?.score ?? 0) ?? false)) {
      return true;
    }
    return _go(p, goal);
  }

  /// Hunters go after their animal where it is now, and catch it when they
  /// come near; one gone, or gone off past twice [reach] steps from the
  /// camp ([homeReach] in a [settled] tribe), they give up: for other food
  /// near by while hungry ([_seek]), back to the camp otherwise.
  void chase() {
    final size = map.size;
    final ways = map.waysTo(tribe.camp);
    final piece = map.pieces.id[tribe.camp];
    for (final p in tribe.people) {
      if (p.task != Task.hunt || p.prey == null) continue;
      if (p.sick > 0 || p.rest > 0) continue;
      final a = _preyOf(p);
      if (a != null && smallGame(a.species) && _distance(p, a) <= _catch) {
        _take(p, a);
        _home(p);
        continue;
      }
      final at = a == null ? -1 : cellAt(a.x, a.y, size);
      if (a == null ||
          !map.walk[at] ||
          map.pieces.id[at] != piece ||
          ways[at] > 2 * _gameReach) {
        p.prey = null;
        if (!isHungry(p) || !_seek(p)) _home(p);
        continue;
      }
      p
        ..tx = a.x
        ..ty = a.y;
    }
  }

  /// The end of the step: hunger and the want of meat grow by [dt], one
  /// long without meat calls a hunt ([meatWant]) and the sick get better;
  /// the hungry on the way home, or out to where there is no food, look
  /// for food near by as they go, a hungry scout eats where they pass
  /// and turns back while they still can, and a mover, or a gatherer past
  /// [desperate], eats where they pass, a mover also at the landing where
  /// they wait for a raft ([PeopleMap.landing]); the starved are gone.
  /// Where they [drink], thirst grows by [dt] but where they drink or at
  /// the camp of a tribe with vessels; the thirsty ([thirsty]) are sent
  /// for no food and call no hunt, turn to water or the camp ([_turn]) and
  /// rest no more out there, and one past their [Thirst.limit] dies of
  /// thirst; the dead are gone, and whoever stands at the camp tells the
  /// tribe what they saw. Returns what the tribe learnt for the first time
  /// of poison, of danger, of hunting and of what is safe to eat.
  List<Known> after(double dt) {
    final hot = this.hot;
    final drink = this.drink;
    final ways = drink == null ? null : map.waysTo(tribe.camp);
    for (final p in tribe.people) {
      // The dead of the step neither hunger nor eat.
      if (_dead.contains(p)) continue;
      if (p.hurt > 0) p.hurt = math.max(0, p.hurt - dt);
      final here = p.y.floor() * map.size + p.x.floor();
      // No one eats in a cell that burns or glows.
      final cool = hot == null || !hot(here);
      final fed = !isHungry(p), sick = p.sick > 0;
      final moved = p.px.floor() != p.x.floor() || p.py.floor() != p.y.floor();
      p.hunger += dt;
      p.meatless += dt;
      // The hungry eat what they carry first.
      if (p.pack > 0 && isHungry(p)) {
        final ate = math.min(p.pack, p.hunger);
        p
          ..hunger -= ate
          ..pack -= ate;
      }
      if (sick) p.sick = math.max(0, p.sick - dt);
      // The thirsty are not sent for food: they go to drink first.
      final dry = ways != null && _thirsty(p, ways);
      // Hungry on the way home, building or out with no food ahead: food
      // near by first, looked for when hunger comes on, when the sickness
      // is over and on each new cell; a builder's poles wait. The hurt go
      // home and stay there.
      if ((fed || sick || moved) &&
          !dry &&
          isHungry(p) &&
          p.sick <= 0 &&
          p.hurt <= 0 &&
          (p.task == Task.home ||
              p.task == Task.build ||
              p.task == Task.dig ||
              p.task == Task.raft ||
              p.task == Task.quarry ||
              (p.task == Task.gather && !_foodAt(p, _goalCell(p))))) {
        _seek(p);
      }
      // A hungry scout forages on the way: eats on each new cell, and goes
      // on while the way back is still shorter than their hunger lets
      // them walk; past that, food near by or the camp.
      if (moved && isHungry(p) && p.sick <= 0 && p.task == Task.scout) {
        if (cool) _eat(p, here);
        final back = map.waysTo(tribe.camp)[here] / Person.speed;
        if (!_dead.contains(p) &&
            p.sick <= 0 &&
            p.hunger + back > _starveGrown - _scoutSpare / Person.speed &&
            (dry || !_seek(p))) {
          _home(p);
        }
      }
      // A gatherer past [desperate], whose way to the food runs long round
      // what they cannot cross, eats what the cells they pass have.
      if (moved &&
          cool &&
          p.hunger > desperate &&
          p.sick <= 0 &&
          p.task == Task.gather) {
        _eat(p, here);
      }
      // A hungry mover waiting at a landing for a raft eats what the cell
      // has as they wait: going for food would cost them their place in
      // its queue.
      if (!moved &&
          cool &&
          isHungry(p) &&
          p.sick <= 0 &&
          p.task == Task.move &&
          map.landing(here)) {
        _eat(p, here);
      }
      // A hungry mover eats where they pass on the way to the new camp, and
      // goes for food near by while still hungry: they come to the camp
      // from there.
      if (moved && isHungry(p) && p.sick <= 0 && p.task == Task.move) {
        if (cool) _eat(p, here);
        if (!dry &&
            isHungry(p) &&
            p.sick <= 0 &&
            p.hurt <= 0 &&
            !_dead.contains(p)) {
          _seek(p);
        }
      }
      // One long without meat calls a hunt for want of it, sated: as the
      // want comes on, and then once every [cravingEvery].
      if (!p.child &&
          !dry &&
          !isHungry(p) &&
          p.sick <= 0 &&
          p.hurt <= 0 &&
          (p.task == Task.rest ||
              p.task == Task.home ||
              p.task == Task.gather) &&
          p.meatless >= meatWant &&
          ((p.meatless - meatWant) / cravingEvery).floor() !=
              ((p.meatless - dt - meatWant) / cravingEvery).floor()) {
        hunt?.call(p, 0, craving: true);
      }
      if (p.hunger > (p.child ? _starveChild : _starveGrown) && _dead.add(p)) {
        tally.starved++;
      }
      // The starved of the step do not die of thirst too.
      if (drink != null && ways != null && !_dead.contains(p)) {
        _thirst(p, dt, here, drink, ways);
      }
    }
    bury();
    final size = map.size;
    final learnt = <Known>[];
    for (final p in tribe.people) {
      if (p.news.isEmpty) continue;
      if (p.y.floor() * size + p.x.floor() != tribe.camp) continue;
      for (final news in p.news) {
        final k = _toldBy(news, p);
        if (tribe.knowledge.add(k)) learnt.add(k);
      }
      p.news.clear();
    }
    return learnt;
  }

  /// [p], standing on [here], thirsts by [dt] and drinks where they drink
  /// or at the camp of a tribe with vessels, keeping what water they
  /// carry. Thirsty, they turn to the camp or water ([_turn]) and,
  /// standing where they do not drink, rest no longer; on the way to the
  /// camp, a mover or one going home looks for water on the way as soon
  /// as the camp lies past their water ([_early]); past their
  /// [Thirst.limit], they die.
  void _thirst(Person p, double dt, int here, DrinkMap drink, List<int> ways) {
    p.thirst += dt;
    final wet =
        drink.drinks[here] || (here == tribe.camp && tribe.knowsVessels);
    if (wet) {
      p
        ..thirst = math.min(p.thirst, 0)
        ..lookedFor = -1;
    }
    // At the camp the water turned to on the way is forgotten.
    if (here == tribe.camp) p.lastWater = -1;
    if (_thirsty(p, ways)) {
      _turn(p, here, drink, ways);
      if (!wet) p.rest = 0;
    } else {
      _early(p, here, drink, ways);
    }
    if (p.thirst > Thirst.limit(p, vessels: tribe.knowsVessels)) {
      _dead.add(p);
      lives?.thirst++;
    }
  }

  /// Turns thirsty [p], on [here], to the camp or to water on the way,
  /// unless they go to water other than the camp already. Of the places to
  /// drink they still reach on their thirst ([_waterInReach]), looked for
  /// on each step they are thirsty, the camp among them where people drink
  /// there, they take the one fewest ways from the camp: the camp itself,
  /// or water there, they go to it, where it lies nearer the camp than
  /// they stand or the camp is past their reach from here, and, for a
  /// mover or one going home to the camp, where it is not the water they
  /// turned to last ([Person.lastWater]); else they go on to the camp, at
  /// the risk of their lives. Each turn on the way to the camp so either
  /// brings them nearer it or goes to water other than the last, and none
  /// turns to and fro; out at food or a hunt, they keep off no water.
  /// Where the camp is no place to drink ([Tribe.drinksAtCamp]), they turn
  /// to the water nearest ([DrinkMap.nearest]) wherever a way leads to it.
  /// A mover goes on moving, to the new camp from the water; a hunter
  /// gives up the animal; one who runs does not turn, and drinks where
  /// they pass.
  void _turn(Person p, int here, DrinkMap drink, List<int> ways) {
    if (p.task == Task.flee) return;
    final goal = cellAt(p.tx, p.ty, map.size);
    // Gone to water other than the camp already.
    if (goal != tribe.camp && drink.drinks[goal]) return;
    final int water;
    final bool home;
    if (!tribe.drinksAtCamp(drink.drinks)) {
      water = drink.nearest(here);
      home = water < 0;
    } else {
      final limit = Thirst.limit(p, vessels: tribe.knowsVessels);
      final reach = ((limit - p.thirst) * Person.speed).floor();
      water = _waterInReach(here, reach, drink, ways);
      // Only a walker to the camp keeps off the water they turned to last.
      final toCamp =
          (p.task == Task.move || p.task == Task.home) && goal == tribe.camp;
      home =
          water < 0 ||
          water == tribe.camp ||
          (toCamp && water == p.lastWater) ||
          (ways[water] >= ways[here] && ways[here] <= reach);
    }
    if (goal == tribe.camp && home) return;
    p.prey = null;
    if (!home) p.lastWater = water;
    if (p.task == Task.move) {
      p.goTo(home ? tribe.camp : water, map.size, Task.move, random);
    } else if (home) {
      _home(p);
    } else {
      p
        ..goTo(water, map.size, Task.drink, random)
        ..rest = 0;
    }
  }

  /// [p], on [here], on the way to the camp as a mover or going home, not
  /// thirsty yet ([thirsty]) but with the camp past their water: more
  /// [ways] off than they walk on it, [Thirst.spare] cells kept over. Then
  /// they look for the place to drink in their reach fewest ways from the
  /// camp ([_waterInReach]): on dry land once for the camp, until they
  /// next stand where they drink ([Person.lookedFor]), and on each step
  /// they stand there. They turn to it where it lies nearer the camp than
  /// they stand, is not the camp, and is not the water they turned to
  /// last ([Person.lastWater]); else they walk on. Only where people drink
  /// at the camp ([Tribe.drinksAtCamp]).
  void _early(Person p, int here, DrinkMap drink, List<int> ways) {
    if (p.task != Task.move && p.task != Task.home) return;
    final camp = tribe.camp;
    if (p.lookedFor == camp || here == camp) return;
    if (cellAt(p.tx, p.ty, map.size) != camp) return;
    if (!tribe.drinksAtCamp(drink.drinks)) return;
    final water =
        (Thirst.limit(p, vessels: tribe.knowsVessels) - p.thirst) *
        Person.speed;
    if (water - Thirst.spare >= ways[here]) return;
    p.lookedFor = camp;
    final to = _waterInReach(here, water.floor(), drink, ways);
    if (to < 0 ||
        to == camp ||
        to == here ||
        to == p.lastWater ||
        ways[to] >= ways[here]) {
      return;
    }
    p
      ..prey = null
      ..lastWater = to;
    if (p.task == Task.move) {
      p.goTo(to, map.size, Task.move, random);
    } else {
      p
        ..goTo(to, map.size, Task.drink, random)
        ..rest = 0;
    }
  }

  /// The place to drink no more than [reach] steps from [here], side to
  /// side, the camp among them, fewest [ways] from the camp, the lowest
  /// cell of equals, none on the water of a raft ([PeopleMap.afloat]); -1
  /// where none is in reach. The cells walked are
  /// marked in lists kept from one search to the next ([_reachedOn]).
  int _waterInReach(int here, int reach, DrinkMap drink, List<int> ways) {
    if (reach < 0) return -1;
    final size = map.size, walk = map.walk, camp = tribe.camp;
    final cells = size * size;
    if (_reachedOn.length < cells) {
      _reachedOn = Int32List(cells);
      _stepsTo = Int32List(cells);
      _reachQueue = Int32List(cells);
      _reachMark = 0;
    }
    // A new mark for each search; the lists cleared when the marks run out.
    if (++_reachMark == _markMost) {
      _reachedOn.fillRange(0, _reachedOn.length, 0);
      _reachMark = 1;
    }
    final on = _reachedOn, steps = _stepsTo, queue = _reachQueue;
    final mark = _reachMark;
    on[here] = mark;
    steps[here] = 0;
    queue[0] = here;
    var head = 0, tail = 1, best = -1;
    while (head < tail) {
      final i = queue[head++];
      if ((drink.drinks[i] && !map.afloat[i] || i == camp) &&
          (best < 0 ||
              ways[i] < ways[best] ||
              (ways[i] == ways[best] && i < best))) {
        best = i;
      }
      final s = steps[i];
      if (s >= reach) continue;
      final x = i % size;
      void go(int j) {
        if (!walk[j] || on[j] == mark) return;
        on[j] = mark;
        steps[j] = s + 1;
        queue[tail++] = j;
      }

      if (x > 0) go(i - 1);
      if (x < size - 1) go(i + 1);
      if (i >= size) go(i - size);
      if (i < size * (size - 1)) go(i + size);
    }
    return best;
  }

  /// The search of [_waterInReach] that marked each cell walked: on it,
  /// [_reachMark]. Kept from one search to the next, of any tribe, and
  /// so the length of the largest map searched.
  static var _reachedOn = Int32List(0);

  /// The steps from where [_waterInReach] searched from to each cell it
  /// marked in [_reachedOn].
  static var _stepsTo = Int32List(0);

  /// The cells [_waterInReach] has yet to walk on from, in turn.
  static var _reachQueue = Int32List(0);

  /// The mark of the latest search of [_waterInReach].
  static var _reachMark = 0;

  /// The mark past the last [_waterInReach] gives before it clears.
  static const _markMost = 0x7fffffff;

  /// [k] as the tribe learns it from [p], who brings it to the camp: a
  /// danger learnt by one who died since is told as [p]'s, who saw it and
  /// lived.
  Known _toldBy(Known k, Person p) {
    if (k.what != Knowing.dangerous || k.by == p.name) return k;
    if (tribe.people.any((q) => q.name == k.by)) return k;
    return Known(
      k.what,
      species: k.species,
      food: k.food,
      sort: k.sort,
      year: k.year,
      by: p.name,
      she: p.female,
      others: k.others,
    );
  }

  /// Takes the dead of the step out of the tribe.
  void bury() {
    if (_dead.isEmpty) return;
    tribe.people.removeWhere(_dead.contains);
    _dead.clear();
  }

  /// [p] ate the sort [sort] of [f], and it was poison: they die at a
  /// quarter's odds, or are sick a second or two, where they stand. They,
  /// if they live, and whoever sees them carry the knowing of it. [dies]
  /// decides it for tests.
  void poison(Person p, Food f, int sort, {bool? dies}) {
    tally.poisoned++;
    final die = dies ?? random.next() < _poisonDeath;
    final k = Known(
      Knowing.poisonous,
      food: f,
      sort: sort,
      year: year,
      by: p.name,
      she: p.female,
    );
    for (final q in tribe.people) {
      if (q == p || _dead.contains(q) || !sees(q, p)) continue;
      tell(q, k);
    }
    if (die) {
      _dead.add(p);
      tally.diedOfPoison++;
      return;
    }
    p.sick = _sickFrom + random.next() * (_sickTo - _sickFrom);
    tell(p, k);
  }

  /// Gives [q] the news [k] unless the tribe or [q] knows it.
  void tell(Person q, Known k) {
    bool same(Known n) => n.same(
      k.what,
      species: k.species,
      food: k.food,
      sort: k.sort,
      ore: k.ore,
    );
    if (tribe.knowledge.entries.any(same) || q.news.any(same)) return;
    q.news.add(k);
  }

  /// [p] dies this step, of something other than hunger or poison: taken
  /// out of the tribe by [after]. Whether they had not died already.
  bool die(Person p) => _dead.add(p);

  /// Whether [p] died this step.
  bool isDead(Person p) => _dead.contains(p);

  /// Sends [p] back to the camp, at once.
  void home(Person p) => _home(p);

  bool _knows(Person p, Knowing what, Food f, int sort) =>
      tribe.knowledge.knows(what, food: f, sort: sort) ||
      p.news.any((k) => k.same(what, food: f, sort: sort));

  /// Whether [q] sees [p]: within the sight of [q]'s cell along both axes.
  bool sees(Person q, Person p) {
    final size = map.size;
    final qx = q.x.floor(), qy = q.y.floor();
    final sight = Fog.sightAt(map.land.height[qy * size + qx]);
    return (p.x.floor() - qx).abs() <= sight &&
        (p.y.floor() - qy).abs() <= sight;
  }

  /// The cell [p] goes to.
  int _goalCell(Person p) => p.ty.floor() * map.size + p.tx.floor();

  /// Whether cell [i] has food worth going for from where [p] stands, that
  /// [p] does not keep off ([_best]).
  bool _foodAt(Person p, int i) {
    if (i < 0 || i >= map.walk.length) return false;
    final size = map.size;
    final d = (i % size - p.x.floor()).abs() + (i ~/ size - p.y.floor()).abs();
    for (final f in _byWorth) {
      final have = stock.of(f, i);
      if (have < _least || _shuns(p, f, i)) continue;
      if (have * f.worth >= d / Person.speed) return true;
    }
    return false;
  }

  /// Gives each of the tribe but those [keep] holds food to carry on the
  /// way to a new camp ([Person.pack]): up to [want] seconds of being fed,
  /// taken from the food round the camp they leave ([Tribe.foodRound]
  /// along each axis, on its piece), the best first. Sorts known for
  /// poison stay, and so do the poisonable sorts not known to be good.
  /// They take each for the whole way while the food lasts, the one
  /// nearest starving first, a child sooner than one grown: in the probes
  /// of 2026-11-04 a share for all, short of the way for each, starved
  /// more; in those of 2026-11-05 taking in the order of [Tribe.people]
  /// left the children, born last, without food. What is taken counts as
  /// eaten ([FoodTally.eaten]) when taken.
  void provision(double want, {bool Function(Person p)? keep}) {
    final size = map.size, camp = tribe.camp;
    final cx = camp % size, cy = camp ~/ size;
    final piece = map.pieces.id[camp];
    final r = Tribe.foodRound;
    double left(Person p) => (p.child ? _starveChild : _starveGrown) - p.hunger;
    final order = [...tribe.people]
      ..sort((a, b) {
        final by = left(a).compareTo(left(b));
        return by != 0 ? by : a.id.compareTo(b.id);
      });
    for (final p in order) {
      if (keep != null && keep(p)) continue;
      for (
        var y = math.max(0, cy - r);
        y <= math.min(size - 1, cy + r) && p.pack < want;
        y++
      ) {
        for (
          var x = math.max(0, cx - r);
          x <= math.min(size - 1, cx + r) && p.pack < want;
          x++
        ) {
          final i = y * size + x;
          if (!map.walk[i] || map.pieces.id[i] != piece) continue;
          for (final f in _byWorth) {
            if (p.pack >= want) break;
            if (stock.of(f, i) <= 0 || _shuns(p, f, i)) continue;
            if (f.poisonable &&
                !_knows(p, Knowing.edible, f, stock.sortOf(f, i))) {
              continue;
            }
            final got = stock.take(f, i, (want - p.pack) / f.worth);
            p.pack += got * f.worth;
            tally.eaten[f] = (tally.eaten[f] ?? 0) + got * f.worth;
          }
        }
      }
    }
  }

  /// Whether [p] keeps off [f] on cell [i]: its sort there is known poison.
  bool _shuns(Person p, Food f, int i) {
    if (!f.poisonable) return false;
    final known = tribe.knownPoison()[f]!;
    if (known.isEmpty && p.news.isEmpty) return false;
    final sort = stock.sortOf(f, i);
    return known.contains(sort) ||
        p.news.any((k) => k.same(Knowing.poisonous, food: f, sort: sort));
  }

  /// [p] eats on cell [i] until fed, the food worth most first; poison
  /// ends the meal.
  void _eat(Person p, int i) {
    for (final f in _byWorth) {
      if (p.hunger <= 0) return;
      if (stock.of(f, i) <= 0 || _shuns(p, f, i)) continue;
      final got = stock.take(f, i, p.hunger / f.worth);
      final sort = stock.sortOf(f, i);
      if (f.poisonable && stock.poisonous(f, sort)) {
        onMeal?.call((person: p, food: f, sort: sort, cell: i, poisoned: true));
        poison(p, f, sort);
        return;
      }
      final fed = math.min(p.hunger, got * f.worth);
      p.hunger = math.max(0, p.hunger - got * f.worth);
      tally.eaten[f] = (tally.eaten[f] ?? 0) + fed;
      onMeal?.call((person: p, food: f, sort: sort, cell: i, poisoned: false));
      if (f.poisonable && !_knows(p, Knowing.edible, f, sort)) {
        p.news.add(
          Known(
            Knowing.edible,
            food: f,
            sort: sort,
            year: year,
            by: p.name,
            she: p.female,
          ),
        );
      }
    }
  }

  /// The small game near the people this step, in the order of [Wildlife.all]:
  /// read once, on the first ask, round the camp as far as grown people go for
  /// it ([reach], [homeReach] in a [settled] tribe) and round each person as
  /// far as they look for food near by ([_onRound]), with a margin for the way
  /// they walk in the step. [_best] looks no farther. One leaving the map is
  /// gone, as for the hunt ([Hunting]).
  List<Creature> _smallGame() {
    if (_small case final near?) return near;
    final size = map.size, camp = tribe.camp;
    const round = _onRound + 2;
    final reach = _gameReach;
    var x0 = camp % size - reach, x1 = camp % size + reach;
    var y0 = camp ~/ size - reach, y1 = camp ~/ size + reach;
    for (final p in tribe.people) {
      x0 = math.min(x0, p.x.floor() - round);
      x1 = math.max(x1, p.x.floor() + round);
      y0 = math.min(y0, p.y.floor() - round);
      y1 = math.max(y1, p.y.floor() + round);
    }
    // On the cells x0 to x1 and y0 to y1: the cheapest asked first.
    final left = x0.toDouble(), right = x1 + 1.0;
    final top = y0.toDouble(), bottom = y1 + 1.0;
    return _small = [
      for (final a in nature.wildlife.all)
        if (a.x >= left &&
            a.x < right &&
            a.y >= top &&
            a.y < bottom &&
            !a.hidden &&
            !a.leaving &&
            smallGame(a.species))
          a,
    ];
  }

  List<Creature>? _small;

  /// [p] caught [a]: the animal is gone from nature, the land round it is
  /// hunted, and [p] eats.
  void _take(Person p, Creature a) {
    final size = map.size;
    final at = cellAt(a.x, a.y, size);
    nature.wildlife.remove({a});
    _small?.remove(a);
    nature.pasture.markHunted(at);
    NatureTally.count(nature.tally.byPeople, a.species);
    tally.caught++;
    final worth = Food.smallGame.worth * a.species.meat;
    final fed = math.min(p.hunger, worth);
    p.hunger = math.max(0, p.hunger - worth);
    tally.eaten[Food.smallGame] = (tally.eaten[Food.smallGame] ?? 0) + fed;
    p.meatless = 0;
    onMeal?.call((
      person: p,
      food: Food.smallGame,
      sort: 0,
      cell: at,
      poisoned: false,
    ));
  }

  void _home(Person p) {
    p
      ..goTo(tribe.camp, map.size, Task.home, random)
      ..rest = 0;
  }

  Creature? _preyOf(Person p) {
    final id = p.prey;
    if (id == null) return null;
    final a = nature.wildlife.byId(id);
    return a == null || a.hidden ? null : a;
  }

  static double _distance(Person p, Creature a) =>
      math.max((p.x - a.x).abs(), (p.y - a.y).abs());

  /// The cell of the grown person nearest [p], the first of equals; the
  /// camp where none is.
  int _grownCell(Person p) {
    Person? near;
    var best = double.infinity;
    for (final q in tribe.people) {
      if (q.child) continue;
      final d = math.max((q.x - p.x).abs(), (q.y - p.y).abs());
      if (d < best) {
        best = d;
        near = q;
      }
    }
    if (near == null) return tribe.camp;
    return near.y.floor() * map.size + near.x.floor();
  }

  /// The food worth most for [p] within [round] cells of ([cx], [cy]) along
  /// each axis, no more than [far] [steps] away, on the camp's piece of land,
  /// seen and no more than twice [p]'s reach ([_reachOf]) steps from the camp,
  /// or, on the way to a new camp ([Tribe.moving]), than [p] stands from it and
  /// [_onRound] more: one far on the way finds food round them too; small game
  /// too where [game]; never cell [not], nor one another of the tribe goes to
  /// gather on. A cell whose food feeds for less than the walk to it takes is
  /// passed by, and where they [drink], one from which the nearer of water and
  /// the camp is too far for [p]'s thirst (`wet`); the camp counts only where
  /// people drink there ([Tribe.drinksAtCamp]). A grown person of a [settled]
  /// tribe with children, not past [desperate], takes no land within
  /// [_childRound] steps of the camp. The first of equals, land before game.
  /// Null where there is none.
  _Goal? _best(
    Person p,
    int cx,
    int cy,
    int round,
    int Function(int cell) steps,
    int far, {
    required bool game,
    int not = -1,
    bool nearFirst = true,
  }) {
    final size = map.size;
    final piece = map.pieces.id[tribe.camp];
    final seen = fog?.seen;
    final walk = map.walk, pieces = map.pieces.id;
    // Nothing round a river: the way to it from the camp is short too.
    final ways = map.waysTo(tribe.camp);
    final x0 = math.max(0, cx - round), x1 = math.min(size - 1, cx + round);
    final y0 = math.max(0, cy - round), y1 = math.min(size - 1, cy + round);
    // A cell another goes to gather on is theirs: those in the round.
    final taken = <int>[];
    for (final q in tribe.people) {
      if (q == p || q.task != Task.gather) continue;
      final gx = q.tx.floor(), gy = q.ty.floor();
      if (gx >= x0 && gx <= x1 && gy >= y0 && gy <= y1) {
        taken.add(gy * size + gx);
      }
    }
    final shun = p.hunger > desperate ? null : this.shun, hot = this.hot;
    // On a way longer than that, a walker far out found no food round
    // them; let look, a quarter fewer starved in the probe of 2026-11-05.
    final far2 = 2 * _reachOf(p);
    final most = tribe.moving
        ? math.max(far2, ways[p.y.floor() * size + p.x.floor()] + _onRound)
        : far2;
    // A grown person of a settled tribe with children, not past
    // [desperate], leaves the land near the camp to them ([settled]).
    final spare = settled && !p.child && p.hunger <= desperate && _withChildren;
    bool open(int i) =>
        walk[i] &&
        pieces[i] == piece &&
        ways[i] <= most &&
        (seen == null || seen[i] != 0) &&
        (hot == null || !hot(i)) &&
        (shun == null || !shun(i)) &&
        !taken.contains(i);
    // Water in reach of the goal: the steps there and on to the nearer of
    // water and the camp, with [Thirst.spare] over, are no more than [p]
    // walks before their thirst is past its limit. The camp is no water
    // where people do not drink there.
    final drink = this.drink;
    final campWet = drink != null && tribe.drinksAtCamp(drink.drinks);
    final dry = drink == null
        ? 0
        : ((Thirst.limit(p, vessels: tribe.knowsVessels) - p.thirst) *
                  Person.speed)
              .floor();
    bool wet(int i, int d) {
      if (drink == null) return true;
      final back = campWet ? math.min(drink.steps[i], ways[i]) : drink.steps[i];
      return d + back + Thirst.spare <= dry;
    }

    _Goal? best;
    var score = 0.0;
    // Beats the best so far: worth more, or as much on a cell before it,
    // so that the best is the same whatever order the cells are read in.
    bool beats(double s, int i) =>
        s > score || (s == score && best != null && i < best.cell);
    // A cell whose food worth most could be is worth no more than the best
    // so far is passed by unread. The cells go out from the middle, the
    // nearest first: where no cell is fewer [steps] from [cx], [cy] than
    // it lies along the axes ([nearFirst]), a ring that could be worth no
    // more than the best so far ends the search.
    final top = _byWorth.first.worth;
    final rings = _rings(round);
    for (var k = 0; k < rings.length; k += 3) {
      if (nearFirst && top / (1 + rings[k + 2]) < score) break;
      final x = cx + rings[k], y = cy + rings[k + 1];
      if (x < x0 || x > x1 || y < y0 || y > y1) continue;
      final i = y * size + x;
      if (i == not) continue;
      final d = steps(i);
      if (d > far ||
          !beats(top / (1 + d), i) ||
          (spare && ways[i] <= _childRound) ||
          !open(i) ||
          !wet(i, d)) {
        continue;
      }
      // The foods go the most worth first: the first the cell has is the
      // most it is worth, and none after one that would not beat the best
      // so far would.
      for (final f in _byWorth) {
        final s = f.worth / (1 + d);
        if (!beats(s, i)) break;
        final have = stock.of(f, i);
        if (have < _least || _shuns(p, f, i)) continue;
        // Not worth the way: it feeds for less than the walk there takes.
        if (have * f.worth < d / Person.speed) continue;
        score = s;
        best = (cell: i, prey: null, score: s);
        break;
      }
    }
    if (!game) return best;
    for (final a in _smallGame()) {
      final i = cellAt(a.x, a.y, size), x = i % size, y = i ~/ size;
      if ((x - cx).abs() > round || (y - cy).abs() > round) continue;
      final d = steps(i);
      if (d > far) continue;
      final s = Food.smallGame.worth * a.species.meat / (1 + d);
      if (s > score && open(i) && wet(i, d)) {
        score = s;
        best = (cell: i, prey: a, score: s);
      }
    }
    return best;
  }

  /// The cells round a middle up to [round] along each axis, as three
  /// numbers each: the step along x, along y, and the two together; the
  /// nearest first, then by row.
  static Int32List _rings(int round) => _ringsOf[round] ??= () {
    final cells = [
      for (var dy = -round; dy <= round; dy++)
        for (var dx = -round; dx <= round; dx++) (dx, dy, dx.abs() + dy.abs()),
    ]..sort((a, b) => a.$3 - b.$3);
    return Int32List.fromList([
      for (final (dx, dy, d) in cells) ...[dx, dy, d],
    ]);
  }();

  static final _ringsOf = <int, Int32List>{};

  /// Sends [p] to [goal]: after its animal, or to gather on its cell.
  bool _go(Person p, _Goal? goal) {
    if (goal == null) return false;
    // Out for food, the water turned to on the way is forgotten.
    p.lastWater = -1;
    final a = goal.prey;
    if (a != null) {
      p
        ..task = Task.hunt
        ..prey = a.id
        ..tx = a.x
        ..ty = a.y;
    } else {
      p
        ..prey = null
        ..goTo(goal.cell, map.size, Task.gather, random);
    }
    return true;
  }
}

/// The cell at [x], [y] of a map [size] across: of an animal off the map,
/// as one at its edge may stand a little, the cell of the edge nearest, as
/// nature reads it.
int cellAt(double x, double y, int size) =>
    math.min(size - 1, math.max(0, y.floor())) * size +
    math.min(size - 1, math.max(0, x.floor()));

/// A place to go for food, or an animal to go after, and its worth for
/// the way: [Food.worth] over one and the steps.
typedef _Goal = ({int cell, Creature? prey, double score});
