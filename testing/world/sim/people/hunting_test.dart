import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/drink_map.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/hunting.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/threat.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The world of [preset] and [seed], created and stepped to the tick its
/// people came on.
World _arrived(Preset preset, int seed) {
  final w = World.create(StartConditions.of(preset), seed);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  return w;
}

/// [w] read back from its JSON, as from disk.
World _copy(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// One step of nature and of the people of [w].
void _step(World w) {
  for (var k = 0; k < Nature.ticksPerStep; k++) {
    w.step();
  }
}

/// Holds [a] at ([x], [y]), resting, so that it does not walk off.
void _hold(Creature a, double x, double y) => a
  ..x = x
  ..y = y
  ..px = x
  ..py = y
  ..tx = x
  ..ty = y
  ..rest = 100
  ..hidden = false
  ..leaving = false
  ..scared = 0;

/// Holds [p] at ([x], [y]), resting and fed.
void _stand(Person p, double x, double y) => p
  ..x = x
  ..y = y
  ..px = x
  ..py = y
  ..tx = x
  ..ty = y
  ..rest = 100
  ..task = Task.rest
  ..prey = null
  ..hunger = 0
  ..thirst = 0
  ..sick = 0;

/// A new grown [s] of [w] at ([x], [y]), held there.
Creature _put(World w, Species s, double x, double y) {
  final wild = w.nature.wildlife;
  final a = Creature(
    id: wild.newId(),
    species: s,
    x: x,
    y: y,
    home: (x.floor(), y.floor()),
    age: 5,
  );
  wild.add(a);
  _hold(a, x, y);
  return a;
}

/// Takes every hunter but [keep] out of [w]'s nature: no other may come at
/// the people of a case.
void _onlyHunter(World w, Creature? keep) {
  final wild = w.nature.wildlife;
  wild.remove({
    for (final a in wild.all)
      if (a.species.hunter && !identical(a, keep)) a,
  });
}

/// Makes the tribe of [w] [n] grown people, the first of it kept, the rest
/// new where it has too few.
Tribe _grown(World w, int n) {
  final t = w.people.tribe!;
  while (t.people.length < n) {
    final q = t.people.first;
    t.people.add(
      Person(
        id: w.people.nextId++,
        name: 'Ая${t.people.length}',
        female: t.people.length.isEven,
        age: 25,
        life: 50,
        x: q.x,
        y: q.y,
      ),
    );
  }
  t.people.removeRange(n, t.people.length);
  for (final p in t.people) {
    p.age = math.max(p.age, 20);
  }
  return t;
}

/// A cell of [w] people walk on, no more than [far] cells round its camp,
/// that [ok] takes; the nearest such, the first of equals; -1 where none.
int _cellNearCamp(World w, bool Function(int cell) ok, {int far = 12}) {
  final m = w.people.mapOf(w);
  final size = w.land.size;
  final camp = w.people.tribe!.camp;
  final cx = camp % size, cy = camp ~/ size;
  for (var d = 0; d <= far; d++) {
    for (var y = cy - d; y <= cy + d; y++) {
      for (var x = cx - d; x <= cx + d; x++) {
        if (x < 0 || y < 0 || x >= size || y >= size) continue;
        if (math.max((x - cx).abs(), (y - cy).abs()) != d) continue;
        final i = y * size + x;
        if (m.walk[i] && ok(i)) return i;
      }
    }
  }
  return -1;
}

/// The killed and the beaten off of a lone [p] of [w] beside [a] over
/// [years], [p] held at ([x], [y]) and [a] beside them at [dx] along x; one
/// killed stands up again, and [a] is never let learn to fear people.
({int killed, int attacks}) _lone(
  World w,
  Person p,
  Creature a,
  double x,
  double y,
  double dx, {
  double years = 1,
  double hunger = 0,
}) {
  final t = w.people.tribe!;
  t.people.removeWhere((q) => !identical(q, p));
  final again = p.toJson();
  final tally = w.people.hunts;
  final killed0 = tally.killed.values.fold(0, (s, v) => s + v);
  final attacks0 = tally.attacks;
  for (var k = 0; k < years * Nature.stepsPerYear; k++) {
    if (t.people.isEmpty) t.people.add(Person.fromJson(again));
    _stand(t.people.single, x, y);
    _hold(a, x + dx, y);
    a.hunger = hunger;
    w.people.wary.clear();
    _onlyHunter(w, a);
    _step(w);
  }
  return (
    killed: tally.killed.values.fold(0, (s, v) => s + v) - killed0,
    attacks: tally.attacks - attacks0,
  );
}

/// A sense of people that is nowhere uneasy, or uneasy on the west half of
/// a map [west] across, the more the farther west.
final class _Sense implements PeopleSense {
  _Sense({this.west});

  final int? west;

  @override
  double unease(Species s, double x, double y) =>
      west != null && x < west! / 2 ? west! / 2 - x : 0;
}

/// Lets the tribe of [w] knap stone ([Knowing.stone]).
void _knap(World w) =>
    w.people.tribe!.knowledge.add(const Known(Knowing.stone, year: 0));

/// A random whose first number lies between [lo] and [hi]: of the first
/// seed from 1 that gives one.
WorldRandom _drawing(double lo, double hi) {
  expect(lo, lessThan(hi));
  for (var seed = 1; ; seed++) {
    final v = WorldRandom(seed).next();
    if (v > lo && v < hi) return WorldRandom(seed);
  }
}

/// The hunting of a step of the tribe of [w], as its step makes one,
/// drawing on [random]; with [drink], the thirsty are not called.
Hunting _huntingOf(World w, WorldRandom random, {DrinkMap? drink}) => Hunting(
  tribe: w.people.tribe!,
  map: w.people.mapOf(w),
  nature: w.nature,
  fog: w.people.fog,
  random: random,
  year: w.year!,
  wary: w.people.wary,
  tally: w.people.hunts,
  drink: drink,
);

/// The eating of a step of the tribe of [w], as its step makes one.
Feeding _feedingOf(World w) => Feeding(
  stock: w.people.foodOf(w)!,
  map: w.people.mapOf(w),
  nature: w.nature,
  tribe: w.people.tribe!,
  fog: w.people.fog,
  random: WorldRandom(1),
  year: w.year!,
  tally: w.people.tally,
);

/// The camp of the tribe of [w], its middle.
(double, double) _campOf(World w) {
  final camp = w.people.tribe!.camp, size = w.land.size;
  return (camp % size + 0.5, camp ~/ size + 0.5);
}

/// A tribe of broadleaf of [n] grown people standing at its camp, well and
/// fed, and a boar in the camp's cell beside them, the only big game; the
/// boar's id.
(World, int) _boarCase(int n) {
  final w = _arrived(Preset.broadleaf, 1);
  final t = _grown(w, n);
  final (x, y) = _campOf(w);
  for (final (k, q) in t.people.indexed) {
    _stand(q, x + (k % 3) * 0.2, y + (k ~/ 3) * 0.2);
    q.hurt = 0;
  }
  final boar = _put(w, Species.boar, x + 0.3, y);
  final wild = w.nature.wildlife;
  wild.remove({
    for (final a in wild.all)
      if (!identical(a, boar) && Hunting.bigGame(a.species)) a,
  });
  return (w, boar.id);
}

/// The first [n] of the tribe of [w] go after the animal [id], as if set
/// out after it.
void _after(World w, int id, int n) {
  for (final q in w.people.tribe!.people.take(n)) {
    q
      ..task = Task.hunt
      ..prey = id;
  }
}

void main() {
  test('the threat table follows the design', () {
    const design = {
      Species.crocodile: Threat.preysOnPeople,
      Species.lion: Threat.preysOnPeople,
      Species.hyena: Threat.whenAble,
      Species.leopard: Threat.whenAble,
      Species.polarBear: Threat.whenAble,
      Species.tiger: Threat.whenAble,
      Species.wolf: Threat.whenAble,
      Species.monitorLizard: Threat.whenAble,
      Species.brownBear: Threat.defends,
      Species.slothBear: Threat.defends,
      Species.fox: Threat.harmless,
      Species.corsac: Threat.harmless,
      Species.fennec: Threat.harmless,
      Species.arcticFox: Threat.harmless,
      Species.sable: Threat.harmless,
      Species.jackal: Threat.harmless,
      Species.lynx: Threat.harmless,
      Species.wolverine: Threat.harmless,
      Species.cheetah: Threat.harmless,
      Species.snowLeopard: Threat.harmless,
    };
    final hunters = [
      for (final s in Species.values)
        if (s.hunter) s,
    ];
    expect(hunters, hasLength(20));
    expect(hunters.toSet(), design.keys.toSet());
    for (final s in hunters) {
      expect(threatOf(s), design[s], reason: s.name);
    }
    for (final s in [
      Species.elephant,
      Species.rhinoceros,
      Species.hippopotamus,
      Species.buffalo,
      Species.aurochs,
      Species.bison,
      Species.moose,
      Species.boar,
      Species.yak,
    ]) {
      expect(threatOf(s), Threat.defends, reason: s.name);
    }
    for (final s in [Species.redDeer, Species.roeDeer, Species.brownHare]) {
      expect(threatOf(s), Threat.harmless, reason: s.name);
    }
    // Harmless < small game < deer < boar < bear < lion.
    final order = [
      Species.fox,
      Species.brownHare,
      Species.roeDeer,
      Species.redDeer,
      Species.boar,
      Species.brownBear,
      Species.lion,
    ];
    for (var k = 1; k < order.length; k++) {
      expect(
        dangerOf(order[k]),
        greaterThan(dangerOf(order[k - 1])),
        reason: '${order[k - 1].name} < ${order[k].name}',
      );
    }
    for (final s in Species.values) {
      expect(dangerOf(s), greaterThan(0), reason: s.name);
      expect(dangerOf(s).isFinite, isTrue, reason: s.name);
    }
  });

  test('a crocodile takes people only at the water', () {
    final w = _arrived(Preset.savanna, 1);
    final map = w.nature.map;
    final size = w.land.size;
    final dry = _cellNearCamp(w, (i) => map.waterSteps[i] >= 4);
    final bank = _cellNearCamp(w, (i) => map.waterSteps[i] == 1);
    expect(dry, isNot(-1));
    expect(bank, isNot(-1));
    final p = w.people.tribe!.people.firstWhere((q) => !q.child);
    final croc = _put(w, Species.crocodile, 0.5, 0.5);
    final away = _lone(w, p, croc, dry % size + 0.5, dry ~/ size + 0.5, 0.6);
    expect(away.attacks, 0);
    final there = _lone(
      w,
      w.people.tribe!.people.single,
      croc,
      bank % size + 0.5,
      bank ~/ size + 0.5,
      0.6,
    );
    expect(there.attacks, greaterThan(0));
    expect(there.killed, greaterThan(0));
  });

  test('a lone person is taken by a leopard, a group is not', () {
    final base = _arrived(Preset.drySubtropics, 1);
    _grown(base, 5);
    final lone = _copy(base);
    final group = _copy(base);
    double cx(World w) => w.people.tribe!.camp % w.land.size + 0.5;
    double cy(World w) => w.people.tribe!.camp ~/ w.land.size + 0.5;

    final p = lone.people.tribe!.people.first;
    final a = _put(lone, Species.leopard, cx(lone) + 0.8, cy(lone));
    final alone = _lone(lone, p, a, cx(lone), cy(lone), 0.8);

    final t = group.people.tribe!;
    final b = _put(group, Species.leopard, cx(group) + 0.8, cy(group));
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      for (final (n, q) in t.people.indexed) {
        _stand(q, cx(group) + (n % 3) * 0.3, cy(group) + (n ~/ 3) * 0.3);
      }
      _hold(b, cx(group) + 0.8, cy(group));
      group.people.wary.clear();
      _onlyHunter(group, b);
      _step(group);
    }
    final together = group.people.hunts.killed[Species.leopard] ?? 0;
    expect(alone.killed, greaterThan(together));
    expect(together, 0);
    expect(t.people, hasLength(5));
  });

  test('a bear left alone does no harm', () {
    final w = _arrived(Preset.broadleaf, 1);
    final t = w.people.tribe!;
    final p = t.people.firstWhere((q) => !q.child);
    final x = t.camp % w.land.size + 0.5, y = t.camp ~/ w.land.size + 0.5;
    final bear = _put(w, Species.brownBear, x + 3, y);
    final far = _lone(w, p, bear, x, y, 3);
    expect(far.attacks, 0);
    final near = _lone(w, t.people.single, bear, x, y, 1);
    expect(near.attacks, greaterThan(0));
  });

  test('a wolf, a polar bear and a lion go at people only hungry; a leopard '
      'sated too', () {
    final base = _arrived(Preset.drySubtropics, 1);

    /// The attacks of a [s] by a lone person of [base] in a year, at
    /// [hunger].
    int attacks(Species s, double hunger) {
      final w = _copy(base);
      final t = w.people.tribe!;
      final p = t.people.firstWhere((q) => !q.child);
      final x = t.camp % w.land.size + 0.5, y = t.camp ~/ w.land.size + 0.5;
      final a = _put(w, s, x + 0.8, y);
      return _lone(w, p, a, x, y, 0.8, hunger: hunger).attacks;
    }

    const hungry = 2 * hunterHungry;
    for (final s in [Species.wolf, Species.polarBear, Species.lion]) {
      expect(attacks(s, 0), 0, reason: '${s.name} sated');
      expect(attacks(s, hungry), greaterThan(0), reason: '${s.name} hungry');
    }
    expect(attacks(Species.leopard, 0), greaterThan(0));
  });

  test('the tribe learns a danger and walks round it', () {
    final w = _arrived(Preset.drySubtropics, 1);
    final t = w.people.tribe!;
    final size = w.land.size;
    final camp = t.camp;
    final fog = w.people.fog!;
    // A seen cell a step past [Feeding.reach] from the camp, where
    // gatherers go near but no party goes after the leopard.
    final ways = w.people.mapOf(w).waysTo(camp);
    final at = _cellNearCamp(
      w,
      (i) => ways[i] == Feeding.reach + 1 && fog.isSeen(i),
    );
    expect(at, isNot(-1));
    final lx = at % size + 0.5, ly = at ~/ size + 0.5;
    final leopard = _put(w, Species.leopard, lx, ly);
    final piece = w.nature.map.piecesFor(0).id[at];
    // It never takes anyone: only what the people know differs.
    w.people.wary[Species.leopard] = {piece};
    final control = _copy(w);
    final p = t.people.firstWhere((q) => !q.child);
    w.people.attack(w, p, leopard, beaten: true);
    expect(t.people, contains(p));
    expect(
      p.news.where((k) => k.same(Knowing.dangerous, species: Species.leopard)),
      hasLength(1),
    );
    p
      ..hunger = 0
      ..goTo(camp, size, Task.home, w.people.random);
    bool knows() =>
        t.knowledge.knows(Knowing.dangerous, species: Species.leopard);
    for (var k = 0; k < 2 * Nature.stepsPerYear && !knows(); k++) {
      _hold(leopard, lx, ly);
      _onlyHunter(w, leopard);
      _step(w);
    }
    expect(knows(), isTrue);
    final told = w.chronicle.entries.lastWhere(
      (e) => e.event == ChronicleEvent.learnedDanger,
    );
    expect(told.args, {
      'name': p.name,
      'she': '${p.female}',
      'species': 'leopard',
    });

    /// The steps someone of [x] went for a place within three cells of the
    /// leopard, and those someone stood within three cells of it.
    ({int goals, int near}) watch(World x) {
      final a = x.nature.wildlife.byId(leopard.id)!;
      var goals = 0, near = 0;
      for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
        _hold(a, lx, ly);
        _onlyHunter(x, a);
        _step(x);
        final tribe = x.people.tribe;
        if (tribe == null) break;
        bool within(double px, double py) =>
            math.max((px - lx).abs(), (py - ly).abs()) <= 3;
        if (tribe.people.any(
          (q) =>
              q.task != Task.home && q.task != Task.rest && within(q.tx, q.ty),
        )) {
          goals++;
        }
        if (tribe.people.any((q) => within(q.x, q.y))) near++;
      }
      return (goals: goals, near: near);
    }

    final knowing = watch(w);
    final not = watch(control);
    expect(not.goals, greaterThan(0));
    expect(knowing.goals, 0);
    expect(knowing.near, lessThan(not.near));
  });

  test('a scout sent toward a known danger far past the camp turns home '
      'on coming near it', () {
    final base = _arrived(Preset.drySubtropics, 1);
    final size = base.land.size;
    final camp = base.people.tribe!.camp;
    final ways = base.people.mapOf(base).waysTo(camp);
    // Twice as far from the camp as the animals round it are read.
    const far = 4 * Feeding.reach;
    final at = _cellNearCamp(base, (i) {
      final d = math.max(
        (i % size - camp % size).abs(),
        (i ~/ size - camp ~/ size).abs(),
      );
      return d == far && ways[i] <= 2 * far;
    }, far: far);
    expect(at, isNot(-1));
    final lx = at % size + 0.5, ly = at ~/ size + 0.5;

    /// How near the scout of [base] sent to the leopard's cell came to it,
    /// and whether they turned home, where the tribe [knows] it dangerous.
    ({double nearest, bool turned}) scout({required bool knows}) {
      final w = _copy(base);
      final t = w.people.tribe!;
      if (knows) {
        t.knowledge.add(
          const Known(Knowing.dangerous, species: Species.leopard, year: 0),
        );
      }
      final leopard = _put(w, Species.leopard, lx, ly);
      _onlyHunter(w, leopard);
      final p = t.people.firstWhere((q) => !q.child);
      p
        ..hunger = 0
        ..goTo(at, size, Task.scout, w.people.random);
      var nearest = double.infinity;
      for (var k = 0; k < 10 * Nature.stepsPerYear; k++) {
        _hold(leopard, lx, ly);
        _step(w);
        p
          ..hunger = 0
          ..thirst = 0;
        nearest = math.min(
          nearest,
          math.max((p.x - lx).abs(), (p.y - ly).abs()),
        );
        if (p.task != Task.scout) return (nearest: nearest, turned: true);
      }
      return (nearest: nearest, turned: false);
    }

    final not = scout(knows: false);
    expect(not.nearest, lessThan(Hunting.keepOff));
    final knowing = scout(knows: true);
    expect(knowing.turned, isTrue);
    expect(knowing.nearest, greaterThan(Hunting.keepOff));
  });

  test('enough hunters try the beast and learn to hunt it', () {
    final w = _arrived(Preset.broadleaf, 1);
    final t = _grown(w, 6);
    final size = w.land.size;
    final fog = w.people.fog!;
    final piece = w.nature.map.piecesFor(0).id;
    final at = _cellNearCamp(
      w,
      (i) => i != t.camp && fog.isSeen(i) && piece[i] == piece[t.camp],
      far: 3,
    );
    // A boar three steps from the camp at most, put back when taken, and no
    // other big game to go for.
    Creature boar() => _put(w, Species.boar, at % size + 0.5, at ~/ size + 0.5);
    var a = boar();
    final few = _copy(w), put = a.id;
    bool knows() => t.knowledge.knows(Knowing.canHunt, species: Species.boar);
    void onlyBoar(World x0, Creature keep) {
      final wild = x0.nature.wildlife;
      wild.remove({
        for (final b in wild.all)
          if (!identical(b, keep) && (b.species.hunter || b.species.meat >= 2))
            b,
      });
    }

    for (var k = 0; k < 20 * Nature.stepsPerYear && !knows(); k++) {
      if (w.nature.wildlife.byId(a.id) == null) a = boar();
      onlyBoar(w, a);
      for (final q in t.people) {
        q.age = math.min(q.age, 30);
      }
      _step(w);
      if (w.people.tribe == null) break;
    }
    expect(knows(), isTrue);
    final won = w.people.hunts.won[Species.boar] ?? 0;
    expect(won, greaterThan(0));
    expect(t.skillAt(Species.boar), closeTo(1 + 0.1 * won, 1e-9));
    final told = w.chronicle.entries.firstWhere(
      (e) => e.event == ChronicleEvent.firstHunt && e.args['species'] == 'boar',
    );
    expect(told.args.keys, containsAll(['name', 'others', 'species']));
    expect(int.parse(told.args['others']!), greaterThan(0));
    expect(t.people.map((q) => q.name), contains(told.args['name']));

    // Two are too few for a boar: they never try it.
    final two = few.people.tribe!;
    two.people.removeRange(2, two.people.length);
    final held = few.nature.wildlife.byId(put)!;
    for (var k = 0; k < 3 * Nature.stepsPerYear; k++) {
      onlyBoar(few, held);
      _step(few);
      if (few.people.tribe == null) break;
    }
    expect(few.people.hunts.tried[Species.boar] ?? 0, 0);
  });

  test('beaten off, the kind keeps away from people', () {
    final w = _arrived(Preset.drySubtropics, 1);
    final t = _grown(w, 5);
    final size = w.land.size;
    final x = t.camp % size + 0.5, y = t.camp ~/ size + 0.5;
    for (final (n, q) in t.people.indexed) {
      _stand(q, x + (n % 3) * 0.3, y + (n ~/ 3) * 0.3);
    }
    final p = t.people.first;
    final leopard = _put(w, Species.leopard, x + 1, y);
    final piece = w.nature.map
        .piecesFor(0)
        .id[y.floor() * size + (x + 1).floor()];
    w.people.attack(w, p, leopard, beaten: true);
    expect(t.people, contains(p));
    expect(w.people.wary[Species.leopard], {piece});
    expect(leopard.scared, greaterThan(0));
    expect(w.people.senseOn(w.nature.map), same(w.people));
    expect(w.people.unease(Species.leopard, x, y), greaterThan(0));
    expect(w.people.unease(Species.lion, x, y), 0);
    expect(w.people.unease(Species.leopard, x + 9, y), 0);

    // The same world, the leopard free: it keeps farther from people that
    // beat it off than from people it does not fear.
    final fearless = _copy(w)..people.wary.clear();
    double away(World x0) {
      final a = x0.nature.wildlife.byId(leopard.id)!..rest = 0.01;
      var sum = 0.0;
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        for (final (n, q) in x0.people.tribe!.people.indexed) {
          _stand(q, x + (n % 3) * 0.3, y + (n ~/ 3) * 0.3);
        }
        _onlyHunter(x0, a);
        _step(x0);
        sum += math.sqrt((a.x - x) * (a.x - x) + (a.y - y) * (a.y - y));
      }
      return sum / Nature.stepsPerYear;
    }

    final afraid = _copy(w);
    expect(away(afraid), greaterThan(away(fearless)));

    // The tribe dies out: the land remembers, and a new tribe is safe.
    t.people.clear();
    _step(w);
    expect(w.people.tribe, isNull);
    final back = _copy(w);
    expect(back.people.wary[Species.leopard], {piece});
    expect(back.bringPeople(), isTrue);
    final a = back.nature.wildlife.byId(leopard.id)!;
    final q = back.people.tribe!.people.firstWhere((o) => !o.child);
    final tally = back.people.hunts;
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      back.people.tribe!.people.removeWhere((o) => !identical(o, q));
      _stand(q, x, y);
      _hold(a, x + 0.8, y);
      _onlyHunter(back, a);
      _step(back);
    }
    expect(tally.attacks, 0);
    expect(back.people.tribe!.people, [q]);
  });

  test('what people learnt of hunting reads back as written', () {
    final w = _arrived(Preset.drySubtropics, 1);
    final t = w.people.tribe!;
    t.skill[Species.boar] = 1.3;
    w.people.wary[Species.wolf] = {0, 2};
    t.people.first.hurt = 1.5;
    t.knowledge.add(
      const Known(
        Knowing.canHunt,
        species: Species.boar,
        year: 30,
        by: 'Туня',
        she: true,
        others: 3,
      ),
    );
    final back = _copy(w);
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
    expect(back.people.tribe!.skillAt(Species.boar), 1.3);
    expect(back.people.tribe!.skillAt(Species.redDeer), 1);
    expect(back.people.wary, {
      Species.wolf: {0, 2},
    });
    expect(back.people.tribe!.people.first.hurt, 1.5);
    expect(back.people.tribe!.knowledge.entries.last.others, 3);
    // People written before they hunted read as knowing none of it.
    final old = w.people.toJson()..remove('wary');
    (old['tribes']! as List<Object?>)[0] = t.toJson()..remove('skill');
    final read = People.fromJson(
      jsonDecode(jsonEncode(old)) as Map<String, Object?>,
      w.seed,
      cells: w.land.size * w.land.size,
    );
    expect(read.wary, isEmpty);
    expect(read.tribe!.skill, isEmpty);
  });

  test('animals without people run tick for tick as before', () {
    final w = _arrived(Preset.savanna, 1);
    // No kind fears these people: the world leaves nature without them.
    _step(w);
    expect(w.people.wary, isEmpty);
    expect(w.nature.wildlife.sense, isNull);
    expect(w.people.senseOn(w.nature.map), isNull);

    final none = _copy(w), quiet = _copy(w), uneasy = _copy(w);
    none.nature.wildlife.sense = null;
    quiet.nature.wildlife.sense = _Sense();
    uneasy.nature.wildlife.sense = _Sense(west: w.land.size);
    for (final x in [none, quiet, uneasy]) {
      final r = WorldRandom.fromState(w.toJson()['random']! as int);
      for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
        x.nature.step(r);
      }
    }
    final was = jsonEncode(none.nature.toJson());
    expect(jsonEncode(quiet.nature.toJson()), was);
    expect(jsonEncode(uneasy.nature.toJson()), isNot(was));

    // A kind that fears them, and the world lets nature sense them.
    w.people.wary[Species.lion] = {0};
    _step(w);
    expect(w.nature.wildlife.sense, same(w.people));
    // None living, none to keep away from.
    w.people.tribe!.people.clear();
    _step(w);
    _step(w);
    expect(w.nature.wildlife.sense, isNull);
  });

  group('knapped stone', () {
    test('sends half the party after big game, and tries what two '
        'could not', () {
      final (base, boar) = _boarCase(8);
      final d = dangerOf(Species.boar);
      expect(d, greaterThan(2));
      expect(d, lessThanOrEqualTo(4));

      /// How many of [w] went after the boar when the first was set out.
      int party(World w) {
        final t = w.people.tribe!;
        final went = _huntingOf(w, WorldRandom(1)).setOut(t.people.first, 0);
        if (!went) return 0;
        expect(t.people.first.prey, boar);
        return t.people.where((q) => q.task == Task.hunt).length;
      }

      final knapping = _copy(base);
      _knap(knapping);
      final t = knapping.people.tribe!;
      expect(_copy(base).people.tribe!.strengthAt(Species.boar), 1);
      expect(t.strengthAt(Species.boar), Hunting.stoneStrength);
      expect(Hunting.stoneStrength, 2);
      expect(Hunting.stoneMeat, 1.5);
      final plain = party(_copy(base)), withStone = party(knapping);
      expect(plain, math.min(8, math.max(2, (2 * d).ceil())));
      expect(withStone, math.max(2, d.ceil()));
      expect(withStone, lessThan(plain));

      // Two are too few for a boar without stone, enough with it.
      final two = _copy(base);
      two.people.tribe!.people.removeRange(2, 8);
      final twoKnapping = _copy(two);
      _knap(twoKnapping);
      expect(party(two), 0);
      expect(party(twoKnapping), 2);
    });

    test('hunters take big game at the odds of twice their number', () {
      final (base, boar) = _boarCase(4);
      final d = dangerOf(Species.boar);
      final plain = 4 / (4 + d), withStone = 8 / (8 + d);

      /// [base], knapping stone or not, its four striking the boar on a
      /// step drawing on [random].
      World strike(bool knapping, WorldRandom random) {
        final w = _copy(base);
        if (knapping) _knap(w);
        _after(w, boar, 4);
        _huntingOf(w, random).step(_feedingOf(w), Nature.stepSeconds);
        return w;
      }

      bool taken(World w) => w.nature.wildlife.byId(boar) == null;
      expect(taken(strike(false, _drawing(plain, withStone))), isFalse);
      final took = strike(true, _drawing(plain, withStone));
      expect(taken(took), isTrue);
      expect(took.people.hunts.won[Species.boar], 1);
      // The skill grows by its gain, not by the stone.
      expect(
        took.people.tribe!.skillAt(Species.boar),
        closeTo(1 + Hunting.skillGain, 1e-9),
      );
      expect(
        taken(strike(true, _drawing(withStone, withStone + 0.02))),
        isFalse,
      );
    });

    test('a beast cut with stone feeds each half as much again', () {
      final (base, boar) = _boarCase(6);
      final d = dangerOf(Species.boar);
      const hungry = 10 * Nature.secondsPerYear;

      /// How much the last of the tribe of [base], hungry, ate of the boar
      /// the first four took, knapping stone or not.
      double fed(bool knapping) {
        final w = _copy(base);
        if (knapping) _knap(w);
        _after(w, boar, 4);
        final onlooker = w.people.tribe!.people.last..hunger = hungry;
        _huntingOf(
          w,
          _drawing(0, 4 / (4 + d)),
        ).step(_feedingOf(w), Nature.stepSeconds);
        expect(w.nature.wildlife.byId(boar), isNull);
        return hungry - onlooker.hunger;
      }

      final share = Hunting.meatOf(Species.boar) * Nature.secondsPerYear / 6;
      expect(fed(false), closeTo(share, 1e-6));
      expect(fed(true), closeTo(1.5 * share, 1e-6));
    });

    test('a beast cooked at a burning hearth feeds a quarter more again', () {
      final (base, boar) = _boarCase(6);
      final d = dangerOf(Species.boar);
      const hungry = 10 * Nature.secondsPerYear;

      /// How much the last of the tribe of [base], knapping stone, hungry,
      /// ate of the boar the first four took, its hearth burning or not.
      double fed(bool lit) {
        final w = _copy(base);
        _knap(w);
        w.people.tribe!.lit = lit;
        _after(w, boar, 4);
        final onlooker = w.people.tribe!.people.last..hunger = hungry;
        _huntingOf(
          w,
          _drawing(0, 4 / (4 + d)),
        ).step(_feedingOf(w), Nature.stepSeconds);
        expect(w.nature.wildlife.byId(boar), isNull);
        return hungry - onlooker.hunger;
      }

      expect(Hunting.cookedMeat, 1.25);
      final share = Hunting.meatOf(Species.boar) * Nature.secondsPerYear / 6;
      expect(fed(false), closeTo(Hunting.stoneMeat * share, 1e-6));
      expect(
        fed(true),
        closeTo(Hunting.stoneMeat * Hunting.cookedMeat * share, 1e-6),
      );
    });

    test('two with stone beat off a lion two without it could not', () {
      final base = _arrived(Preset.savanna, 1);
      final t = _grown(base, 2);
      final (x, y) = _campOf(base);
      _stand(t.people[0], x, y);
      _stand(t.people[1], x + 0.2, y);
      final lion = _put(base, Species.lion, x + 0.8, y).id;
      final d = dangerOf(Species.lion);

      /// The tally of a lion going at the first of [base], knapping stone
      /// or not, at a draw between the odds of two and of four.
      HuntTally fight(bool knapping) {
        final w = _copy(base);
        if (knapping) _knap(w);
        final p = w.people.tribe!.people.first;
        _huntingOf(
          w,
          _drawing(2 / (2 + d), 4 / (4 + d)),
        ).fight(_feedingOf(w), p, w.nature.wildlife.byId(lion)!);
        return w.people.hunts;
      }

      final plain = fight(false), withStone = fight(true);
      expect(plain.beatenOff, 0);
      expect(plain.killed[Species.lion], 1);
      expect(withStone.beatenOff, 1);
      expect(withStone.killed, isEmpty);
    });

    test('a child counts for one in a fight, with stone too', () {
      final base = _arrived(Preset.savanna, 1);
      final t = _grown(base, 1);
      final (x, y) = _campOf(base);
      _stand(t.people.single, x, y);
      final child = Person(
        id: base.people.nextId++,
        name: 'Ая',
        female: true,
        age: 6,
        life: 50,
        x: x + 0.2,
        y: y,
      );
      t.people.add(child);
      expect(child.child, isTrue);
      final lion = _put(base, Species.lion, x + 0.8, y).id;
      final d = dangerOf(Species.lion);

      /// Whether the grown one of [base], knapping stone or not, and the
      /// child beat off a lion at a draw between [lo] and [hi].
      bool beaten(bool knapping, double lo, double hi) {
        final w = _copy(base);
        if (knapping) _knap(w);
        final p = w.people.tribe!.people.first;
        _huntingOf(
          w,
          _drawing(lo, hi),
        ).fight(_feedingOf(w), p, w.nature.wildlife.byId(lion)!);
        return w.people.hunts.beatenOff == 1;
      }

      double odds(double people) => people / (people + d);
      // Without stone, the two count for two.
      expect(beaten(false, odds(1), odds(2)), isTrue);
      expect(beaten(false, odds(2), odds(3)), isFalse);
      // With it, the grown one for two and the child for one.
      expect(beaten(true, odds(2), odds(3)), isTrue);
      expect(beaten(true, odds(3), odds(4)), isFalse);
    });

    test('a known hunter the tribe faces with stone is not walked '
        'round', () {
      final base = _arrived(Preset.drySubtropics, 1);
      // A tribe that took a few of each: its skill at either is 2.
      const skill = 2.0;
      expect(dangerOf(Species.leopard), greaterThan(skill));
      expect(dangerOf(Species.leopard), lessThan(2 * skill));
      expect(dangerOf(Species.lion), greaterThan(2 * skill));

      /// Whether the tribe of [base], knowing [s] dangerous and knapping
      /// stone or not, keeps off its camp with one of [s] beside it.
      bool shuns(Species s, bool knapping) {
        final w = _copy(base);
        final t = w.people.tribe!;
        if (knapping) _knap(w);
        t.skill[s] = skill;
        t.knowledge.add(Known(Knowing.dangerous, species: s, year: 0));
        final (x, y) = _campOf(w);
        _onlyHunter(w, _put(w, s, x + 1, y));
        return _huntingOf(w, WorldRandom(1)).shuns(t.camp);
      }

      expect(shuns(Species.leopard, false), isTrue);
      expect(shuns(Species.leopard, true), isFalse);
      expect(shuns(Species.lion, true), isTrue);
    });

    test('a party with stone goes after a known hunter it can face and '
        'strikes it; without stone none goes', () {
      final base = _arrived(Preset.drySubtropics, 1);
      // Three, all at the camp: of four, all four would be free to go, and four
      // face a leopard without stone too.
      final t0 = _grown(base, 3);
      final size = base.land.size;
      final fog = base.people.fog!;
      final ways = base.people.mapOf(base).waysTo(t0.camp);
      final piece = base.people.mapOf(base).pieces.id;
      final cx = t0.camp % size, cy = t0.camp ~/ size;
      // A camp in a wood sees little: all within a party's reach is seen.
      for (var i = 0; i < ways.length; i++) {
        if (ways[i] <= Feeding.reach) fog.seen[i] = 1;
      }
      // Seen, on the camp's piece, within a party's reach, and further from
      // the camp than people keep off a danger.
      final at = _cellNearCamp(
        base,
        (i) =>
            math.max((i % size - cx).abs(), (i ~/ size - cy).abs()) >
                Hunting.keepOff + 1 &&
            ways[i] <= Feeding.reach &&
            fog.isSeen(i) &&
            piece[i] == piece[t0.camp],
      );
      expect(at, isNot(-1));
      final lx = at % size + 0.5, ly = at ~/ size + 0.5;
      // A tribe that took a few: with stone two face a leopard; without
      // it one alone does not, and walks round it.
      const skill = 2.0;
      expect(
        2 * skill * Hunting.stoneStrength,
        greaterThanOrEqualTo(dangerOf(Species.leopard)),
      );
      expect(skill, lessThan(dangerOf(Species.leopard)));

      /// Over three years of the tribe of [base], knowing the leopard
      /// dangerous and knapping stone or not, with one held at [at]: the
      /// hunts tried on it, and the strikes of a party at it, taken or
      /// fought back.
      ({int tried, int struck}) after(bool knapping) {
        final w = _copy(base);
        final t = w.people.tribe!;
        if (knapping) _knap(w);
        t.skill[Species.leopard] = skill;
        t.knowledge.add(
          const Known(Knowing.dangerous, species: Species.leopard, year: 0),
        );
        final a = _put(w, Species.leopard, lx, ly);
        for (var k = 0; k < 3 * Nature.stepsPerYear; k++) {
          if (w.nature.wildlife.byId(a.id) == null) break;
          _hold(a, lx, ly);
          a.hunger = 0;
          _onlyHunter(w, a);
          _step(w);
          if (w.people.tribe == null) break;
        }
        final h = w.people.hunts;
        return (
          tried: h.tried[Species.leopard] ?? 0,
          struck: (h.won[Species.leopard] ?? 0) + h.hurt + h.diedHunting,
        );
      }

      final knapping = after(true);
      expect(knapping.tried, greaterThan(0));
      expect(knapping.struck, greaterThan(0));
      expect(after(false), (tried: 0, struck: 0));
    });
  });

  group('the call to hunt', () {
    test('the party weighs the meat it takes as its own, not the tribe\'s', () {
      final (base, boar) = _boarCase(8);
      _knap(base);
      final d = dangerOf(Species.boar);
      final k = math.max(2, d.ceil());
      expect(k, lessThan(6));
      final meat = Hunting.meatOf(Species.boar) * Nature.secondsPerYear;

      /// Whether the first of [base] set the boar's hunt out against food
      /// of [worth].
      bool went(double worth) {
        final w = _copy(base);
        return _huntingOf(
          w,
          WorldRandom(1),
        ).setOut(w.people.tribe!.people.first, worth);
      }

      // The boar is in the camp's cell: no step to it. Shared by all eight
      // it would lose to this food; the party of k eats it.
      expect(went(meat / 6), isTrue);
      expect(went(meat / k + 1e-6), isFalse);
    });

    test('a hungry one looking for food near by calls a hunt', () {
      final (base, boar) = _boarCase(4);
      final w = _copy(base);
      final t = w.people.tribe!;
      final p = t.people.first
        ..task = Task.home
        ..hunger = Feeding.hungry - 0.01;
      final hunting = _huntingOf(w, WorldRandom(1));
      Feeding(
        stock: w.people.foodOf(w)!,
        map: w.people.mapOf(w),
        nature: w.nature,
        tribe: t,
        fog: w.people.fog,
        random: WorldRandom(1),
        year: w.year!,
        tally: w.people.tally,
        hunt: hunting.setOut,
      ).after(0.1);
      // Hunger came on on the way home: the first looked for food near
      // by, and the boar at the camp was worth most.
      expect(p.task, Task.hunt);
      expect(p.prey, boar);
      final d = dangerOf(Species.boar);
      expect(
        t.people.where((q) => q.task == Task.hunt).length,
        math.min(4, math.max(2, (2 * d).ceil())),
      );
    });

    test('one who must go to drink is not called to a hunt', () {
      final (base, boar) = _boarCase(4);
      final w = _copy(base);
      final t = w.people.tribe!;
      final p = t.people.first
        ..task = Task.home
        ..hunger = Feeding.hungry - 0.01;
      final drink = w.people.drinkOf(w);
      final ways = w.people.mapOf(w).waysTo(t.camp);
      // At rest at the camp, but long without a drink.
      final dry = t.people.firstWhere((q) => q != p && !q.child)
        ..task = Task.rest;
      dry.thirst = Thirst.limit(dry, vessels: t.knowsVessels) - 0.5;
      expect(drink.thirsty(dry, ways, vessels: t.knowsVessels), isTrue);
      final hunting = _huntingOf(w, WorldRandom(1), drink: drink);
      Feeding(
        stock: w.people.foodOf(w)!,
        map: w.people.mapOf(w),
        nature: w.nature,
        tribe: t,
        fog: w.people.fog,
        random: WorldRandom(1),
        year: w.year!,
        tally: w.people.tally,
        hunt: hunting.setOut,
      ).after(0.1);
      expect(p.task, Task.hunt);
      expect(p.prey, boar);
      expect(dry.task, isNot(Task.hunt));
    });

    /// The end of a step of [w] by [dt], its calls to hunt going to the
    /// hunting of the step, read as [w] stands now.
    void feed(World w, double dt) => Feeding(
      stock: w.people.foodOf(w)!,
      map: w.people.mapOf(w),
      nature: w.nature,
      tribe: w.people.tribe!,
      fog: w.people.fog,
      random: WorldRandom(1),
      year: w.year!,
      tally: w.people.tally,
      hunt: _huntingOf(w, WorldRandom(1)).setOut,
    ).after(dt);

    test('one long without meat calls a hunt, sated, as the want comes on '
        'and then once a second', () {
      final (base, boar) = _boarCase(4);

      /// The first of [base], sated at the camp [meatless] seconds without
      /// meat, after a step of a tenth of a second.
      Person called(double meatless) {
        final w = _copy(base);
        final p = w.people.tribe!.people.first..meatless = meatless;
        feed(w, 0.1);
        return p;
      }

      const want = Feeding.meatWant, every = Feeding.cravingEvery;
      final p = called(want - 0.2);
      expect(p.task, Task.rest);
      expect(p.meatless, closeTo(want - 0.1, 1e-9));
      final q = called(want - 0.05);
      expect(q.task, Task.hunt);
      expect(q.prey, boar);
      expect(q.hunger, lessThan(Feeding.hungry));
      expect(called(want + 0.3).task, Task.rest);
      expect(called(want + every - 0.05).task, Task.hunt);
    });

    test('out of want only the sated go along', () {
      final (base, boar) = _boarCase(4);
      // With stone two are enough for the boar.
      _knap(base);
      expect(
        2 * base.people.tribe!.strengthAt(Species.boar),
        greaterThanOrEqualTo(dangerOf(Species.boar)),
      );
      final w = _copy(base);
      final t = w.people.tribe!;
      t.people.first.meatless = Feeding.meatWant - 0.05;
      // Hungry, but not so hungry they would give a hunt up.
      for (final q in t.people.skip(2)) {
        q.hunger = Feeding.hungry + 0.5;
      }
      expect(Feeding.hungry + 0.5, lessThan(Hunting.giveUp));
      feed(w, 0.1);
      expect([for (final q in t.people) q.prey], [boar, boar, null, null]);
    });

    test('out of want the thrill goes for a hunter, but of a kind three of '
        'which stand near the camp', () {
      final (base, _) = _boarCase(8);
      _knap(base);
      final (x, y) = _campOf(base);

      /// The kind the first of [base], long without meat, goes after with
      /// [wolves] wolves at the camp beside the boar.
      Species? after(int wolves) {
        final w = _copy(base);
        for (var k = 0; k < wolves; k++) {
          _put(w, Species.wolf, x - 0.3, y + 0.1 * k);
        }
        final p = w.people.tribe!.people.first
          ..meatless = Feeding.meatWant - 0.05;
        feed(w, 0.1);
        final id = p.prey;
        return id == null ? null : w.nature.wildlife.byId(id)!.species;
      }

      expect(after(3), Species.wolf);
      expect(after(2), Species.boar);
    });

    test('meat eaten ends the want of it, of big game and small', () {
      final (base, boar) = _boarCase(6);
      final w = _copy(base);
      final t = w.people.tribe!;
      for (final q in t.people) {
        q.meatless = 5;
      }
      _after(w, boar, 4);
      _huntingOf(
        w,
        _drawing(0, 4 / (4 + dangerOf(Species.boar))),
      ).step(_feedingOf(w), Nature.stepSeconds);
      expect(w.nature.wildlife.byId(boar), isNull);
      expect([for (final q in t.people) q.meatless], everyElement(0));

      final p = t.people.first..meatless = 5;
      final rabbit = _put(w, Species.rabbit, p.x + 0.3, p.y);
      expect(Feeding.smallGame(Species.rabbit), isTrue);
      p
        ..task = Task.hunt
        ..prey = rabbit.id
        ..rest = 0;
      _feedingOf(w).chase();
      expect(w.nature.wildlife.byId(rabbit.id), isNull);
      expect(p.meatless, 0);
    });

    test('two parties go out at once, each after its own beast, and no '
        'third', () {
      final (base, boar) = _boarCase(8);
      _knap(base);
      final (x, y) = _campOf(base);
      final second = _put(base, Species.boar, x - 0.3, y).id;
      final third = _put(base, Species.boar, x, y + 0.3).id;
      expect(Hunting.parties, 2);
      final w = _copy(base);
      final t = w.people.tribe!;

      /// The prey of the party one of the tribe of [w] set out.
      int? went(Person p) {
        final hunting = _huntingOf(w, WorldRandom(1));
        return hunting.setOut(p, 0) ? p.prey : null;
      }

      final a = went(t.people.first);
      expect(a, isNotNull);
      final free = t.people.firstWhere((q) => q.task != Task.hunt);
      final b = went(free);
      expect(b, isNotNull);
      expect(b, isNot(a));
      expect({a, b}.every({boar, second, third}.contains), isTrue);
      final left = t.people.where((q) => q.task != Task.hunt).toList();
      expect(left, isNotEmpty);
      expect(went(left.first), isNull);
    });

    test('the want of meat reads back as written, and is none where not '
        'written', () {
      final (w, _) = _boarCase(2);
      final p = w.people.tribe!.people.first..meatless = 3.5;
      final json = jsonDecode(jsonEncode(p.toJson())) as Map<String, Object?>;
      expect(Person.fromJson(json).meatless, 3.5);
      expect(Person.fromJson(json..remove('meatless')).meatless, 0);
      p.meatless = 0;
      expect(p.toJson().containsKey('meatless'), isFalse);
    });
  });
}
